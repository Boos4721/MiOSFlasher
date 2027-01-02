import Foundation

/// TFT firmware OTA IAP session (commands 7…10, ack 11), shared by both
/// transports: Wi-Fi over TCP 16868 (frames carry the checksum16 trailer)
/// and Bluetooth over the Encryption2 BLE channel (plain frames, board
/// 0x23, no trailer; build83 preview). BEGIN payload is u32le size + MD5,
/// WRITE chunks are 128 B, CRC is the one's-complement byte sum, then
/// RESET. The BEGIN ack reports responsePackCount + resumeIndex; a
/// status=11 ack (device refuses OTA) stops the session immediately.
public final class TftOtaSession {
    public struct Progress: Sendable {
        public let percent: Int
        public let packetIndex: Int
        public let totalPackets: Int
        public let bytesPerSecond: Double
        public let sentBytes: Int
        public let isRetransmitting: Bool
    }

    /// Upper bounds that keep a misbehaving dashboard from looping retransmits forever.
    public struct Limits: Sendable {
        public let maxConsecutiveRetransmits: Int
        public let maxTotalRetransmits: Int
        public let maxTotalDuration: TimeInterval

        public static let `default` = Limits()

        public init(maxConsecutiveRetransmits: Int = 10,
                    maxTotalRetransmits: Int = 50,
                    maxTotalDuration: TimeInterval = 300) {
            self.maxConsecutiveRetransmits = maxConsecutiveRetransmits
            self.maxTotalRetransmits = maxTotalRetransmits
            self.maxTotalDuration = maxTotalDuration
        }
    }

    /// Structured write-ahead events for operation journaling (build72).
    /// `beginSent` / `crcSent` / `resetSent` fire before the command is
    /// written; `beginAcknowledged` carries the dashboard resume index.
    public enum Event: Equatable, Sendable {
        case beginSent
        case beginAcknowledged(resumeIndex: Int, totalPackets: Int)
        case transferring(packetIndex: Int, totalPackets: Int)
        case crcSent
        case resetSent
    }
    public typealias EventHandler = (Event) -> Void

    public static let chunkSize = 128
    private let link: OtaLink
    private let firmware: [UInt8]
    private let packageInfo: FirmwareValidator.PackageInfo
    private let limits: Limits
    private let transport: TftFlashTransport
    /// BLE only: remaining Encryption2 counter headroom, checked after
    /// BEGIN (with the real responsePackCount/resumeIndex) and during the
    /// transfer so the session stops before the 16-bit counter space is
    /// exhausted instead of dying mid-write. Nil on Wi-Fi.
    private let counterHeadroom: (() -> Int)?
    private var rxBuffer = [UInt8]()

    public init(link: OtaLink, firmware: [UInt8], packageInfo: FirmwareValidator.PackageInfo,
                limits: Limits = .default,
                transport: TftFlashTransport = .wifi,
                counterHeadroom: (() -> Int)? = nil) {
        self.link = link
        self.firmware = firmware
        self.packageInfo = packageInfo
        self.limits = limits
        self.transport = transport
        self.counterHeadroom = counterHeadroom
    }

    private var transportLabel: String {
        transport == .bluetooth ? "蓝牙" : "Wi-Fi"
    }

    private func buildFrame(cmd: UInt8, index: UInt8, payload: [UInt8]) throws -> [UInt8] {
        switch transport {
        case .wifi:
            return try NinebotFrame.buildIap(dst: NinebotFrame.boardTft, cmd: cmd, index: index, payload: payload)
        case .bluetooth:
            return try NinebotFrame.buildPlain(dst: NinebotFrame.boardTft, cmd: cmd, index: index, payload: payload)
        }
    }

    /// BLE counter guard: throws before the counter space runs out, with
    /// reconnect-and-resume guidance; never reports a false success.
    private func requireCounterBudget(responsePackCount: Int,
                                      remainingPackets: Int) throws {
        guard transport == .bluetooth, let counterHeadroom else { return }
        let budget = BleCounterBudget.forRemaining(remainingPackets: remainingPackets,
                                                   responsePackCount: responsePackCount,
                                                   headroom: counterHeadroom())
        guard budget.isSufficient else {
            throw NinebotError.transport(budget.insufficientMessage)
        }
    }

    /// Returns `true` when the dashboard accepted BEGIN/WRITE/CRC/RESET.
    @discardableResult
    public func run(stage: @escaping (String) -> Void,
                    progress: @escaping (Progress) -> Void,
                    isCancelled: () -> Bool = { false },
                    eventHandler: EventHandler? = nil) throws -> Bool {
        let runStart = Date()
        let md5 = packageInfo.md5
        var beginPayload = LE.u32(firmware.count)
        beginPayload.append(contentsOf: md5)

        stage(String(format: transport == .bluetooth
                     ? "蓝牙通道就绪，发送 BEGIN (size=%d B, MD5=%@...)"
                     : "TCP 已连接，发送 BEGIN (size=%d B, MD5=%@...)",
                     firmware.count, Hex.encode(Array(md5[0..<6]))))
        eventHandler?(.beginSent)
        try link.write(try buildFrame(cmd: NinebotFrame.IapCmd.begin.rawValue, index: 0, payload: beginPayload))
        try link.flush()

        let beginAck = try readAck(timeout: 15, stage: "TFT \(transportLabel) BEGIN", isCancelled: isCancelled)
        try requireStatusZero(beginAck, stage: "TFT \(transportLabel) BEGIN")

        var responsePackCount = 1
        var resumeIndex = -1
        if beginAck.payload.count >= 3 {
            let reported = beginAck.payload.u16le(at: 1)
            if reported > 0 { responsePackCount = reported }
            if beginAck.payload.count >= 7 && (beginAck.payload[6] & 0x80) == 0 {
                resumeIndex = Int(beginAck.payload.i32le(at: 3))
            }
        }

        let totalPackets = (firmware.count + TftOtaSession.chunkSize - 1) / TftOtaSession.chunkSize
        var packetIndex = resumeIndex < 0 ? 0 : resumeIndex + 1
        guard packetIndex >= 0 && packetIndex <= totalPackets else {
            throw NinebotError.rejected("TFT 断点索引异常: \(resumeIndex)/\(totalPackets)")
        }
        // 蓝牙：BEGIN 已报 responsePackCount/resumeIndex，按真实剩余量复核
        // counter 预算，不足就在写第一包前停下（断开重连后断点续传）。
        try requireCounterBudget(responsePackCount: responsePackCount,
                                 remainingPackets: totalPackets - packetIndex)
        eventHandler?(.beginAcknowledged(resumeIndex: resumeIndex, totalPackets: totalPackets))
        stage(String(format: transport == .bluetooth
                     ? "BEGIN 握手成功 (batchAck=%d, resume=%d, 共 %d 包)，开始蓝牙传输（较慢，请保持靠近车辆、不锁屏）..."
                     : "BEGIN 握手成功 (batchAck=%d, resume=%d, 共 %d 包)，开始高速传输...",
                     responsePackCount, resumeIndex, totalPackets))

        let startIndex = packetIndex
        let startTime = Date()
        var rateStartIndex = packetIndex
        var rateStartTime = startTime
        var maxPercent = Swift.min(99, packetIndex * 100 / Swift.max(1, totalPackets))
        var retransmitting = false
        var retryCount = 0
        var totalRetransmits = 0
        var lastPercent = -1
        var lastReport = Date.distantPast

        while packetIndex < totalPackets {
            if isCancelled() { throw NinebotError.transport("用户取消了刷机") }
            if Date().timeIntervalSince(runStart) > limits.maxTotalDuration {
                throw NinebotError.timeout(String(format: "刷机总时长超过上限（%.0f 秒），已中止；请检查\(transportLabel)连接后重新开始（支持断点续传）",
                                                  limits.maxTotalDuration))
            }
            let offset = packetIndex * TftOtaSession.chunkSize
            let length = Swift.min(TftOtaSession.chunkSize, firmware.count - offset)
            let chunk = Array(firmware[offset..<(offset + length)])
            let indexField = responsePackCount > 0 ? packetIndex % responsePackCount : 0
            let needAck = responsePackCount <= 1
                || (packetIndex + 1) % responsePackCount == 0
                || packetIndex == totalPackets - 1

            try link.write(try buildFrame(cmd: NinebotFrame.IapCmd.write.rawValue,
                                          index: UInt8(indexField & 0xFF),
                                          payload: chunk))
            if needAck {
                try link.flush()
                let ack = try readAck(timeout: 15, stage: "TFT \(transportLabel) WRITE #\(packetIndex)", isCancelled: isCancelled)
                if ack.index == 11 {
                    // status=11：设备拒绝进入/继续 OTA，立即停，不重传、不发 CRC/RESET。
                    throw NinebotError.rejected("TFT \(transportLabel) WRITE 被车机拒绝, status=11 (packet=\(packetIndex))" + NinebotFrame.statusHint(11) + "。已立即停止，未发送 CRC/RESET；保持通电，重新确认后再试（支持断点续传）")
                }
                if ack.index == 5 || ack.index == 3 || ack.index == 4 {
                    totalRetransmits += 1
                    let failPercent = packetIndex * 100 / Swift.max(1, totalPackets)
                    if totalRetransmits > limits.maxTotalRetransmits {
                        throw NinebotError.rejected("车机请求重传次数超过上限（累计 \(limits.maxTotalRetransmits) 次，status=\(ack.index)，packet=\(packetIndex)/\(totalPackets)，约 \(failPercent)%），已中止刷机，未发送 CRC/RESET。" + FlashFailureGuidance.status3NextSteps)
                    }
                    if retryCount >= limits.maxConsecutiveRetransmits {
                        throw NinebotError.rejected("车机连续请求重传超过上限（连续 \(limits.maxConsecutiveRetransmits) 次，status=\(ack.index)，packet=\(packetIndex)/\(totalPackets)，约 \(failPercent)%），已中止刷机，未发送 CRC/RESET。" + FlashFailureGuidance.status3NextSteps)
                    }
                    retryCount += 1
                    // status=5 包序不连续；3/4 为车机写入失败/未就绪（issue #5：新版固件在 packet=31615 被 status=3 拒绝后整包中止）。
                    let reported = ack.payload.count >= 4 ? Int(ack.payload.i32le(at: 0)) : Int.min
                    let batchStart = Swift.max(0, packetIndex - Swift.max(1, responsePackCount) + 1)
                    let acked = (reported >= -1 && reported < packetIndex) ? reported : batchStart - 1
                    let next = acked + 1
                    if ack.index != 5 { Thread.sleep(forTimeInterval: 0.2) }
                    stage(String(format: "车机请求重传 status=%d (%d/%d，累计 %d/%d): 回退至第 %d 包 (acked=%d)",
                                 ack.index, retryCount, limits.maxConsecutiveRetransmits,
                                 totalRetransmits, limits.maxTotalRetransmits, next, acked))
                    packetIndex = next
                    // 回滚后重置速率基线，负向回退不会产生负数速率/负数已发送字节。
                    rateStartIndex = next
                    rateStartTime = Date()
                    retransmitting = true
                    let rollbackSentBytes = Swift.max(0, next - startIndex) * TftOtaSession.chunkSize
                    progress(Progress(percent: maxPercent,
                                      packetIndex: next,
                                      totalPackets: totalPackets,
                                      bytesPerSecond: 0,
                                      sentBytes: rollbackSentBytes,
                                      isRetransmitting: true))
                    continue
                }
                if ack.index != 0 {
                    let failPercent = packetIndex * 100 / Swift.max(1, totalPackets)
                    throw NinebotError.rejected(FlashFailureGuidance.augment(
                        "TFT \(transportLabel) WRITE 被拒绝, status=\(ack.index) (packet=\(packetIndex)/\(totalPackets)，约 \(failPercent)%)" + NinebotFrame.statusHint(ack.index)))
                }
                retryCount = 0
                retransmitting = false
                // 蓝牙传输中动态复核 counter：重传会额外消耗，剩余量
                // 不够走完时在耗尽前停下，断开重连后断点续传。
                try requireCounterBudget(responsePackCount: responsePackCount,
                                         remainingPackets: totalPackets - packetIndex - 1)
            }

            packetIndex += 1
            let now = Date()
            let rawPercent = Swift.min(99, packetIndex * 100 / Swift.max(1, totalPackets))
            let percent = Swift.max(maxPercent, rawPercent)
            maxPercent = percent
            if percent != lastPercent || now.timeIntervalSince(lastReport) >= 0.2
                || packetIndex == totalPackets || retransmitting {
                let elapsed = Swift.max(0.1, now.timeIntervalSince(rateStartTime))
                let deltaBytes = Swift.max(0, packetIndex - rateStartIndex) * TftOtaSession.chunkSize
                let sentBytes = Swift.max(0, packetIndex - startIndex) * TftOtaSession.chunkSize
                eventHandler?(.transferring(packetIndex: packetIndex, totalPackets: totalPackets))
                progress(Progress(percent: percent,
                                  packetIndex: packetIndex,
                                  totalPackets: totalPackets,
                                  bytesPerSecond: Double(deltaBytes) / elapsed,
                                  sentBytes: sentBytes,
                                  isRetransmitting: retransmitting))
                lastPercent = percent
                lastReport = now
            }
        }

        try link.flush()
        let crc = NinebotFrame.iapCrc(firmware)
        stage(String(format: "%.2f MB 传输完成，正在等待车机校验 MD5 与 CRC (0x%08X)...",
                     Double(firmware.count) / 1_048_576.0, crc))
        eventHandler?(.crcSent)
        try link.write(try buildFrame(cmd: NinebotFrame.IapCmd.crc.rawValue,
                                      index: 0,
                                      payload: LE.u32(crc)))
        try link.flush()
        let crcAck = try readAck(timeout: 35, stage: "TFT \(transportLabel) CRC", isCancelled: isCancelled)
        try requireStatusZero(crcAck, stage: "TFT \(transportLabel) CRC")

        stage("MD5 与 CRC 双校验通过！正在发送 RESET 指令重启进入 OTA 刷写界面...")
        eventHandler?(.resetSent)
        try link.write(try buildFrame(cmd: NinebotFrame.IapCmd.reset.rawValue,
                                      index: 0,
                                      payload: [0]))
        try link.flush()
        Thread.sleep(forTimeInterval: 0.6)
        progress(Progress(percent: 100, packetIndex: totalPackets, totalPackets: totalPackets,
                          bytesPerSecond: 0, sentBytes: firmware.count, isRetransmitting: false))
        stage("刷机指令已完成！请保持车辆通电等待仪表进度条写完 4 个分区并自动重启（约 30-60 秒）")
        return true
    }

    // MARK: - framing

    private func readAck(timeout: TimeInterval, stage: String, isCancelled: () -> Bool) throws -> NinebotFrame.IapFrame {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if isCancelled() { throw NinebotError.transport("用户取消了刷机") }
            let popped = transport == .bluetooth
                ? NinebotFrame.popPlainFrame(rxBuffer)
                : NinebotFrame.popIapFrame(rxBuffer)
            if let popped {
                rxBuffer.removeFirst(popped.consumed)
                // 只认 ack(11)：begin/write/crc/reset 是请求命令，车机回声或串扰帧的 index 是包序而非状态，误认会把正常传输判成被拒绝。
                // 蓝牙通道上还可能有寄存器应答等其他帧，只认 TFT 板 (0x23) 发给 App 的 ack。
                if popped.frame.cmd == NinebotFrame.IapCmd.ack.rawValue,
                   transport == .wifi
                    || (popped.frame.src == NinebotFrame.boardTft
                        && popped.frame.dst == NinebotFrame.srcApp) {
                    return popped.frame
                }
                continue
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw NinebotError.timeout("\(stage) 等待车机应答超时 (\(Int(timeout * 1000)) ms)")
            }
            guard let chunk = try link.read(timeout: Swift.min(remaining, 3.0)), !chunk.isEmpty else {
                continue
            }
            rxBuffer.append(contentsOf: chunk)
        }
    }

    private func requireStatusZero(_ frame: NinebotFrame.IapFrame, stage: String) throws {
        guard frame.index != 0 else { return }
        if frame.index == 11 {
            // status=11：设备拒绝进入 OTA 模式，立即停，不继续发送任何数据。
            throw NinebotError.rejected("\(stage) 被车机拒绝, status=11" + NinebotFrame.statusHint(11) + "。已立即停止，未继续发送；保持静止通电、确认版本后重试")
        }
        throw NinebotError.rejected(FlashFailureGuidance.augment(
            "\(stage) 被车机拒绝, status=\(frame.index)" + NinebotFrame.statusHint(frame.index)))
    }
}

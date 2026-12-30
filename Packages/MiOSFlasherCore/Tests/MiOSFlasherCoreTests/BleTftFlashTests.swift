import XCTest
@testable import MiOSFlasherCore

/// In-memory fake BLE channel for TFT IAP (board 0x23): plain frames
/// `5A A5 len src dst cmd index payload`, no checksum trailer.
/// BEGIN ack payload mirrors the Wi-Fi layout the session parses:
/// [0, responsePackCount u16le, resumeIndex i32le, 0].
private final class FakeBleTftLink: OtaLink {
    let label = "FAKE-BLE-TFT"
    private var receiveQueue: [UInt8] = []
    private var writeQueue: [UInt8] = []

    var received: [NinebotFrame.IapFrame] = []
    var beginPayload: [UInt8] = []
    var writeIndexes: [UInt8] = []
    var writePayloadSizes: [Int] = []
    var crcValue = 0
    var resetSeen = false

    var batchAck = 1
    var resumeIndex = -1
    var beginStatus: UInt8 = 0
    var writeStatusOnce: UInt8?
    var crcStatus: UInt8 = 0
    /// After this many WRITE packets, reads throw like a BLE disconnect.
    var disconnectAfterWrites: Int?
    var echoRegisterFrameOnce = false
    private var acked = 0
    private var writesSinceBegin = 0

    func write(_ bytes: [UInt8]) throws { writeQueue.append(contentsOf: bytes) }

    func flush() throws {
        var buffer = writeQueue
        writeQueue = []
        while let popped = NinebotFrame.popPlainFrame(buffer) {
            buffer.removeFirst(popped.consumed)
            handle(popped.frame)
        }
    }

    func read(timeout: TimeInterval) throws -> [UInt8]? {
        if let limit = disconnectAfterWrites, writesSinceBegin >= limit, receiveQueue.isEmpty {
            throw NinebotError.transport("蓝牙刷写中断（车辆蓝牙已断开），未确认完成")
        }
        guard !receiveQueue.isEmpty else { return nil }
        let out = receiveQueue
        receiveQueue = []
        return out
    }

    func close() {}

    private func handle(_ frame: NinebotFrame.IapFrame) {
        received.append(frame)
        switch frame.cmd {
        case NinebotFrame.IapCmd.begin.rawValue:
            beginPayload = frame.payload
            acked = resumeIndex + 1
            writesSinceBegin = 0
            var payload: [UInt8] = [0]
            payload.append(contentsOf: LE.u16(batchAck))
            payload.append(contentsOf: LE.u32(resumeIndex))
            payload.append(0)
            reply(index: beginStatus, payload: payload)
        case NinebotFrame.IapCmd.write.rawValue:
            writesSinceBegin += 1
            writeIndexes.append(frame.index)
            writePayloadSizes.append(frame.payload.count)
            if echoRegisterFrameOnce {
                echoRegisterFrameOnce = false
                // 寄存器应答类串扰帧（cmd 4）不得被误认成 ack。
                if let echo = try? NinebotFrame.buildPlain(
                    dst: NinebotFrame.srcApp, cmd: 4, index: 1, payload: [0x5F, 0x02]) {
                    // buildPlain sets src=App; rewrite src to TFT board.
                    var frameBytes = echo
                    frameBytes[3] = NinebotFrame.boardTft
                    receiveQueue.append(contentsOf: frameBytes)
                }
            }
            if let status = writeStatusOnce {
                writeStatusOnce = nil
                reply(index: status, payload: LE.u32(acked - 1))
                return
            }
            acked += 1
            if let limit = disconnectAfterWrites, writesSinceBegin > limit {
                return // 断连后不再回 ack，read 侧抛中断
            }
            // 与真车一致：每 batchAck 包回一个 ack，末包由会话侧 flush 后等待。
            if acked % max(1, batchAck) == 0 {
                reply(index: 0, payload: LE.u32(acked - 1))
            }
        case NinebotFrame.IapCmd.crc.rawValue:
            crcValue = Int(frame.payload.u32le(at: 0))
            reply(index: crcStatus, payload: [])
        case NinebotFrame.IapCmd.reset.rawValue:
            resetSeen = true
        default:
            reply(index: 0, payload: [])
        }
    }

    private func reply(index: UInt8, payload: [UInt8]) {
        var frame: [UInt8] = [0x5A, 0xA5, UInt8(payload.count),
                              NinebotFrame.boardTft, NinebotFrame.srcApp,
                              NinebotFrame.IapCmd.ack.rawValue, index]
        frame.append(contentsOf: payload)
        receiveQueue.append(contentsOf: frame)
    }
}

final class BleTftFlashTests: XCTestCase {
    private func firmware(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(($0 &* 17 &+ 3) & 0xFF) }
    }

    private func info(_ data: [UInt8]) -> FirmwareValidator.PackageInfo {
        FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                      totalBytes: data.count,
                                      md5: MD5Hash.hash(data),
                                      partitions: [],
                                      versionLabel: "2.5.15")
    }

    private func session(link: FakeBleTftLink, data: [UInt8],
                         headroom: @escaping () -> Int = { 65_000 }) -> TftOtaSession {
        TftOtaSession(link: link, firmware: data, packageInfo: info(data),
                      transport: .bluetooth, counterHeadroom: headroom)
    }

    func testBluetoothUploadsAllPacketsToBoard23() throws {
        let link = FakeBleTftLink()
        let data = firmware(1_000)
        var percents: [Int] = []
        try session(link: link, data: data).run(
            stage: { _ in }, progress: { percents.append($0.percent) })

        let totalPackets = (data.count + 127) / 128
        XCTAssertTrue(link.resetSeen)
        XCTAssertEqual(percents.last, 100)
        XCTAssertTrue(link.received.allSatisfy { $0.dst == NinebotFrame.boardTft },
                      "蓝牙 TFT IAP 必须发往板 0x23")
        XCTAssertEqual(link.received.first?.cmd, NinebotFrame.IapCmd.begin.rawValue)
        XCTAssertEqual(link.beginPayload.count, 20, "BEGIN = u32le size + 16B MD5")
        XCTAssertEqual(Int(link.beginPayload.i32le(at: 0)), data.count)
        XCTAssertEqual(Array(link.beginPayload[4..<20]), info(data).md5)
        XCTAssertEqual(link.writePayloadSizes.count, totalPackets)
        XCTAssertTrue(link.writePayloadSizes.dropLast().allSatisfy { $0 == 128 },
                      "WRITE 分块必须为 128 B")
        XCTAssertEqual(link.crcValue, NinebotFrame.iapCrc(data), "CRC = ~sum")
        let cmds = link.received.map(\.cmd)
        XCTAssertEqual(cmds.last, NinebotFrame.IapCmd.reset.rawValue)
        XCTAssertTrue(cmds.contains(NinebotFrame.IapCmd.crc.rawValue))
    }

    func testBluetoothBatchAckAndResumeIndex() throws {
        let link = FakeBleTftLink()
        link.batchAck = 4
        link.resumeIndex = 5
        let data = firmware(2_000) // 16 包，resume 后剩 10 包
        var events: [TftOtaSession.Event] = []
        try session(link: link, data: data).run(
            stage: { _ in }, progress: { _ in },
            eventHandler: { events.append($0) })
        XCTAssertTrue(link.resetSeen)
        XCTAssertEqual(link.writePayloadSizes.count, 10, "应从 resumeIndex+1 续传")
        // index 字段 = packetIndex % responsePackCount，起始包 6 -> 2
        XCTAssertEqual(link.writeIndexes.first, 2)
        XCTAssertTrue(events.contains(.beginAcknowledged(resumeIndex: 5, totalPackets: 16)))
    }

    func testBluetoothBeginStatus11StopsImmediately() {
        let link = FakeBleTftLink()
        link.beginStatus = 11
        let data = firmware(1_000)
        XCTAssertThrowsError(try session(link: link, data: data).run(
            stage: { _ in }, progress: { _ in })) { error in
            XCTAssertTrue(error.localizedDescription.contains("status=11"),
                          error.localizedDescription)
        }
        XCTAssertTrue(link.writePayloadSizes.isEmpty, "status=11 后不得发送 WRITE")
        XCTAssertFalse(link.resetSeen)
    }

    func testBluetoothWriteStatus11StopsWithoutCrcOrReset() {
        let link = FakeBleTftLink()
        link.writeStatusOnce = 11
        let data = firmware(1_000)
        XCTAssertThrowsError(try session(link: link, data: data).run(
            stage: { _ in }, progress: { _ in })) { error in
            XCTAssertTrue(error.localizedDescription.contains("status=11"),
                          error.localizedDescription)
        }
        XCTAssertEqual(link.writePayloadSizes.count, 1)
        XCTAssertFalse(link.received.contains { $0.cmd == NinebotFrame.IapCmd.crc.rawValue })
        XCTAssertFalse(link.resetSeen)
    }

    func testBluetoothRetransmitStatus5Recovers() throws {
        let link = FakeBleTftLink()
        link.writeStatusOnce = 5
        let data = firmware(600)
        try session(link: link, data: data).run(stage: { _ in }, progress: { _ in })
        XCTAssertTrue(link.resetSeen)
    }

    func testBluetoothDisconnectMidTransferDoesNotReportSuccess() {
        let link = FakeBleTftLink()
        link.disconnectAfterWrites = 3
        let data = firmware(2_000)
        var lastPercent = -1
        XCTAssertThrowsError(try session(link: link, data: data).run(
            stage: { _ in }, progress: { lastPercent = $0.percent })) { error in
            XCTAssertTrue(error.localizedDescription.contains("中断"),
                          error.localizedDescription)
        }
        XCTAssertNotEqual(lastPercent, 100, "断连不得假报 100%")
        XCTAssertFalse(link.resetSeen)
    }

    func testBluetoothCounterBudgetBlocksBeforeFirstWrite() {
        let link = FakeBleTftLink()
        let data = firmware(4_000)
        // BEGIN 后复核：余量远小于剩余包+应答+余量，第一包前就停。
        XCTAssertThrowsError(try session(link: link, data: data, headroom: { 100 }).run(
            stage: { _ in }, progress: { _ in })) { error in
            XCTAssertTrue(error.localizedDescription.contains("counter"),
                          error.localizedDescription)
        }
        XCTAssertTrue(link.writePayloadSizes.isEmpty)
        XCTAssertFalse(link.resetSeen)
    }

    func testBluetoothIgnoresNonAckFrames() throws {
        let link = FakeBleTftLink()
        link.echoRegisterFrameOnce = true
        let data = firmware(600)
        try session(link: link, data: data).run(stage: { _ in }, progress: { _ in })
        XCTAssertTrue(link.resetSeen)
    }

    // MARK: - Transport policy

    func testTransportCapabilityBoundaries() {
        XCTAssertTrue(FlashTransportPolicy.canFlashTftFirmware(.wifi))
        XCTAssertTrue(FlashTransportPolicy.canFlashTftFirmware(.bluetooth))
        XCTAssertTrue(FlashTransportPolicy.canManageThemes(.wifi))
        XCTAssertFalse(FlashTransportPolicy.canManageThemes(.bluetooth),
                       "主题蓝牙不成立")
        XCTAssertTrue(FlashTransportPolicy.canFlashDis(.bluetooth))
        XCTAssertFalse(FlashTransportPolicy.canFlashDis(.wifi),
                       "Wi-Fi 刷 DIS 不成立")
    }

    func testDiscardThemeDataBlockedOnBluetoothOnly() {
        XCTAssertNotNil(FlashTransportPolicy.discardThemeDataBlockReason(
            transport: .bluetooth, discardThemeData: true))
        XCTAssertNil(FlashTransportPolicy.discardThemeDataBlockReason(
            transport: .bluetooth, discardThemeData: false))
        XCTAssertNil(FlashTransportPolicy.discardThemeDataBlockReason(
            transport: .wifi, discardThemeData: true))
        let reason = FlashTransportPolicy.discardThemeDataBlockReason(
            transport: .bluetooth, discardThemeData: true) ?? ""
        XCTAssertTrue(reason.contains("Wi-Fi"), reason)
    }

    func testCounterBudgetMath() {
        // 内置固件量级 4,165,157 B -> 32,540 包；逐包应答最坏约 65,336。
        let worst = BleCounterBudget.preflightWorstCase(
            firmwareBytes: 4_165_157, headroom: 65_500)
        XCTAssertEqual(worst.remainingPackets, 32_540)
        XCTAssertEqual(worst.expectedAcks, 32_540)
        XCTAssertTrue(worst.isSufficient)
        XCTAssertFalse(BleCounterBudget.preflightWorstCase(
            firmwareBytes: 4_165_157, headroom: 60_000).isSufficient,
            "余量不足必须阻止开始")
        // batchAck=128 时需求大幅下降。
        let batched = BleCounterBudget.estimate(
            firmwareBytes: 4_165_157, resumeIndex: -1,
            responsePackCount: 128, headroom: 40_000)
        XCTAssertTrue(batched.isSufficient)
        // 断点续传只算剩余包。
        let resumed = BleCounterBudget.estimate(
            firmwareBytes: 4_165_157, resumeIndex: 32_000,
            responsePackCount: 1, headroom: 2_000)
        XCTAssertEqual(resumed.remainingPackets, 539)
        XCTAssertTrue(resumed.isSufficient)
    }

    // MARK: - Pipeline bluetooth skip

    private func target(transport: TftFlashTransport,
                        discard: Bool = false,
                        ip: String = "192.168.1.1") -> FlashPipelineTarget {
        FlashPipelineTarget(serial: "23DG0000000001", ip: ip, port: 16868,
                            firmwareLabel: "mios-tft.bin", firmwareVersion: "2.5.15",
                            tftVersionRaw: NinebotVersion.tft215Raw,
                            discardThemeData: discard, transport: transport)
    }

    func testBluetoothPipelineSkipsHotspotStages() {
        var machine = FlashPipelineMachine()
        XCTAssertTrue(machine.start(transport: .bluetooth))
        XCTAssertTrue(machine.advance(to: .authenticate))
        XCTAssertTrue(machine.advance(to: .validateFirmware),
                      "蓝牙认证后应直达校验，跳过热点两段")
        XCTAssertFalse(machine.completed.contains(.readWifi),
                       "跳过的热点段不得记为已完成")
        XCTAssertFalse(machine.completed.contains(.joinHotspot))
        XCTAssertTrue(machine.advance(to: .confirm))
        XCTAssertFalse(machine.completed.contains(.readWifi))
        XCTAssertTrue(machine.awaitConfirmation(for: target(transport: .bluetooth, ip: "")),
                      "蓝牙确认不要求 IP")
        XCTAssertTrue(machine.confirmFlash())
        XCTAssertEqual(machine.stage, .flash)
    }

    func testWifiPipelineCannotSkipHotspotStages() {
        var machine = FlashPipelineMachine()
        XCTAssertTrue(machine.start(transport: .wifi))
        XCTAssertTrue(machine.advance(to: .authenticate))
        XCTAssertFalse(machine.advance(to: .validateFirmware),
                       "Wi-Fi 不得跳过热点段")
    }

    func testConfirmationProblemTransportRules() {
        XCTAssertNil(FlashPipelinePolicy.confirmationProblem(
            target(transport: .bluetooth, ip: "")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(
            target(transport: .bluetooth, discard: true)),
            "蓝牙+删主题勾选必须阻止确认")
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(
            target(transport: .wifi, ip: "")),
            "Wi-Fi 仍要求有效 IP")
        XCTAssertNil(FlashPipelinePolicy.confirmationProblem(
            target(transport: .wifi, discard: true)))
    }
}

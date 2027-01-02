import XCTest
@testable import MiOSFlasherCore

/// In-memory stand-in for the TFT Wi-Fi IAP endpoint (port 16868).
final class FakeTftLink: OtaLink {
    let label = "FAKE-TFT"
    var receiveQueue: [UInt8] = []
    private var writeQueue: [UInt8] = []

    var received: [NinebotFrame.IapFrame] = []
    var beginPayload: [UInt8] = []
    var writePackets: [Int] = []
    var writeAttempts = 0
    var crcValue = 0
    var resetSeen = false
    var batchAck = 1
    var resumeIndex = -1
    var rejectFirstWrite = false
    var rollbackAfterPackets: Int?
    var rollbackDistance = 5
    private var didScheduledRollback = false
    var alternateRetransmit = false
    var alwaysRetransmit = false
    var retransmitStatus: UInt8 = 5
    var writeDelay: TimeInterval = 0
    var withholdReplies = false
    var rejectStatusOnce: UInt8?
    var echoNonAckOnce = false
    private var acked = 0

    func write(_ bytes: [UInt8]) throws { writeQueue.append(contentsOf: bytes) }

    func flush() throws {
        if writeDelay > 0 { Thread.sleep(forTimeInterval: writeDelay) }
        var buffer = writeQueue
        writeQueue = []
        while let popped = NinebotFrame.popIapFrame(buffer) {
            buffer.removeFirst(popped.consumed)
            handle(popped.frame)
        }
    }

    func read(timeout: TimeInterval) throws -> [UInt8]? {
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
            var payload: [UInt8] = [0]
            payload.append(contentsOf: LE.u16(batchAck))
            payload.append(contentsOf: LE.u32(resumeIndex))
            payload.append(0)
            reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: 0, payload: payload)
        case NinebotFrame.IapCmd.write.rawValue:
            writeAttempts += 1
            if rejectFirstWrite {
                rejectFirstWrite = false
                reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: 5, payload: LE.u32(acked - 1))
                return
            }
            if let trigger = rollbackAfterPackets, !didScheduledRollback, acked >= trigger {
                didScheduledRollback = true
                let target = max(-1, acked - 1 - rollbackDistance)
                reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: 5, payload: LE.u32(target))
                return
            }
            if alwaysRetransmit {
                reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: retransmitStatus, payload: LE.u32(max(-1, acked - 1)))
                return
            }
            if alternateRetransmit && writeAttempts % 2 == 1 {
                reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: retransmitStatus, payload: LE.u32(max(-1, acked - 1)))
                return
            }
            if let status = rejectStatusOnce, acked >= 3 {
                rejectStatusOnce = nil
                reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: status, payload: LE.u32(acked - 1))
                return
            }
            if echoNonAckOnce {
                echoNonAckOnce = false
                reply(cmd: NinebotFrame.IapCmd.write.rawValue, index: 3, payload: [])
            }
            acked += 1
            writePackets.append(acked - 1)
            reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: 0, payload: LE.u32(acked - 1))
        case NinebotFrame.IapCmd.crc.rawValue:
            crcValue = Int(frame.payload.u32le(at: 0))
            reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: 0, payload: [])
        case NinebotFrame.IapCmd.reset.rawValue:
            resetSeen = true
        default:
            reply(cmd: NinebotFrame.IapCmd.ack.rawValue, index: 0, payload: [])
        }
    }

    private func reply(cmd: UInt8, index: UInt8, payload: [UInt8]) {
        if withholdReplies { return }
        if let frame = try? NinebotFrame.buildIap(dst: NinebotFrame.srcApp, cmd: cmd, index: index, payload: payload) {
            receiveQueue.append(contentsOf: frame)
        }
    }
}

final class TftOtaSessionTests: XCTestCase {
    private func smallFirmware(_ count: Int) -> [UInt8] {
        return (0..<count).map { UInt8(($0 &* 31) & 0xFF) }
    }

    func testUploadsAllPacketsInOrder() throws {
        let link = FakeTftLink()
        let firmware = smallFirmware(1_000)
        let info = FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                                 totalBytes: firmware.count,
                                                 md5: MD5Hash.hash(firmware),
                                                 partitions: [],
                                                 versionLabel: "2.5.15")
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info)
        var stages = [String]()
        var lastPercent = -1
        try session.run(stage: { stages.append($0) }, progress: { lastPercent = $0.percent })

        let totalPackets = (firmware.count + 127) / 128
        XCTAssertEqual(link.writePackets, Array(0..<totalPackets))
        XCTAssertEqual(lastPercent, 100)
        XCTAssertTrue(link.resetSeen)
        XCTAssertEqual(link.beginPayload.count, 20)
        XCTAssertEqual(Int(link.beginPayload.i32le(at: 0)), firmware.count)
        XCTAssertEqual(Array(link.beginPayload[4..<20]), info.md5)
        XCTAssertEqual(link.crcValue, NinebotFrame.iapCrc(firmware))
        XCTAssertEqual(link.received.first?.cmd, NinebotFrame.IapCmd.begin.rawValue)
        XCTAssertTrue(stages.contains { $0.contains("传输完成") })
    }

    func testResumeFromDashboardHint() throws {
        let link = FakeTftLink()
        link.resumeIndex = 3
        let firmware = smallFirmware(700)
        let info = FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                                 totalBytes: firmware.count,
                                                 md5: MD5Hash.hash(firmware),
                                                 partitions: [],
                                                 versionLabel: "2.5.15")
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info)
        try session.run(stage: { _ in }, progress: { _ in })
        let totalPackets = (firmware.count + 127) / 128
        XCTAssertEqual(link.writePackets.count, totalPackets - 4)
    }

    func testRetransmitRequestIsHonoured() throws {
        let link = FakeTftLink()
        link.rejectFirstWrite = true
        let firmware = smallFirmware(600)
        let info = FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                                 totalBytes: firmware.count,
                                                 md5: MD5Hash.hash(firmware),
                                                 partitions: [],
                                                 versionLabel: "2.5.15")
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info)
        try session.run(stage: { _ in }, progress: { _ in })
        XCTAssertTrue(link.resetSeen)
        let totalPackets = (firmware.count + 127) / 128
        XCTAssertEqual(link.writeAttempts, totalPackets + 1)
        XCTAssertEqual(link.writePackets.count, totalPackets)
    }

    func testRetransmitRollbackKeepsBytesRateNonNegativeAndProgressMonotonic() throws {
        let link = FakeTftLink()
        link.resumeIndex = 5
        link.rollbackAfterPackets = 8
        link.rollbackDistance = 5
        let firmware = smallFirmware(2_000)
        let info = makeInfo(firmware)
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info)
        var events = [TftOtaSession.Progress]()
        try session.run(stage: { _ in }, progress: { events.append($0) })

        XCTAssertTrue(link.resetSeen)
        XCTAssertFalse(events.isEmpty)
        for event in events {
            XCTAssertGreaterThanOrEqual(event.sentBytes, 0, "回滚后 sentBytes 不得为负")
            XCTAssertGreaterThanOrEqual(event.bytesPerSecond, 0, "回滚后速率不得为负")
            XCTAssertTrue(event.percent >= 0 && event.percent <= 100, "进度范围异常: \(event.percent)")
        }
        for index in 1..<events.count {
            XCTAssertGreaterThanOrEqual(events[index].percent, events[index - 1].percent,
                                        "显示进度必须单调不回退")
        }
        // 回滚到 resume 起始包（startIndex=6）之前，必须出现显式重传状态且字节/速率为非负。
        let rollbackEvents = events.filter { $0.isRetransmitting }
        XCTAssertFalse(rollbackEvents.isEmpty, "回滚时应发出 isRetransmitting 状态")
        XCTAssertTrue(rollbackEvents.contains { $0.packetIndex < 6 })
        XCTAssertEqual(events.last?.percent, 100)
    }

    func testCancellationDuringAckWaitAbortsPromptly() throws {
        let link = FakeTftLink()
        link.withholdReplies = true
        let firmware = smallFirmware(256)
        let info = FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                                 totalBytes: firmware.count,
                                                 md5: MD5Hash.hash(firmware),
                                                 partitions: [],
                                                 versionLabel: "2.5.15")
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info)
        let started = Date()
        XCTAssertThrowsError(try session.run(stage: { _ in },
                                             progress: { _ in },
                                             isCancelled: { Date().timeIntervalSince(started) > 0.2 })) { error in
            XCTAssertTrue(error.localizedDescription.contains("取消"), error.localizedDescription)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.0)
    }

    func testBatchedAckPolicy() throws {
        let link = FakeTftLink()
        link.batchAck = 8
        let firmware = smallFirmware(2_000)
        let info = FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                                 totalBytes: firmware.count,
                                                 md5: MD5Hash.hash(firmware),
                                                 partitions: [],
                                                 versionLabel: "2.5.15")
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info)
        try session.run(stage: { _ in }, progress: { _ in })
        XCTAssertTrue(link.resetSeen)
        let writeAcks = link.received.filter { $0.cmd == NinebotFrame.IapCmd.write.rawValue }.count
        let totalPackets = (firmware.count + 127) / 128
        XCTAssertEqual(writeAcks, totalPackets)
    }


    /// issue #5: 1.7.0 WRITE 在 packet=31615 被 status=3 拒绝后整包中止。
    func testWriteStatus3RecoversByRollbackRetry() throws {
        let link = FakeTftLink()
        link.rejectStatusOnce = 3
        let firmware = smallFirmware(2_000)
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: makeInfo(firmware))
        var stages = [String]()
        try session.run(stage: { stages.append($0) }, progress: { _ in })
        XCTAssertTrue(link.resetSeen)
        XCTAssertTrue(stages.contains { $0.contains("status=3") }, stages.joined(separator: " | "))
    }

    /// status=3/4/5 都走回退重传（acked 包号回退后重发），最终刷完，
    /// 不整包中止、不误发 CRC/RESET 提前结束。
    func testWriteStatus345AllRecoverByRollbackRetry() throws {
        for status: UInt8 in [3, 4, 5] {
            let link = FakeTftLink()
            link.rejectStatusOnce = status
            let firmware = smallFirmware(2_000)
            let session = TftOtaSession(link: link, firmware: firmware, packageInfo: makeInfo(firmware))
            var stages = [String]()
            try session.run(stage: { stages.append($0) }, progress: { _ in })
            XCTAssertTrue(link.resetSeen, "status=\(status) 回退重传后应刷完")
            XCTAssertTrue(stages.contains { $0.contains("status=\(status)") },
                          "status=\(status): " + stages.joined(separator: " | "))
            let totalPackets = (firmware.count + 127) / 128
            XCTAssertEqual(link.writePackets.count, totalPackets, "status=\(status) 每包最终都应确认")
        }
    }

    /// 连续上限（status=3 一直拒绝）：失败文案含包号/百分比/下一步。
    func testConsecutiveStatus3CapMessageHasPacketPercentAndNextSteps() throws {
        let link = FakeTftLink()
        link.alwaysRetransmit = true
        link.retransmitStatus = 3
        let firmware = smallFirmware(4_000)
        let limits = TftOtaSession.Limits(maxConsecutiveRetransmits: 3,
                                          maxTotalRetransmits: 50,
                                          maxTotalDuration: 60)
        let session = TftOtaSession(link: link, firmware: firmware,
                                    packageInfo: makeInfo(firmware), limits: limits)
        XCTAssertThrowsError(try session.run(stage: { _ in }, progress: { _ in })) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("连续请求重传超过上限"), message)
            XCTAssertTrue(message.contains("status=3"), message)
            XCTAssertTrue(message.contains("packet="), message)
            XCTAssertTrue(message.contains("%"), message)
            XCTAssertTrue(message.contains("保持车辆通电"), message)
            XCTAssertTrue(message.contains("清理 /data 残留"), message)
            XCTAssertTrue(message.contains("断点续传"), message)
            XCTAssertTrue(message.contains("不要反复断电重刷"), message)
        }
        XCTAssertFalse(link.resetSeen)
    }

    /// 累计上限（status=4 间歇拒绝、成功包清零连续计数）：同样含
    /// 包号/百分比/下一步，且不发 RESET。
    func testTotalStatus4CapMessageHasPacketPercentAndNextSteps() throws {
        let link = FakeTftLink()
        link.alternateRetransmit = true
        link.retransmitStatus = 4
        let firmware = smallFirmware(4_000)
        let limits = TftOtaSession.Limits(maxConsecutiveRetransmits: 10,
                                          maxTotalRetransmits: 4,
                                          maxTotalDuration: 60)
        let session = TftOtaSession(link: link, firmware: firmware,
                                    packageInfo: makeInfo(firmware), limits: limits)
        XCTAssertThrowsError(try session.run(stage: { _ in }, progress: { _ in })) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("重传次数超过上限"), message)
            XCTAssertTrue(message.contains("status=4"), message)
            XCTAssertTrue(message.contains("packet="), message)
            XCTAssertTrue(message.contains("%"), message)
            XCTAssertTrue(message.contains("下一步"), message)
            XCTAssertTrue(message.contains("断点续传"), message)
        }
        XCTAssertFalse(link.resetSeen)
    }

    /// 非 ack 帧（write 回声，index=包序）不得被误认成状态拒绝。
    func testNonAckEchoFrameIsIgnored() throws {
        let link = FakeTftLink()
        link.echoNonAckOnce = true
        let firmware = smallFirmware(600)
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: makeInfo(firmware))
        try session.run(stage: { _ in }, progress: { _ in })
        XCTAssertTrue(link.resetSeen)
    }

    func testStatusHintCoversStatus3() {
        XCTAssertTrue(NinebotFrame.statusHint(3).contains("/data"))
    }

    private func makeInfo(_ firmware: [UInt8]) -> FirmwareValidator.PackageInfo {
        FirmwareValidator.PackageInfo(firmwareVersion: 132_367,
                                      totalBytes: firmware.count,
                                      md5: MD5Hash.hash(firmware),
                                      partitions: [],
                                      versionLabel: "2.5.15")
    }

    /// Alternating successful ACKs and retransmit requests must still terminate once the total retransmit budget is e…
    func testTotalRetransmitCapStopsAlternatingSuccessAndRetransmit() throws {
        let link = FakeTftLink()
        link.alternateRetransmit = true
        let firmware = smallFirmware(4_000)
        let info = makeInfo(firmware)
        let limits = TftOtaSession.Limits(maxConsecutiveRetransmits: 10,
                                          maxTotalRetransmits: 4,
                                          maxTotalDuration: 60)
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info, limits: limits)
        XCTAssertThrowsError(try session.run(stage: { _ in }, progress: { _ in })) { error in
            XCTAssertTrue(error.localizedDescription.contains("重传次数超过上限"),
                          error.localizedDescription)
        }
        XCTAssertFalse(link.resetSeen)
        XCTAssertLessThanOrEqual(link.writeAttempts, 10)
    }

    func testConsecutiveRetransmitCapIsExplicit() throws {
        let link = FakeTftLink()
        link.alwaysRetransmit = true
        let firmware = smallFirmware(1_000)
        let info = makeInfo(firmware)
        let limits = TftOtaSession.Limits(maxConsecutiveRetransmits: 3,
                                          maxTotalRetransmits: 50,
                                          maxTotalDuration: 60)
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info, limits: limits)
        XCTAssertThrowsError(try session.run(stage: { _ in }, progress: { _ in })) { error in
            XCTAssertTrue(error.localizedDescription.contains("连续请求重传超过上限"),
                          error.localizedDescription)
        }
        XCTAssertEqual(link.writeAttempts, 4)
    }

    func testTotalDurationCapIsExplicit() throws {
        let link = FakeTftLink()
        link.writeDelay = 0.05
        let firmware = smallFirmware(2_000)
        let info = makeInfo(firmware)
        let limits = TftOtaSession.Limits(maxConsecutiveRetransmits: 10,
                                          maxTotalRetransmits: 50,
                                          maxTotalDuration: 0.1)
        let session = TftOtaSession(link: link, firmware: firmware, packageInfo: info, limits: limits)
        let started = Date()
        XCTAssertThrowsError(try session.run(stage: { _ in }, progress: { _ in })) { error in
            XCTAssertTrue(error.localizedDescription.contains("总时长超过上限"),
                          error.localizedDescription)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.0)
        XCTAssertFalse(link.resetSeen)
    }
}

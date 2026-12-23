import XCTest
import Foundation
@testable import MiOSFlasherCore

/// Stateful stand-in for the dashboard theme service: channels come and go
/// (reconnect = new channel), the server state persists. COMMIT faults are
/// injected at the three points that matter: before the dashboard processes
/// the packet, after it wrote Flash but the response was lost, and while the
/// write is still landing (catalog visibility delayed).
final class FakeThemeServer {
    enum CommitFault {
        case none
        case dropBeforeProcess          // packet never processed, link error
        case dropBeforeProcessOnce      // first COMMIT lost, later ones work
        case dropAfterProcess           // Flash written, response lost
        case delayedVisibility(polls: Int) // written, catalog shows it after N polls; response lost
    }

    var activeSlot = 255
    var seq: UInt32 = 10
    var assignedSlot = 3
    var committed: [Int: (size: Int, crc: UInt32, slug: String)] = [:]
    var commitFault: CommitFault = .none
    var linkDown = false
    var dropLinkOnCommit = false        // link dies with the commit; factory restores it
    var failSelectTransport = false
    var commitDoesNotActivate = false   // 固件写了 Flash 但没切激活槽位
    var selectAppliesThenThrowsOnce = false

    private(set) var beginCount = 0
    private(set) var commitCount = 0
    private(set) var abortCount = 0
    private(set) var selectCount = 0

    private var staged: [UInt8] = []
    private var stagedSlug = ""
    private var stagedAutoActivate = false
    private var hiddenPollsRemaining = 0
    private var selectThrew = false

    func handle(_ packet: [UInt8]) throws -> [UInt8] {
        if linkDown { throw NinebotError.transport("link down") }
        let op = packet[5]
        let reqId = packet.u32le(at: 8)
        let slot = Int(packet[6])
        let offset = Int(packet.i32le(at: 12))
        let payload = packet.count > 24 ? Array(packet[24...]) : []

        switch MthClient.Op(rawValue: op) {
        case .hello:
            return response(op: op, slot: 0, reqId: reqId, offset: 1_048_576, length: 1, crc: 0, body: [])
        case .list:
            if hiddenPollsRemaining > 0 { hiddenPollsRemaining -= 1 }
            var slots = [UInt8](repeating: 0, count: 512)
            for index in 0..<8 {
                guard let info = committed[index] else { continue }
                if index == assignedSlot && hiddenPollsRemaining > 0 { continue }
                let base = index * 64
                slots[base] = 1
                let size = LE.u32(info.size)
                for i in 0..<4 { slots[base + 4 + i] = size[i] }
                let crc = LE.u32(Int(info.crc))
                for i in 0..<4 { slots[base + 8 + i] = crc[i] }
                let slug = [UInt8](info.slug.utf8)
                for i in 0..<slug.count { slots[base + 12 + i] = slug[i] }
            }
            return response(op: op, slot: activeSlot, reqId: reqId, offset: 0, length: 512, crc: seq, body: slots)
        case .begin:
            beginCount += 1
            staged = []
            stagedAutoActivate = slot != 0
            stagedSlug = String(decoding: payload.prefix(while: { $0 != 0 }), as: UTF8.self)
            return response(op: op, slot: assignedSlot, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
        case .data:
            if offset == 0 { staged = [] }
            staged.append(contentsOf: payload)
            return response(op: op, slot: assignedSlot, reqId: reqId, offset: offset + payload.count, length: 0, crc: 0, body: [])
        case .commit:
            commitCount += 1
            if dropLinkOnCommit { linkDown = true }
            switch commitFault {
            case .dropBeforeProcess:
                throw NinebotError.transport("link lost before commit processed")
            case .dropBeforeProcessOnce where commitCount == 1:
                throw NinebotError.transport("link lost before commit processed")
            case .dropAfterProcess:
                applyCommit()
                throw NinebotError.transport("link lost after commit processed")
            case .delayedVisibility(let polls):
                applyCommit()
                hiddenPollsRemaining = polls
                throw NinebotError.transport("link lost while commit landing")
            case .none, .dropBeforeProcessOnce:
                applyCommit()
                return response(op: op, slot: activeSlot, reqId: reqId, offset: assignedSlot, length: 0, crc: 0, body: [])
            }
        case .select:
            selectCount += 1
            if failSelectTransport { throw NinebotError.transport("select link down") }
            if selectAppliesThenThrowsOnce && !selectThrew {
                selectThrew = true
                activeSlot = slot
                throw NinebotError.transport("select response lost")
            }
            activeSlot = slot
            return response(op: op, slot: activeSlot, reqId: reqId, offset: 0, length: 0, crc: seq, body: [])
        case .abort:
            abortCount += 1
            staged = []
            return response(op: op, slot: slot, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
        case .delete, .fsStat, .fsList, .fsDelete, .none:
            return response(op: op, slot: slot, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
        }
    }

    private func applyCommit() {
        committed[assignedSlot] = (size: staged.count, crc: CRC32.checksum(staged), slug: stagedSlug)
        if stagedAutoActivate && !commitDoesNotActivate { activeSlot = assignedSlot }
        seq &+= 1
    }

    private func response(op: UInt8, slot: Int, reqId: UInt32, offset: Int, length: Int, crc: UInt32, body: [UInt8]) -> [UInt8] {
        var out = LE.u32(Int(MthClient.magic))
        out.append(1)
        out.append(op | 0x80)
        out.append(UInt8(slot & 0xFF))
        out.append(0)
        out.append(contentsOf: LE.u32(Int(reqId)))
        out.append(contentsOf: LE.u32(offset))
        out.append(contentsOf: LE.u32(length))
        out.append(contentsOf: LE.u32(Int(crc)))
        out.append(contentsOf: body)
        return out
    }
}

final class FakeServerChannel: RpcChannel {
    let server: FakeThemeServer
    var label: String { "TCP 16869" }
    var transport: RpcTransportKind { .tcp }
    init(server: FakeThemeServer) { self.server = server }
    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        try server.handle(packet)
    }
    func close() {}
}

final class CommitRecoveryTests: XCTestCase {
    private func syntheticTheme() throws -> (package: NtmPackage, data: [UInt8]) {
        let payload = [UInt8](repeating: 0xAB, count: 64)
        let total = NtmPackage.headerSize + payload.count
        var data = [UInt8](repeating: 0, count: total)
        let magic = LE.u32(Int(NtmPackage.magic))
        for index in 0..<4 { data[index] = magic[index] }
        data[4] = UInt8(NtmPackage.headerSize & 0xFF)
        data[5] = UInt8((NtmPackage.headerSize >> 8) & 0xFF)
        data[6] = UInt8(NtmPackage.abiVersion & 0xFF)
        data[7] = UInt8((NtmPackage.abiVersion >> 8) & 0xFF)
        let declared = LE.u32(total)
        for index in 0..<4 { data[8 + index] = declared[index] }
        let payloadCrc = LE.u32(Int(CRC32.checksum(payload)))
        for index in 0..<4 { data[12 + index] = payloadCrc[index] }
        data[20] = UInt8(NtmPackage.canvasWidth & 0xFF)
        data[21] = UInt8((NtmPackage.canvasWidth >> 8) & 0xFF)
        data[22] = UInt8(NtmPackage.canvasHeight & 0xFF)
        data[23] = UInt8((NtmPackage.canvasHeight >> 8) & 0xFF)
        for (index, byte) in Array("test_theme".utf8).enumerated() { data[28 + index] = byte }
        for (index, byte) in Array("Test Theme".utf8).enumerated() { data[48 + index] = byte }
        let headerCrc = LE.u32(Int(CRC32.checksum(Array(data[0..<NtmPackage.headerSize]))))
        for index in 0..<4 { data[16 + index] = headerCrc[index] }
        for (index, byte) in payload.enumerated() { data[NtmPackage.headerSize + index] = byte }
        return (try NtmPackage.validate(data), data)
    }

    private func makeClient(server: FakeThemeServer, factoryRestoresLink: Bool = false) -> MthClient {
        let client = MthClient(channel: FakeServerChannel(server: server))
        client.commitConfirmBudget = 0.6
        client.commitPollInterval = 0.02
        client.channelFactory = {
            if factoryRestoresLink { server.linkDown = false }
            return FakeServerChannel(server: server)
        }
        return client
    }

    /// 断点在提交后：Flash 已写、应答丢失 -> 目录核对一致 -> 上传成功，不 ABORT。
    func testCommitDropAfterProcessRecoversAsWritten() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropAfterProcess
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        let slot = try client.upload(package, data: data, autoActivate: false)
        XCTAssertEqual(slot, server.assignedSlot)
        XCTAssertEqual(server.abortCount, 0)
        XCTAssertEqual(server.beginCount, 1)
    }

    /// 断点在提交中：写入落地慢，目录先看不到、后看到 -> 轮询核对最终一致。
    func testCommitDelayedVisibilityRecoversAsWritten() throws {
        let server = FakeThemeServer()
        server.commitFault = .delayedVisibility(polls: 3)
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        let slot = try client.upload(package, data: data, autoActivate: false)
        XCTAssertEqual(slot, server.assignedSlot)
        XCTAssertEqual(server.abortCount, 0)
    }

    /// 断点在提交前（只丢一次）：核对未写入 -> 自动整包重传 -> 成功。
    func testCommitDropBeforeProcessOnceReuploadsAndSucceeds() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropBeforeProcessOnce
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        let slot = try client.upload(package, data: data, autoActivate: false)
        XCTAssertEqual(slot, server.assignedSlot)
        XCTAssertEqual(server.beginCount, 2)
        XCTAssertEqual(server.abortCount, 0)
    }

    /// 断点在提交前（持续）：有界重传耗尽 -> 明确「未写入可重试」，不 ABORT。
    func testCommitDropBeforeProcessAlwaysEndsNotWritten() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropBeforeProcess
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: false)) { error in
            let outcome = error as? MthCommitOutcomeError
            XCTAssertEqual(outcome?.outcome, .notWritten)
            XCTAssertTrue(error.localizedDescription.contains("未写入"), error.localizedDescription)
        }
        XCTAssertEqual(server.beginCount, MthClient.maxCommitReuploads + 1)
        XCTAssertEqual(server.abortCount, 0)
    }

    /// 链路随提交一起死、重连后恢复：重连核对一致 -> 成功。
    func testCommitLinkDeathRecoversViaReconnect() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropAfterProcess
        server.dropLinkOnCommit = true
        let client = makeClient(server: server, factoryRestoresLink: true)
        let (package, data) = try syntheticTheme()
        let slot = try client.upload(package, data: data, autoActivate: false)
        XCTAssertEqual(slot, server.assignedSlot)
        XCTAssertEqual(server.abortCount, 0)
    }

    /// 链路死透、目录始终不可达 -> 无法确认（不确定错误），不 ABORT。
    func testCommitLinkDeathUnreachableEndsUnknown() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropAfterProcess
        server.dropLinkOnCommit = true
        let client = makeClient(server: server, factoryRestoresLink: false)
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: false)) { error in
            XCTAssertTrue(error is MthIndeterminateCommitError, "\(error)")
            XCTAssertTrue(error.localizedDescription.contains("刷新目录核对"), error.localizedDescription)
        }
        XCTAssertEqual(server.abortCount, 0)
    }

    /// autoActivate 提交后断链、固件未自动激活且补启用也断：已写入待启用，不 ABORT。
    func testCommitWrittenButActivateFailsEndsPendingActivate() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropAfterProcess
        server.commitDoesNotActivate = true
        server.failSelectTransport = true
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
            let outcome = error as? MthCommitOutcomeError
            XCTAssertEqual(outcome?.outcome, .writtenPendingActivate)
            XCTAssertTrue(error.localizedDescription.contains("已写入"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("启用"), error.localizedDescription)
        }
        XCTAssertEqual(server.abortCount, 0)
        XCTAssertNotNil(server.committed[server.assignedSlot])
    }

    /// autoActivate 提交应答正常但固件未激活、补启用失败：同样已写入待启用，不 ABORT。
    func testCommitOkButNotActivatedEndsPendingActivate() throws {
        let server = FakeThemeServer()
        server.commitDoesNotActivate = true
        server.failSelectTransport = true
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
            XCTAssertEqual((error as? MthCommitOutcomeError)?.outcome, .writtenPendingActivate)
        }
        XCTAssertEqual(server.abortCount, 0)
    }

    /// 一键启用：提交后断链恢复 -> 继续启用流程 -> 整体成功。
    func testOneTapCommitDropAfterProcessStillSucceeds() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropAfterProcess
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        let (outcome, _) = client.enableOneTap(package: package, data: data)
        XCTAssertTrue(outcome.isSuccess, "\(outcome)")
        XCTAssertEqual(server.activeSlot, server.assignedSlot)
        XCTAssertEqual(server.abortCount, 0)
    }

    /// 一键启用：提交前持续断链 -> 失败归类为上传步且文案明确未写入。
    func testOneTapCommitNotWrittenClassifiesUploadFailure() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropBeforeProcess
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        let (outcome, _) = client.enableOneTap(package: package, data: data)
        guard case .failure(let step, let reason) = outcome else {
            return XCTFail("expected failure, got \(outcome)")
        }
        XCTAssertEqual(step, .upload)
        XCTAssertTrue(reason.contains("未写入"), reason)
    }

    /// 一键启用：提交后断链且目录不可达 -> 已上传但未确认（无法确认文案）。
    func testOneTapCommitUnknownClassifiesUploadedButUnverified() throws {
        let server = FakeThemeServer()
        server.commitFault = .dropAfterProcess
        server.dropLinkOnCommit = true
        let client = makeClient(server: server, factoryRestoresLink: false)
        let (package, data) = try syntheticTheme()
        let (outcome, _) = client.enableOneTap(package: package, data: data)
        guard case .uploadedButUnverified(let slot, let reason) = outcome else {
            return XCTFail("expected uploadedButUnverified, got \(outcome)")
        }
        XCTAssertEqual(slot, server.assignedSlot)
        XCTAssertTrue(reason.contains("无法确认"), reason)
    }

    /// 启用阶段 select 应答丢失但固件已激活：重连核对已激活 -> 整体成功。
    func testOneTapSelectResponseLostRecovers() throws {
        let server = FakeThemeServer()
        server.selectAppliesThenThrowsOnce = true
        let client = makeClient(server: server)
        let (package, data) = try syntheticTheme()
        let (outcome, _) = client.enableOneTap(package: package, data: data)
        XCTAssertTrue(outcome.isSuccess, "\(outcome)")
        XCTAssertEqual(server.activeSlot, server.assignedSlot)
    }
}

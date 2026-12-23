import XCTest
import Foundation
@testable import MiOSFlasherCore

/// In-memory stand-in for the dashboard theme service (MTH1, port 16869).
final class FakeRpcChannel: RpcChannel {
    let label: String
    let transport: RpcTransportKind
    var maxThemeBytes = 1_048_576
    var activeSlot = 3
    var installedSlot = -1
    var assignedSlot = 3
    var catalogSeq: UInt32 = 77
    var commitStatus: Int = 0
    var beginStatus = 0
    var beginError: Error?
    var commitError: Error?
    var listError: Error?
    var lastDataOffset = 0
    var lastDataLength = 0
    var uploadedBytes = [UInt8]()
    var calls: [UInt8] = []
    var abortSlots: [Int] = []
    var selectedSlots: [Int] = []
    var beginSlot = -1
    private var beginAutoActivate = true
    var failSelectForSlot: Int?
    var ignoreSelectSlotChange = false

    init(label: String = "TCP 16869", transport: RpcTransportKind = .tcp) {
        self.label = label
        self.transport = transport
    }

    /// Builds the fixed 24-byte MTH1 response header, then appends `body`.
    private func response(op: UInt8, slot: Int, status: Int, reqId: UInt32, offset: Int, length: Int, crc: UInt32, body: [UInt8]) -> [UInt8] {
        var out = LE.u32(Int(MthClient.magic))
        out.append(1)
        out.append(op | 0x80)
        out.append(UInt8(slot & 0xFF))
        out.append(UInt8(status & 0xFF))
        out.append(contentsOf: LE.u32(Int(reqId)))
        out.append(contentsOf: LE.u32(offset))
        out.append(contentsOf: LE.u32(length))
        out.append(contentsOf: LE.u32(Int(crc)))
        out.append(contentsOf: body)
        return out
    }

    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        let op = packet[5]
        calls.append(op)
        let reqId = packet.u32le(at: 8)
        let slot = Int(packet[6])
        let offset = Int(packet.i32le(at: 12))
        let length = Int(packet.i32le(at: 16))
        let payload = packet.count > 24 ? Array(packet[24...]) : []

        switch MthClient.Op(rawValue: op) {
        case .hello:
            return response(op: op, slot: 0, status: 0, reqId: reqId, offset: maxThemeBytes, length: 1, crc: 0, body: [])
        case .list:
            if let error = listError { throw error }
            var slots = [UInt8](repeating: 0, count: 512)
            for index in 0..<8 {
                let base = index * 64
                let used = index == assignedSlot
                slots[base] = used ? 1 : 0
                if used {
                    let size = LE.u32(uploadedBytes.count)
                    for i in 0..<4 { slots[base + 4 + i] = size[i] }
                    let crc = LE.u32(Int(CRC32.checksum(uploadedBytes)))
                    for i in 0..<4 { slots[base + 8 + i] = crc[i] }
                    let slug = [UInt8]("eva_system01".utf8)
                    for i in 0..<slug.count { slots[base + 12 + i] = slug[i] }
                    let title = [UInt8]("EVA 战术蜂窝".utf8)
                    for i in 0..<title.count { slots[base + 32 + i] = title[i] }
                }
            }
            return response(op: op, slot: activeSlot, status: 0, reqId: reqId,
                            offset: 0, length: 512, crc: catalogSeq, body: slots)
        case .begin:
            if let error = beginError { throw error }
            beginSlot = slot
            beginAutoActivate = slot != 0
            if beginStatus != 0 {
                return response(op: op, slot: assignedSlot, status: beginStatus, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
            }
            return response(op: op, slot: assignedSlot, status: 0, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
        case .data:
            if dataStatus != 0 {
                return response(op: op, slot: assignedSlot, status: dataStatus, reqId: reqId, offset: offset, length: 0, crc: 0, body: [])
            }
            lastDataOffset = offset
            lastDataLength = length
            uploadedBytes.append(contentsOf: payload)
            return response(op: op, slot: assignedSlot, status: 0, reqId: reqId,
                            offset: offset + length, length: 0, crc: 0, body: [])
        case .commit:
            if let error = commitError { throw error }
            if commitStatus != 0 {
                return response(op: op, slot: assignedSlot, status: commitStatus, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
            }
            installedSlot = slot
            if beginAutoActivate { activeSlot = slot }
            return response(op: op, slot: activeSlot, status: 0, reqId: reqId, offset: installedSlot, length: 0, crc: 0, body: [])
        case .select:
            selectedSlots.append(slot)
            if failSelectForSlot == slot {
                throw NinebotError.transport("select slot \(slot) failed")
            }
            if !ignoreSelectSlotChange {
                activeSlot = slot
            }
            return response(op: op, slot: activeSlot, status: 0, reqId: reqId, offset: 0, length: 0, crc: catalogSeq, body: [])
        case .abort:
            abortSlots.append(slot)
            return response(op: op, slot: slot, status: 0, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
        case .delete, .fsStat, .fsList, .fsDelete, .none:
            return response(op: op, slot: slot, status: 0, reqId: reqId, offset: 0, length: 0, crc: 0, body: [])
        }
    }

    var dataStatus = 0

    func close() {}
}

final class MthClientTests: XCTestCase {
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

    private func themeFixture() throws -> [UInt8] {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let url = base.appendingPathComponent("eva_system01.ntm")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("第三方主题夹具未随仓库分发：eva_system01.ntm")
        }
        return [UInt8](try Data(contentsOf: url))
    }

    func testUploadRoundTrip() throws {
        let channel = FakeRpcChannel()
        let client = MthClient(channel: channel)
        let data = try themeFixture()
        let package = try NtmPackage.validate(data)

        var lastProgress = 0
        let slot = try client.upload(package, data: data, autoActivate: true) { offset, total, _ in
            XCTAssertEqual(total, data.count)
            lastProgress = offset
        }
        XCTAssertEqual(slot, 3)
        XCTAssertEqual(lastProgress, data.count)
        XCTAssertEqual(channel.uploadedBytes, data)
        XCTAssertEqual(channel.installedSlot, 3)
        XCTAssertEqual(channel.calls.first, MthClient.Op.hello.rawValue)
        XCTAssertEqual(channel.calls.last, MthClient.Op.commit.rawValue)
    }

    func testUploadRejectsFatalStatus() throws {
        let channel = FakeRpcChannel()
        channel.commitStatus = MthStatus.moving.rawValue
        let client = MthClient(channel: channel)
        let data = try themeFixture()
        let package = try NtmPackage.validate(data)
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
            XCTAssertTrue(error.localizedDescription.contains("车速未归零"), error.localizedDescription)
        }
        XCTAssertTrue(channel.calls.contains(MthClient.Op.abort.rawValue))
    }

    func testCatalogParsing() throws {
        let channel = FakeRpcChannel()
        channel.uploadedBytes = [1, 2, 3, 4]
        let client = MthClient(channel: channel)
        let catalog = try client.catalog()
        XCTAssertEqual(catalog.activeSlot, 3)
        XCTAssertEqual(catalog.maxThemeBytes, 1_048_576)
        XCTAssertEqual(catalog.seq, 77)
        XCTAssertEqual(catalog.slots.count, 8)
        XCTAssertEqual(catalog.slots[3].slug, "eva_system01")
        XCTAssertEqual(catalog.slots[3].size, 4)
        XCTAssertTrue(catalog.slots[3].used)
        XCTAssertFalse(catalog.slots[0].used)
    }

    func testSelectAndDelete() throws {
        let channel = FakeRpcChannel()
        let client = MthClient(channel: channel)
        let result = try client.select(slot: 5, expectedSeq: 77, expectedCrc: 0x1234, enforceIdentity: true)
        XCTAssertEqual(result.activeSlot, 5)
        try client.delete(slot: 5, expectedSeq: 77, expectedCrc: 0x1234, enforceIdentity: true)
        XCTAssertEqual(Array(channel.calls.suffix(2)), [MthClient.Op.select.rawValue, MthClient.Op.delete.rawValue])
    }

    func testSelectBuiltinSlot() throws {
        let channel = FakeRpcChannel()
        let client = MthClient(channel: channel)
        let result = try client.select(slot: MthClient.builtinSlot,
                                       expectedSeq: 77,
                                       expectedCrc: 0,
                                       enforceIdentity: false)
        XCTAssertEqual(result.activeSlot, MthClient.builtinSlot)
        XCTAssertEqual(channel.calls, [MthClient.Op.select.rawValue])
    }

    func testCommitCrcRetriesAreBounded() throws {
        let channel = FakeRpcChannel()
        channel.commitStatus = MthStatus.crc.rawValue
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
            XCTAssertTrue(error.localizedDescription.contains("CRC"), error.localizedDescription)
        }
        let beginCount = channel.calls.filter { $0 == MthClient.Op.begin.rawValue }.count
        let commitCount = channel.calls.filter { $0 == MthClient.Op.commit.rawValue }.count
        XCTAssertEqual(beginCount, MthClient.maxFullCrcAttempts + 1)
        XCTAssertEqual(commitCount, MthClient.maxFullCrcAttempts + 1)
    }

    func testIndeterminateCommitDoesNotSendAbort() throws {
        // 提交断链且目录也读不到：恢复核对无果 -> 不确定错误，且绝不 ABORT 可能已写入的槽位。
        let channel = FakeRpcChannel()
        channel.commitError = NinebotError.transport("link lost during commit")
        channel.listError = NinebotError.transport("link still down")
        let client = MthClient(channel: channel)
        client.commitConfirmBudget = 0.3
        client.commitPollInterval = 0.01
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
            XCTAssertTrue(error is MthIndeterminateCommitError, "\(error)")
        }
        XCTAssertFalse(channel.calls.contains(MthClient.Op.abort.rawValue))
        XCTAssertTrue(channel.abortSlots.isEmpty)
    }

    func testDataPhaseFatalStatusFailsImmediately() throws {
        let (package, data) = try syntheticTheme()
        for fatal in [MthStatus.moving, .full, .badNtm, .busyOta] {
            let channel = FakeRpcChannel()
            channel.dataStatus = fatal.rawValue
            let client = MthClient(channel: channel)
            XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
                XCTAssertEqual((error as? MthStatusError)?.mthStatus, fatal)
            }
            XCTAssertEqual(channel.calls.filter { $0 == MthClient.Op.begin.rawValue }.count, 1)
            XCTAssertEqual(channel.calls.filter { $0 == MthClient.Op.data.rawValue }.count, 1)
        }
    }

    func testBeginFailureDoesNotSendAbort() throws {
        let channel = FakeRpcChannel()
        channel.beginStatus = MthStatus.full.rawValue
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()
        XCTAssertThrowsError(try client.upload(package, data: data, autoActivate: true)) { error in
            XCTAssertEqual((error as? MthStatusError)?.mthStatus, .full)
        }
        XCTAssertFalse(channel.calls.contains(MthClient.Op.abort.rawValue))
        XCTAssertTrue(channel.abortSlots.isEmpty)
    }
}

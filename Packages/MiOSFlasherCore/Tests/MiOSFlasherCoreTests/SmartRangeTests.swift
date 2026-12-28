import XCTest
import Foundation
@testable import MiOSFlasherCore

private final class SmartRangeChannel: RpcChannel {
    let label = "TCP 16869"
    let transport: RpcTransportKind = .tcp
    func close() {}
    var requests: [(op: UInt8, slot: Int, offset: Int)] = []

    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        let op = packet[5]
        requests.append((op, Int(packet[6]), Int(packet.i32le(at: 12))))
        var body = [UInt8](repeating: 0, count: 32)
        func put16(_ off: Int, _ v: Int) { body[off] = UInt8(v & 0xFF); body[off + 1] = UInt8((v >> 8) & 0xFF) }
        func put32(_ off: Int, _ v: UInt32) { for i in 0..<4 { body[off + i] = UInt8((v >> (8 * i)) & 0xFF) } }
        put16(0, 570); body[2] = 2; body[3] = 0b11110
        put16(4, 4600); put16(6, 540); put16(8, 1200); put16(10, 900)
        put16(12, 910); put16(14, 800); put16(16, 600); put16(18, 0xFFFB)
        put32(20, 1234); put16(24, 7200); body[26] = 20; body[27] = 35
        put32(28, 42)
        var out = LE.u32(Int(MthClient.magic))
        out.append(1); out.append(op | 0x80); out.append(packet[6]); out.append(0)
        out.append(contentsOf: LE.u32(Int(packet.u32le(at: 8))))
        out.append(contentsOf: LE.u32(0))
        out.append(contentsOf: LE.u32(32))
        out.append(contentsOf: LE.u32(0))
        out.append(contentsOf: body)
        return out
    }
}

final class SmartRangeTests: XCTestCase {
    func testQueryParsesStatus() throws {
        let channel = SmartRangeChannel()
        let status = try MthClient(channel: channel).smartRangeStatus()
        XCTAssertEqual(channel.requests.first?.op, 64)
        XCTAssertEqual(status.capacityDah, 570)
        XCTAssertTrue(status.isEnabled)
        XCTAssertEqual(status.qEff01mAh, 4600)
        XCTAssertEqual(status.dispRangeDkm, 900)
        XCTAssertEqual(status.ambientTempC, -5)
        XCTAssertEqual(status.lifetimeKm, 1234)
        XCTAssertEqual(status.liveVoltCv, 7200)
        XCTAssertEqual(status.seq, 42)
        XCTAssertTrue(status.isTempValid && status.isLiveVoltOk && status.isLiveCurrOk && status.isCharging)
        XCTAssertFalse(status.isProxyPv)
    }

    func testConfigureSendsResetSlotAndCapacityOffset() throws {
        let channel = SmartRangeChannel()
        let client = MthClient(channel: channel)
        _ = try client.configureSmartRange(capacityDah: 1400, reset: true)
        XCTAssertEqual(channel.requests.last?.op, 65)
        XCTAssertEqual(channel.requests.last?.slot, 1)
        XCTAssertEqual(channel.requests.last?.offset, 1400)
        _ = try client.configureSmartRange(capacityDah: 0, reset: false)
        XCTAssertEqual(channel.requests.last?.offset, 0)
        XCTAssertThrowsError(try client.configureSmartRange(capacityDah: 99, reset: false))
        XCTAssertThrowsError(try client.configureSmartRange(capacityDah: 2501, reset: false))
    }

    func testParseRejectsShortPayload() {
        XCTAssertThrowsError(try MthClient.parseSmartRange([UInt8](repeating: 0, count: 40)))
    }
}

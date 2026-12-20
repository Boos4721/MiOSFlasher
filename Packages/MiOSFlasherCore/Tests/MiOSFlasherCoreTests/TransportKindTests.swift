import XCTest
@testable import MiOSFlasherCore

/// Probe channel whose paging behaviour depends only on the request shape:
/// paged (length 4) requests return 280-byte pages, single (length 0) requests
/// return the full 536-byte catalog. MthClient must choose the branch from
/// `transport`, never from `label`.
private final class PagingProbeChannel: RpcChannel {
    let label: String
    let transport: RpcTransportKind
    private(set) var listRequests: [(offset: Int, length: Int)] = []
    private(set) var helloCount = 0

    init(label: String, transport: RpcTransportKind) {
        self.label = label
        self.transport = transport
    }

    private func header(op: UInt8, slot: Int, reqId: UInt32, offsetField: Int, lengthField: Int, crcField: UInt32, body: [UInt8]) -> [UInt8] {
        var out = LE.u32(Int(MthClient.magic))
        out.append(1)
        out.append(op | 0x80)
        out.append(UInt8(slot & 0xFF))
        out.append(0)
        out.append(contentsOf: LE.u32(Int(reqId)))
        out.append(contentsOf: LE.u32(offsetField))
        out.append(contentsOf: LE.u32(lengthField))
        out.append(contentsOf: LE.u32(Int(crcField)))
        out.append(contentsOf: body)
        return out
    }

    private func slotBody() -> [UInt8] {
        var body = [UInt8](repeating: 0, count: 512)
        let slug = Array("probe_slot".utf8)
        let title = Array("Probe".utf8)
        let size = LE.u32(1234)
        let crc = LE.u32(0x1234_5678)
        for i in 0..<4 { body[4 + i] = size[i]; body[8 + i] = crc[i] }
        body[0] = 1
        for (i, b) in slug.enumerated() where i < 19 { body[12 + i] = b }
        for (i, b) in title.enumerated() where i < 31 { body[32 + i] = b }
        return body
    }

    private func pageBody(_ page: Int) -> [UInt8] {
        let full = slotBody()
        return page == 0
            ? Array(full[0..<256])
            : Array(full[256..<512])
    }

    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        let op = packet[5]
        let reqId = packet.u32le(at: 8)
        let offset = Int(packet.i32le(at: 12))
        let length = Int(packet.i32le(at: 16))
        switch MthClient.Op(rawValue: op) {
        case .hello:
            helloCount += 1
            return header(op: op, slot: 0, reqId: reqId, offsetField: 1_048_576, lengthField: 1, crcField: 0, body: [])
        case .list:
            listRequests.append((offset: offset, length: length))
            if length == 4 {
                let page = offset == 0 ? 0 : 1
                return header(op: op, slot: 3, reqId: reqId,
                              offsetField: 0, lengthField: 256, crcField: 99,
                              body: pageBody(page))
            }
            return header(op: op, slot: 3, reqId: reqId,
                          offsetField: 0, lengthField: 512, crcField: 99,
                          body: slotBody())
        default:
            throw NinebotError.transport("probe channel unsupported op \(op)")
        }
    }

    func close() {}
}

final class TransportKindTests: XCTestCase {
    func testUsesDatagramFollowsTransportKind() {
        let udp = PagingProbeChannel(label: "TCP 16869", transport: .udp)
        XCTAssertTrue(udp.usesDatagram)
        let tcp = PagingProbeChannel(label: "UDP 16869", transport: .tcp)
        XCTAssertFalse(tcp.usesDatagram)
    }

    /// label 写着 TCP，但 transport 是 UDP：必须走 UDP 分页目录分支。
    func testTCPLabelWithUDPTransportStillPages() throws {
        let channel = PagingProbeChannel(label: "TCP 16869", transport: .udp)
        let catalog = try MthClient(channel: channel).catalog()
        XCTAssertEqual(channel.listRequests.map(\.offset), [0, 4])
        XCTAssertEqual(channel.listRequests.map(\.length), [4, 4])
        XCTAssertEqual(catalog.slots.count, 8)
        XCTAssertEqual(catalog.activeSlot, 3)
        XCTAssertEqual(catalog.seq, 99)
        XCTAssertTrue(catalog.slots[0].used)
        XCTAssertEqual(catalog.slots[0].slug, "probe_slot")
        XCTAssertEqual(catalog.slots[0].crc32, 0x1234_5678)
    }

    /// label 写着 UDP，但 transport 是 TCP：必须走单次 LIST 分支，不分页。
    func testUDPLabelWithTCPTransportDoesNotPage() throws {
        let channel = PagingProbeChannel(label: "UDP 16869", transport: .tcp)
        let catalog = try MthClient(channel: channel).catalog()
        XCTAssertEqual(channel.listRequests.count, 1)
        XCTAssertEqual(channel.listRequests.first?.offset, 0)
        XCTAssertEqual(channel.listRequests.first?.length, 0)
        XCTAssertEqual(catalog.activeSlot, 3)
        XCTAssertTrue(catalog.slots[0].used)
    }
}

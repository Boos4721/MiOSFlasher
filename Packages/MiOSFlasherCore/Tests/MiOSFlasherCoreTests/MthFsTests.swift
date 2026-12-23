import XCTest
@testable import MiOSFlasherCore

/// v1.6.4 /data 文件管理协议（FS_STAT 48 / FS_LIST 49 / FS_DELETE 50），
/// 响应布局与上游 miosflasher v1.6.4 一致。
final class MthFsTests: XCTestCase {
    private func putU32(_ bytes: inout [UInt8], at offset: Int, _ value: UInt32) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    func testParseFsStat() throws {
        var rsp = [UInt8](repeating: 0, count: 48)
        putU32(&rsp, at: 16, 24)            // payload length
        putU32(&rsp, at: 24, 16_777_216)    // total
        putU32(&rsp, at: 28, 8_000_000)     // free
        putU32(&rsp, at: 32, 8_777_216)     // used
        putU32(&rsp, at: 36, 2_500_000)     // mios
        putU32(&rsp, at: 40, 900_000)       // orphan
        rsp[44] = 0x00; rsp[45] = 0x10      // block size 4096
        rsp[46] = 12                        // mios files
        rsp[47] = 3                         // orphan files
        let stat = try MthClient.parseFsStat(rsp, cleaned: false)
        XCTAssertEqual(stat.totalBytes, 16_777_216)
        XCTAssertEqual(stat.freeBytes, 8_000_000)
        XCTAssertEqual(stat.usedBytes, 8_777_216)
        XCTAssertEqual(stat.miosBytes, 2_500_000)
        XCTAssertEqual(stat.orphanBytes, 900_000)
        XCTAssertEqual(stat.blockSize, 4096)
        XCTAssertEqual(stat.miosFiles, 12)
        XCTAssertEqual(stat.orphanFiles, 3)
        XCTAssertEqual(stat.reclaimedBytes, 0)
        XCTAssertEqual(stat.reclaimedFiles, 0)
        XCTAssertEqual(stat.usedFraction, 8_777_216.0 / 16_777_216.0, accuracy: 0.0001)
    }

    func testParseFsStatCleanedReclaimed() throws {
        var rsp = [UInt8](repeating: 0, count: 48)
        rsp[6] = 2                          // reclaimed files (slot field)
        putU32(&rsp, at: 12, 900_000)       // reclaimed bytes (offset field)
        putU32(&rsp, at: 16, 24)
        putU32(&rsp, at: 24, 16_777_216)
        let stat = try MthClient.parseFsStat(rsp, cleaned: true)
        XCTAssertEqual(stat.reclaimedFiles, 2)
        XCTAssertEqual(stat.reclaimedBytes, 900_000)
    }

    func testParseFsStatRejectsShort() {
        XCTAssertThrowsError(try MthClient.parseFsStat([UInt8](repeating: 0, count: 24), cleaned: false))
    }

    func testParseFsListPage() throws {
        var rsp = [UInt8](repeating: 0, count: 24 + 2 * 72)
        rsp[6] = 1                          // hasMore
        putU32(&rsp, at: 12, 2)             // count
        putU32(&rsp, at: 16, 144)           // payload length
        // entry 0: file stage.tmp
        putU32(&rsp, at: 24, 123_456)
        rsp[24 + 4] = 0; rsp[24 + 5] = 7
        let name0 = Array("stage.tmp".utf8)
        rsp.replaceSubrange((24 + 8)..<(24 + 8 + name0.count), with: name0)
        // entry 1: directory slot_0
        let base = 24 + 72
        putU32(&rsp, at: base, 0)
        rsp[base + 4] = 1; rsp[base + 5] = 0
        let name1 = Array("slot_0".utf8)
        rsp.replaceSubrange((base + 8)..<(base + 8 + name1.count), with: name1)

        let page = try MthClient.parseFsListPage(rsp, directory: "/data/mios")
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.count, 2)
        XCTAssertEqual(page.entries.count, 2)
        XCTAssertEqual(page.entries[0].name, "stage.tmp")
        XCTAssertEqual(page.entries[0].path, "/data/mios/stage.tmp")
        XCTAssertEqual(page.entries[0].size, 123_456)
        XCTAssertFalse(page.entries[0].isDirectory)
        XCTAssertEqual(page.entries[0].tag, 7)
        XCTAssertEqual(page.entries[1].path, "/data/mios/slot_0")
        XCTAssertTrue(page.entries[1].isDirectory)
    }

    func testParseFsListPageRejectsBadCount() {
        var rsp = [UInt8](repeating: 0, count: 24)
        putU32(&rsp, at: 12, 9)
        XCTAssertThrowsError(try MthClient.parseFsListPage(rsp, directory: "/data"))
    }

    func testNormalizeDataPath() {
        XCTAssertEqual(MthClient.normalizeDataPath("/data"), "/data")
        XCTAssertEqual(MthClient.normalizeDataPath("/data/mios/"), "/data/mios")
        XCTAssertEqual(MthClient.normalizeDataPath("/data/mios/stage.tmp"), "/data/mios/stage.tmp")
        XCTAssertNil(MthClient.normalizeDataPath("/etc/passwd"))
        XCTAssertNil(MthClient.normalizeDataPath("/data/../etc"))
        XCTAssertNil(MthClient.normalizeDataPath("data/mios"))
        XCTAssertNil(MthClient.normalizeDataPath(""))
    }

    func testFsOpsAndToken() {
        XCTAssertEqual(MthClient.Op.fsStat.rawValue, 48)
        XCTAssertEqual(MthClient.Op.fsList.rawValue, 49)
        XCTAssertEqual(MthClient.Op.fsDelete.rawValue, 50)
        XCTAssertEqual(MthClient.fsDeleteSystemToken, 165)
    }
}

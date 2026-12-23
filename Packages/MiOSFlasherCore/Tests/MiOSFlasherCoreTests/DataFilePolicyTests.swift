import XCTest
@testable import MiOSFlasherCore

final class DataFilePolicyTests: XCTestCase {
    func testParentAndBreadcrumbs() {
        XCTAssertNil(DataFilePolicy.parentPath(of: "/data"))
        XCTAssertEqual(DataFilePolicy.parentPath(of: "/data/mios"), "/data")
        XCTAssertEqual(DataFilePolicy.parentPath(of: "/data/mios/sub/"), "/data/mios")
        XCTAssertNil(DataFilePolicy.parentPath(of: "/etc/passwd"))
        XCTAssertEqual(DataFilePolicy.breadcrumbs(of: "/data/mios/sub"),
                       ["/data", "/data/mios", "/data/mios/sub"])
        XCTAssertEqual(DataFilePolicy.breadcrumbs(of: "/data"), ["/data"])
        XCTAssertTrue(DataFilePolicy.breadcrumbs(of: "/etc").isEmpty)
        XCTAssertTrue(DataFilePolicy.isBrowsable("/data/mios"))
        XCTAssertFalse(DataFilePolicy.isBrowsable("/data/../etc"))
    }

    func testSlotNumberExtraction() {
        XCTAssertEqual(DataFilePolicy.slotNumber(inFileName: "slot_0"), 0)
        XCTAssertEqual(DataFilePolicy.slotNumber(inFileName: "slot3_a.ntm"), 3)
        XCTAssertEqual(DataFilePolicy.slotNumber(inFileName: "theme_slot_7_b"), 7)
        XCTAssertEqual(DataFilePolicy.slotNumber(inFileName: "SLOT-2.NTM"), 2)
        XCTAssertNil(DataFilePolicy.slotNumber(inFileName: "stage.tmp"))
        XCTAssertNil(DataFilePolicy.slotNumber(inFileName: "slot_8"), "超出槽位范围不算槽位文件")
        XCTAssertNil(DataFilePolicy.slotNumber(inFileName: "slot_x"))
        XCTAssertNil(DataFilePolicy.slotNumber(inFileName: "myslot"))
    }

    func testClassify() {
        XCTAssertEqual(DataFilePolicy.classify(name: "sub", isDirectory: true), .directory)
        XCTAssertEqual(DataFilePolicy.classify(name: "slot_1", isDirectory: true), .slotFile(slot: 1))
        XCTAssertEqual(DataFilePolicy.classify(name: "stage.tmp", isDirectory: false), .temporary)
        XCTAssertEqual(DataFilePolicy.classify(name: "a.ntm", isDirectory: false), .themePackage)
        XCTAssertEqual(DataFilePolicy.classify(name: "config.json", isDirectory: false), .config)
        XCTAssertEqual(DataFilePolicy.classify(name: "readme.txt", isDirectory: false), .file)
    }

    func testDeleteForbiddenPaths() {
        for path in ["/data", "/data/mios", "/etc/passwd", "/data/../etc", ""] {
            let d = DataFilePolicy.deleteDecision(path: path, isDirectory: false,
                                                  activeSlot: 0, usedSlots: [0])
            XCTAssertTrue(d.isForbidden, path)
        }
        // /data/mios 之外的系统路径禁止删。
        let system = DataFilePolicy.deleteDecision(path: "/data/system.bin", isDirectory: false,
                                                   activeSlot: nil, usedSlots: [])
        XCTAssertTrue(system.isForbidden)
        XCTAssertTrue(system.reason?.contains("系统") == true)
    }

    func testDeleteActiveSlotForbidden() {
        let d = DataFilePolicy.deleteDecision(path: "/data/mios/slot_2_a.ntm", isDirectory: false,
                                              activeSlot: 2, usedSlots: [2])
        XCTAssertTrue(d.isForbidden)
        XCTAssertTrue(d.reason?.contains("正在使用") == true)
        // 槽位子目录里的文件同样受保护。
        let nested = DataFilePolicy.deleteDecision(path: "/data/mios/slot_2/theme.ntm",
                                                   isDirectory: false,
                                                   activeSlot: 2, usedSlots: [2])
        XCTAssertTrue(nested.isForbidden)
    }

    func testDeleteUsedAndOrphanSlotStrongWarning() {
        let used = DataFilePolicy.deleteDecision(path: "/data/mios/slot_1_a.ntm", isDirectory: false,
                                                 activeSlot: 2, usedSlots: [1, 2])
        guard case .strongWarning = used else { return XCTFail("已安装槽位应强警告") }
        let orphan = DataFilePolicy.deleteDecision(path: "/data/mios/slot_5_b.ntm", isDirectory: false,
                                                   activeSlot: 2, usedSlots: [2])
        guard case .strongWarning = orphan else { return XCTFail("槽位残留应强警告") }
    }

    func testDeleteAllowedAndWarnings() {
        XCTAssertEqual(DataFilePolicy.deleteDecision(path: "/data/mios/stage.tmp",
                                                     isDirectory: false,
                                                     activeSlot: 0, usedSlots: [0]),
                       .allowed)
        XCTAssertEqual(DataFilePolicy.deleteDecision(path: "/data/mios/notes.txt",
                                                     isDirectory: false,
                                                     activeSlot: nil, usedSlots: []),
                       .allowed)
        guard case .strongWarning = DataFilePolicy.deleteDecision(
            path: "/data/mios/config.json", isDirectory: false, activeSlot: nil, usedSlots: [])
        else { return XCTFail("配置文件应强警告") }
        guard case .strongWarning = DataFilePolicy.deleteDecision(
            path: "/data/mios/empty_dir", isDirectory: true, activeSlot: nil, usedSlots: [])
        else { return XCTFail("目录应强警告") }
        guard case .strongWarning = DataFilePolicy.deleteDecision(
            path: "/data/mios/theme.ntm", isDirectory: false, activeSlot: nil, usedSlots: [])
        else { return XCTFail("主题包应强警告") }
    }

    func testUnsupportedClassification() {
        XCTAssertTrue(DataFilePolicy.isUnsupportedFirmwareError(isStatusError: true))
        XCTAssertFalse(DataFilePolicy.isUnsupportedFirmwareError(isStatusError: false))
        XCTAssertTrue(DataFilePolicy.unsupportedMessage.contains("不支持"))
    }
}

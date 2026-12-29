import XCTest
@testable import MiOSFlasherCore

/// build81 刷机「不保留主题数据」：只删 /data/mios/*.ntm，逐个复查，失败逐个报出。
final class ThemeDataWipeTests: XCTestCase {

    private func entry(_ path: String, isDirectory: Bool = false) -> MthClient.FsEntry {
        MthClient.FsEntry(name: (path as NSString).lastPathComponent, path: path,
                          size: 100, isDirectory: isDirectory)
    }

    // MARK: 路径守卫 / 穿越防护

    func testPathGuardAllowsOnlyMiosRootNtmFiles() {
        XCTAssertTrue(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/asuka.ntm", isDirectory: false))
        XCTAssertTrue(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/slot_1_a.ntm", isDirectory: false))
        XCTAssertTrue(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/Theme.NTM", isDirectory: false))
        // 子目录里的 .ntm 不在范围内（只删 /data/mios 根目录下）。
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/slot_0/theme.ntm", isDirectory: false))
        // 穿越与伪装。
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/../etc/x.ntm", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/..\\x.ntm", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios2/x.ntm", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/x.ntm", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/etc/x.ntm", isDirectory: false))
        // 非 .ntm 与目录不动。
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/config.json", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/stage.tmp", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/x.ntm.bak", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/.ntm", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios", isDirectory: false))
        XCTAssertFalse(ThemeDataWipePolicy.isDeletableThemePath("/data/mios/fake.ntm", isDirectory: true))
    }

    func testTargetsFiltersAndDedupes() {
        let entries = [
            entry("/data/mios/b.ntm"),
            entry("/data/mios/config.json"),
            entry("/data/mios/a.ntm"),
            entry("/data/mios/a.ntm"),
            entry("/data/mios/slot_0", isDirectory: true),
            entry("/data/mios/slot_0/c.ntm"),
            entry("/data/other.ntm"),
        ]
        XCTAssertEqual(ThemeDataWipePolicy.targets(from: entries),
                       ["/data/mios/a.ntm", "/data/mios/b.ntm"])
    }

    func testStrongWarningWording() {
        let warning = ThemeDataWipePolicy.strongWarning
        XCTAssertTrue(warning.contains("不保留主题数据"), warning)
        XCTAssertTrue(warning.contains("不可恢复"), warning)
        XCTAssertTrue(warning.contains("重新上传"), warning)
        XCTAssertTrue(warning.contains("刷写失败"), warning)
        XCTAssertTrue(warning.contains("中止刷机"), warning)
    }

    func testMergedAcknowledgement() {
        // 跨版本警告与删主题共用一个确认：任一成立都要确认，不叠弹窗。
        XCTAssertTrue(ThemeDataWipePolicy.acknowledgementRequired(
            reportRequiresExplicitConfirmation: true, discardThemeData: false, isFirmwareFlash: true))
        XCTAssertTrue(ThemeDataWipePolicy.acknowledgementRequired(
            reportRequiresExplicitConfirmation: false, discardThemeData: true, isFirmwareFlash: true))
        XCTAssertTrue(ThemeDataWipePolicy.acknowledgementRequired(
            reportRequiresExplicitConfirmation: true, discardThemeData: true, isFirmwareFlash: true))
        XCTAssertFalse(ThemeDataWipePolicy.acknowledgementRequired(
            reportRequiresExplicitConfirmation: false, discardThemeData: false, isFirmwareFlash: true))
        // 主题启用场景不因刷机勾选增加确认。
        XCTAssertFalse(ThemeDataWipePolicy.acknowledgementRequired(
            reportRequiresExplicitConfirmation: false, discardThemeData: true, isFirmwareFlash: false))
    }

    // MARK: 执行器（假通道）

    private final class FakeChannel {
        var files: [String]
        var deleteFailures: Set<String> = []       // 删除抛错且文件仍在
        var deleteLostAck: Set<String> = []        // 文件已删但应答丢失抛错
        var listFailuresRemaining = 0              // 前 N 次 list 抛错（断连）
        var deletedPaths: [String] = []
        var reconnectCount = 0
        struct Boom: Error {}
        init(files: [String]) { self.files = files }
        func list() throws -> [MthClient.FsEntry] {
            if listFailuresRemaining > 0 {
                listFailuresRemaining -= 1
                throw Boom()
            }
            return files.map {
                MthClient.FsEntry(name: ($0 as NSString).lastPathComponent, path: $0,
                                  size: 100, isDirectory: $0.hasSuffix("/"))
            }
        }
        func delete(_ path: String) throws -> Int {
            deletedPaths.append(path)
            if deleteLostAck.contains(path) {
                files.removeAll { $0 == path }
                throw Boom()
            }
            if deleteFailures.contains(path) { throw Boom() }
            files.removeAll { $0 == path }
            return 100
        }
        func reconnect() throws { reconnectCount += 1 }
        func run(maxReconnects: Int = 3) -> ThemeDataWipeOutcome {
            ThemeDataWipeRunner.run(list: list, delete: delete,
                                    reconnect: reconnect, maxReconnects: maxReconnects)
        }
    }

    func testWipeDeletesOnlyNtmAndVerifies() {
        let channel = FakeChannel(files: ["/data/mios/a.ntm", "/data/mios/config.json",
                                          "/data/mios/slot_2_b.ntm", "/data/mios/stage.tmp"])
        let outcome = channel.run()
        XCTAssertTrue(outcome.succeeded, outcome.summary)
        XCTAssertEqual(outcome.deleted, ["/data/mios/a.ntm", "/data/mios/slot_2_b.ntm"])
        XCTAssertEqual(channel.files, ["/data/mios/config.json", "/data/mios/stage.tmp"])
        XCTAssertTrue(outcome.summary.contains("已删除并复查确认 2 个"), outcome.summary)
    }

    func testWipeWithNoNtmSucceedsWithoutDeleting() {
        let channel = FakeChannel(files: ["/data/mios/config.json"])
        let outcome = channel.run()
        XCTAssertTrue(outcome.succeeded, outcome.summary)
        XCTAssertEqual(outcome.targetCount, 0)
        XCTAssertTrue(channel.deletedPaths.isEmpty)
        XCTAssertTrue(outcome.summary.contains("没有 .ntm"), outcome.summary)
    }

    func testPartialFailureNamesRemainingAndDoesNotClaimSuccess() {
        let channel = FakeChannel(files: ["/data/mios/a.ntm", "/data/mios/b.ntm", "/data/mios/c.ntm"])
        channel.deleteFailures = ["/data/mios/b.ntm"]
        let outcome = channel.run()
        XCTAssertFalse(outcome.succeeded)
        XCTAssertEqual(outcome.deleted, ["/data/mios/a.ntm", "/data/mios/c.ntm"])
        XCTAssertEqual(outcome.remaining, ["/data/mios/b.ntm"])
        XCTAssertTrue(outcome.summary.contains("b.ntm"), outcome.summary)
        XCTAssertTrue(outcome.summary.contains("中止刷机"), outcome.summary)
    }

    func testLostDeleteAckRecoveredByRelist() {
        let channel = FakeChannel(files: ["/data/mios/a.ntm"])
        channel.deleteLostAck = ["/data/mios/a.ntm"]
        let outcome = channel.run()
        XCTAssertTrue(outcome.succeeded, outcome.summary)
        XCTAssertEqual(outcome.deleted, ["/data/mios/a.ntm"])
        XCTAssertGreaterThanOrEqual(outcome.reconnects, 1)
    }

    func testListDisconnectRecoversViaReconnect() {
        let channel = FakeChannel(files: ["/data/mios/a.ntm"])
        channel.listFailuresRemaining = 2
        let outcome = channel.run()
        XCTAssertTrue(outcome.succeeded, outcome.summary)
        XCTAssertEqual(outcome.reconnects, 2)
    }

    func testUnreachableListIsUnverifiedNotSuccess() {
        let channel = FakeChannel(files: ["/data/mios/a.ntm"])
        channel.listFailuresRemaining = 99
        let outcome = channel.run(maxReconnects: 2)
        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(outcome.unverified)
        XCTAssertTrue(channel.deletedPaths.isEmpty, "清单都读不到时不得盲删")
        XCTAssertTrue(outcome.summary.contains("中止刷机"), outcome.summary)
    }

    func testTruncatedListingIsUnverifiedNotSuccess() {
        // FS_LIST 上限 256 项：满额清单可能藏着看不见的 .ntm，不假报删净。
        var files = ["/data/mios/a.ntm"]
        files += (0..<260).map { "/data/mios/f\($0).json" }
        let channel = FakeChannel(files: files)
        let outcome = channel.run()
        XCTAssertFalse(outcome.succeeded)
        XCTAssertTrue(outcome.unverified)
        XCTAssertTrue(outcome.summary.contains("中止刷机"), outcome.summary)
    }

    func testNewNtmAppearingDuringWipeIsReportedRemaining() {
        let channel = FakeChannel(files: ["/data/mios/a.ntm"])
        let outcome = ThemeDataWipeRunner.run(
            list: channel.list,
            delete: { path in
                let freed = try channel.delete(path)
                channel.files.append("/data/mios/late.ntm")
                return freed
            },
            reconnect: channel.reconnect)
        XCTAssertFalse(outcome.succeeded)
        XCTAssertEqual(outcome.remaining, ["/data/mios/late.ntm"])
        XCTAssertTrue(outcome.summary.contains("late.ntm"), outcome.summary)
    }
}

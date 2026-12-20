import XCTest
@testable import MiOSFlasherCore

final class ThemeFolderWatcherTests: XCTestCase {
    private func validValidation() -> NtmValidation {
        .valid(ThemePackageInfo(title: "EVA", slug: "eva_system01", size: 100,
                                fullCrc32: 0x1234, flags: NtmFlags(0x1FF)))
    }

    private func scanItem(path: String = "/tmp/build/eva.ntm",
                          fileName: String = "eva.ntm",
                          bytes: [UInt8] = [1, 2, 3, 4],
                          modifiedAt: Date = Date(timeIntervalSince1970: 1000)) -> WatchedThemeScanItem {
        WatchedThemeScanItem(path: path,
                             fileName: fileName,
                             fingerprint: ThemeFileFingerprint.make(data: bytes, modifiedAt: modifiedAt),
                             validation: validValidation())
    }

    func testFingerprintIsContentAddressed() {
        let a = ThemeFileFingerprint.make(data: [1, 2, 3], modifiedAt: Date(timeIntervalSince1970: 10))
        let b = ThemeFileFingerprint.make(data: [1, 2, 3], modifiedAt: Date(timeIntervalSince1970: 10))
        let c = ThemeFileFingerprint.make(data: [1, 2, 4], modifiedAt: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a.sha256, c.sha256)
        XCTAssertEqual(a.size, 3)
        XCTAssertEqual(a.sha256.count, 64)
    }

    func testChangeDetectionForHashMtimeSizeAndNewFile() {
        let base = ThemeFileFingerprint.make(data: [1, 2, 3], modifiedAt: Date(timeIntervalSince1970: 10))
        XCTAssertTrue(WatchedFolderState.isChanged(previous: nil, current: base), "new file counts as change")
        XCTAssertFalse(WatchedFolderState.isChanged(previous: base, current: base))

        let newerMtime = ThemeFileFingerprint.make(data: [1, 2, 3], modifiedAt: Date(timeIntervalSince1970: 11))
        XCTAssertTrue(WatchedFolderState.isChanged(previous: base, current: newerMtime), "mtime diff")

        let differentHash = ThemeFileFingerprint.make(data: [1, 2, 4], modifiedAt: Date(timeIntervalSince1970: 10))
        XCTAssertTrue(WatchedFolderState.isChanged(previous: base, current: differentHash), "hash diff")

        let differentSize = ThemeFileFingerprint.make(data: [1, 2, 3, 4], modifiedAt: Date(timeIntervalSince1970: 10))
        XCTAssertTrue(WatchedFolderState.isChanged(previous: base, current: differentSize), "size diff")
    }

    func testApplyScanEmitsChangesAndKeepsUpdatedTimestamp() {
        var state = WatchedFolderState(folderName: "build")
        let t1 = Date(timeIntervalSince1970: 100_000)
        let first = state.applyScan([scanItem(bytes: [1, 2, 3], modifiedAt: Date(timeIntervalSince1970: 50))], now: t1)
        XCTAssertEqual(first.count, 1)
        XCTAssertTrue(first[0].isNewFile)
        XCTAssertEqual(state.entries.count, 1)
        XCTAssertEqual(state.entries[0].updatedAt, t1)
        XCTAssertEqual(state.entries[0].updatedBadgeText, "更新 \(WatchedFolderState.updatedTimeLabel(t1))")

        // Same file, unchanged -> no change, timestamp retained.
        let t2 = Date(timeIntervalSince1970: 200_000)
        let second = state.applyScan([scanItem(bytes: [1, 2, 3], modifiedAt: Date(timeIntervalSince1970: 50))], now: t2)
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(state.entries[0].updatedAt, t1, "badge time must not refresh without a change")

        // Same mtime but different bytes -> hash diff still detected.
        let t3 = Date(timeIntervalSince1970: 300_000)
        let third = state.applyScan([scanItem(bytes: [9, 9, 9], modifiedAt: Date(timeIntervalSince1970: 50))], now: t3)
        XCTAssertEqual(third.count, 1)
        XCTAssertTrue(third[0].contentHashChanged)
        XCTAssertFalse(third[0].modifiedAtChanged)
        XCTAssertFalse(third[0].isNewFile)
        XCTAssertEqual(state.entries[0].updatedAt, t3)
        XCTAssertEqual(third[0].current.size, 3)
    }

    func testApplyScanSortsEntriesAndDropsDeletedFiles() {
        var state = WatchedFolderState(folderName: "build")
        let now = Date(timeIntervalSince1970: 500)
        _ = state.applyScan([
            scanItem(path: "/b/zeta.ntm", fileName: "Zeta.ntm"),
            scanItem(path: "/b/alpha.ntm", fileName: "alpha.ntm")
        ], now: now)
        XCTAssertEqual(state.entries.map(\.fileName), ["alpha.ntm", "Zeta.ntm"])

        let survivors = state.applyScan([scanItem(path: "/b/zeta.ntm", fileName: "Zeta.ntm")], now: now)
        XCTAssertTrue(survivors.isEmpty)
        XCTAssertEqual(state.entries.map(\.fileName), ["Zeta.ntm"])
        XCTAssertNil(state.entry(forPath: "/b/alpha.ntm"))
        XCTAssertNotNil(state.entry(forPath: "/b/zeta.ntm"))
    }

    func testReloadDecisionOnlyForCurrentlyOpenFile() {
        let change = WatchedThemeChange(path: "/tmp/build/eva.ntm",
                                        fileName: "eva.ntm",
                                        previous: nil,
                                        current: ThemeFileFingerprint.make(data: [1], modifiedAt: Date()),
                                        detectedAt: Date())
        XCTAssertTrue(WatchedFolderState.shouldReloadSimulator(change: change, openThemePath: "/tmp/build/eva.ntm"))
        XCTAssertTrue(WatchedFolderState.shouldReloadSimulator(change: change, openThemePath: "/tmp/build/./eva.ntm"),
                      "standardized path comparison")
        XCTAssertFalse(WatchedFolderState.shouldReloadSimulator(change: change, openThemePath: "/tmp/build/bmw.ntm"))
        XCTAssertFalse(WatchedFolderState.shouldReloadSimulator(change: change, openThemePath: nil))
        XCTAssertFalse(WatchedFolderState.shouldReloadSimulator(change: change, openThemePath: ""))
    }

    func testUpdatedTimeLabelFormatsHHmm() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9, minute: 5))!
        XCTAssertEqual(WatchedFolderState.updatedTimeLabel(date, timeZone: TimeZone(secondsFromGMT: 0)!), "09:05")
        XCTAssertEqual(WatchedFolderState.updatedTimeLabel(date, timeZone: TimeZone(secondsFromGMT: 8 * 3600)!), "17:05")
    }

    func testEntryExposesThemeFileEntryAndBadge() {
        var state = WatchedFolderState()
        let now = Date(timeIntervalSince1970: 0)
        _ = state.applyScan([scanItem()], now: now)
        let entry = state.entries[0]
        XCTAssertEqual(entry.displayName, "EVA")
        XCTAssertTrue(entry.isValid)
        XCTAssertNotNil(entry.updatedBadgeText)
        let fileEntry = entry.fileEntry
        XCTAssertEqual(fileEntry.path, "/tmp/build/eva.ntm")
        XCTAssertEqual(fileEntry.fileName, "eva.ntm")
        XCTAssertTrue(fileEntry.isValid)
    }

    func testPreferencesPersistBookmarkAndName() {
        let suiteName = "ThemeFolderWatcherTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var prefs = WatchedFolderPreferences(defaults: defaults)
        XCTAssertFalse(prefs.isConfigured)
        let bookmark = Data([0xAA, 0xBB, 0xCC])
        prefs.save(bookmark: bookmark, name: "ThemeBuild")
        XCTAssertTrue(prefs.isConfigured)
        XCTAssertEqual(prefs.bookmarkData, bookmark)
        XCTAssertEqual(prefs.folderName, "ThemeBuild")
        prefs.clear()
        XCTAssertFalse(prefs.isConfigured)
        XCTAssertNil(prefs.bookmarkData)
        XCTAssertNil(prefs.folderName)
    }
}

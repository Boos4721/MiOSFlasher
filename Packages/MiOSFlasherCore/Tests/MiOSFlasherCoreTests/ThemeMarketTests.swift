import XCTest
@testable import MiOSFlasherCore

final class ThemeMarketTests: XCTestCase {
    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func realIndexData() throws -> Data {
        try Data(contentsOf: repoRoot().appendingPathComponent("themes/index.json"))
    }

    private func realMinimalData() throws -> [UInt8] {
        let url = repoRoot().appendingPathComponent("themes/pure_minimal/pure_minimal.ntm")
        return [UInt8](try Data(contentsOf: url))
    }

    // MARK: - 真实索引

    func testParsesRealMarketIndex() throws {
        let data = try realIndexData()
        guard case .success(let index) = ThemeMarketIndexParser.parse(data) else {
            return XCTFail("真实 themes/index.json 必须可解析")
        }
        XCTAssertEqual(index.version, 1)
        XCTAssertEqual(index.themes.count, 3)
        let entry = try XCTUnwrap(index.themes.first)
        XCTAssertEqual(entry.id, "pure_minimal")
        XCTAssertEqual(entry.author, "Boos4721")
        XCTAssertEqual(entry.size, 759_008)
        XCTAssertEqual(entry.sha256, "7c0b752ea60c4418ece1fd033f88887f4925af4495a48aaecfd826fadc10ff54")
        XCTAssertEqual(entry.crc32, "0x1025abc5")
        XCTAssertEqual(entry.firmware, "1.6.5")
        XCTAssertEqual(entry.fileName, "pure_minimal.ntm")
        let ranger = try XCTUnwrap(index.themes.first(where: { $0.id == "ranger" }))
        XCTAssertEqual(ranger.version, "1.2.5")
        XCTAssertEqual(ranger.size, 266_552)
        XCTAssertEqual(ranger.fileName, "ranger.ntm")
        let ktm = try XCTUnwrap(index.themes.first(where: { $0.id == "ktm_990" }))
        XCTAssertEqual(ktm.version, "1.0.2")
        XCTAssertEqual(ktm.size, 893_676)
        XCTAssertEqual(ktm.fileName, "ktm_990.ntm")
        XCTAssertEqual(entry.downloadURL.absoluteString,
                       "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/pure_minimal/pure_minimal.ntm")
        // 下载候选（build47）：多镜像竞速名单。
        XCTAssertEqual(entry.downloadCandidates.map(\.absoluteString), [
            "https://cdn.jsdelivr.net/gh/Boos4721/MiOSFlasher@main/themes/pure_minimal/pure_minimal.ntm",
            "https://fastly.jsdelivr.net/gh/Boos4721/MiOSFlasher@main/themes/pure_minimal/pure_minimal.ntm",
            "https://gcore.jsdelivr.net/gh/Boos4721/MiOSFlasher@main/themes/pure_minimal/pure_minimal.ntm",
            "https://gh-proxy.org/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/pure_minimal/pure_minimal.ntm",
            "https://gh-proxy.com/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/pure_minimal/pure_minimal.ntm",
            "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/pure_minimal/pure_minimal.ntm",
            "https://ghproxy.net/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/pure_minimal/pure_minimal.ntm"
        ])
        XCTAssertEqual(ThemeMarketEndpoint.indexCandidates.map(\.host),
                       ["cdn.jsdelivr.net", "fastly.jsdelivr.net", "gcore.jsdelivr.net",
                        "gh-proxy.org", "gh-proxy.com", "raw.githubusercontent.com", "ghproxy.net"])
    }

    func testRealThemeJSONMatchesIndexEntry() throws {
        let indexData = try realIndexData()
        let themeData = try Data(contentsOf: repoRoot().appendingPathComponent("themes/pure_minimal/theme.json"))
        let indexJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: indexData) as? [String: Any])
        let themes = try XCTUnwrap(indexJSON["themes"] as? [[String: Any]])
        let themeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: themeData) as? [String: Any])
        XCTAssertEqual(NSDictionary(dictionary: themes[0]), NSDictionary(dictionary: themeJSON))
    }

    // MARK: - 索引解析拒绝路径

    private func indexJSON(themes: [[String: Any]], version: Int = 1) -> Data {
        let object: [String: Any] = ["version": version, "themes": themes]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private func validEntry() -> [String: Any] {
        ["id": "demo_theme", "name": "演示", "author": "Tester",
         "description": "测试主题", "version": "1", "size": 100,
         "sha256": String(repeating: "a", count: 64), "crc32": "0x1234abcd",
         "preview": "demo_theme/preview.png", "download": "demo_theme/demo_theme.ntm",
         "firmware": "1.6.2", "license": "MIT"]
    }

    func testParserRejectsBadIndexes() {
        XCTAssertEqual(ThemeMarketIndexParser.parse(Data()), .failure(.empty))
        XCTAssertEqual(ThemeMarketIndexParser.parse(Data("not json".utf8)), .failure(.notJSON))
        XCTAssertEqual(ThemeMarketIndexParser.parse(indexJSON(themes: [validEntry()], version: 2)),
                       .failure(.unsupportedVersion(2)))
        let oversize = Data(repeating: 0x20, count: ThemeMarketEndpoint.maxIndexBytes + 1)
        XCTAssertEqual(ThemeMarketIndexParser.parse(oversize),
                       .failure(.tooLarge(ThemeMarketEndpoint.maxIndexBytes + 1)))

        var badID = validEntry(); badID["id"] = "Bad-ID"
        guard case .failure(.invalidEntry) = ThemeMarketIndexParser.parse(indexJSON(themes: [badID])) else {
            return XCTFail("非法 id 必须拒绝")
        }
        var badSHA = validEntry(); badSHA["sha256"] = "xyz"
        guard case .failure(.invalidEntry) = ThemeMarketIndexParser.parse(indexJSON(themes: [badSHA])) else {
            return XCTFail("非法 sha256 必须拒绝")
        }
        var badSize = validEntry(); badSize["size"] = ThemeMarketEndpoint.maxThemeBytes + 1
        guard case .failure(.invalidEntry) = ThemeMarketIndexParser.parse(indexJSON(themes: [badSize])) else {
            return XCTFail("超限 size 必须拒绝")
        }
        var escape = validEntry(); escape["download"] = "demo_theme/../evil.ntm"
        guard case .failure(.invalidEntry) = ThemeMarketIndexParser.parse(indexJSON(themes: [escape])) else {
            return XCTFail("路径穿越必须拒绝")
        }
        var otherDir = validEntry(); otherDir["preview"] = "other/preview.png"
        guard case .failure(.invalidEntry) = ThemeMarketIndexParser.parse(indexJSON(themes: [otherDir])) else {
            return XCTFail("跨目录路径必须拒绝")
        }
        var missing = validEntry(); missing.removeValue(forKey: "author")
        guard case .failure(.invalidEntry) = ThemeMarketIndexParser.parse(indexJSON(themes: [missing])) else {
            return XCTFail("缺字段必须拒绝")
        }
        XCTAssertEqual(ThemeMarketIndexParser.parse(indexJSON(themes: [validEntry(), validEntry()])),
                       .failure(.duplicateID("demo_theme")))
    }

    // MARK: - 下载校验

    func testDownloadPolicyAcceptsRealMinimalPackage() throws {
        let data = try realMinimalData()
        guard case .success(let index) = ThemeMarketIndexParser.parse(try realIndexData()),
              let entry = index.themes.first else {
            return XCTFail("索引解析失败")
        }
        guard case .success(let preview) = ThemeMarketDownloadPolicy.evaluate(
            entry: entry, sourceURL: entry.downloadURL, data: data) else {
            return XCTFail("真实简约包必须通过市场下载校验")
        }
        XCTAssertTrue(preview.isValid)
        XCTAssertEqual(preview.sha256, entry.sha256)
        XCTAssertEqual(preview.size, entry.size)
    }

    func testDownloadPolicyRejectsMismatches() throws {
        let data = try realMinimalData()
        guard case .success(let index) = ThemeMarketIndexParser.parse(try realIndexData()),
              let entry = index.themes.first else {
            return XCTFail("索引解析失败")
        }
        // 截断 → size 不符
        XCTAssertEqual(ThemeMarketDownloadPolicy.evaluate(entry: entry, sourceURL: entry.downloadURL,
                                                          data: Array(data.dropLast(10))),
                       .failure(.sizeMismatch(expected: entry.size, actual: entry.size - 10)))
        // HTML 落地页 → 准确报网页而非大小不符
        let html = [UInt8]("<!DOCTYPE html><html></html>".utf8)
        XCTAssertEqual(ThemeMarketDownloadPolicy.evaluate(entry: entry, sourceURL: entry.downloadURL,
                                                          data: html, contentType: "text/html"),
                       .failure(.share(.htmlResponse)))
        // 同大小篡改一字节 → SHA-256 硬拒绝
        var tampered = data
        tampered[tampered.count - 1] ^= 0xFF
        guard case .failure(.share(.sha256Mismatch)) = ThemeMarketDownloadPolicy.evaluate(
            entry: entry, sourceURL: entry.downloadURL, data: tampered) else {
            return XCTFail("篡改包必须被 SHA-256 拒绝")
        }
        // CRC32 写错（SHA 对）→ CRC32 拒绝
        let wrongCRC = ThemeMarketEntry(id: entry.id, name: entry.name, author: entry.author,
                                        description: entry.description, version: entry.version,
                                        size: entry.size, sha256: entry.sha256, crc32: "0x00000000",
                                        previewPath: entry.previewPath, downloadPath: entry.downloadPath,
                                        firmware: entry.firmware, license: entry.license)
        XCTAssertEqual(ThemeMarketDownloadPolicy.evaluate(entry: wrongCRC, sourceURL: entry.downloadURL,
                                                          data: data),
                       .failure(.crc32Mismatch(expected: "0x00000000", actual: entry.crc32)))
    }

    // MARK: - 市场路径与校验助手（build44 内置主题移除后）

    func testMarketEndpointsAndHelpers() {
        XCTAssertEqual(ThemeMarketEndpoint.indexURL.absoluteString,
                       "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/index.json")
        XCTAssertEqual(ThemeMarketEndpoint.guideURL.absoluteString,
                       "https://github.com/Boos4721/MiOSFlasher/blob/main/themes/README.md")
        XCTAssertEqual(ThemeMarketEndpoint.fileURL(path: "pure_minimal/pure_minimal.ntm").absoluteString,
                       "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/pure_minimal/pure_minimal.ntm")
        XCTAssertTrue(ThemeMarketSlug.isValid("pure_minimal"))
        XCTAssertTrue(ThemeMarketSlug.isValid("a1_b2"))
        XCTAssertTrue(ThemeMarketSlug.isValid("EVA-normal"))
        XCTAssertTrue(ThemeMarketSlug.isValid("Pure-Minimal"))
        XCTAssertFalse(ThemeMarketSlug.isValid("Bad Slug"))
        XCTAssertFalse(ThemeMarketSlug.isValid(""))
        XCTAssertFalse(ThemeMarketSlug.isValid(String(repeating: "a", count: 65)))
        XCTAssertEqual(ThemeMarketCRC.parse("0x1025abc5"), 0x1025_ABC5)
        XCTAssertEqual(ThemeMarketCRC.parse("1025ABC5"), 0x1025_ABC5)
        XCTAssertNil(ThemeMarketCRC.parse("0x123"))
        XCTAssertNil(ThemeMarketCRC.parse("zzzzzzzz"))
    }

    // MARK: - 缓存策略与搜索

    func testCachePolicy() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ThemeMarketCachePolicy.freshness(fetchedAt: nil, now: now), .missing)
        XCTAssertEqual(ThemeMarketCachePolicy.freshness(fetchedAt: now.addingTimeInterval(-3600), now: now), .fresh)
        XCTAssertEqual(ThemeMarketCachePolicy.freshness(fetchedAt: now.addingTimeInterval(-7 * 3600), now: now),
                       .stale(age: 7 * 3600))
        XCTAssertFalse(ThemeMarketCachePolicy.shouldRefresh(fetchedAt: now, now: now, force: false))
        XCTAssertTrue(ThemeMarketCachePolicy.shouldRefresh(fetchedAt: now, now: now, force: true))
        XCTAssertTrue(ThemeMarketCachePolicy.shouldRefresh(fetchedAt: nil, now: now, force: false))
    }

    func testSearchFilter() throws {
        guard case .success(let index) = ThemeMarketIndexParser.parse(try realIndexData()) else {
            return XCTFail("索引解析失败")
        }
        XCTAssertEqual(ThemeMarketSearch.filter(index.themes, query: "").count, 3)
        XCTAssertEqual(ThemeMarketSearch.filter(index.themes, query: "简约").count, 2)
        XCTAssertEqual(ThemeMarketSearch.filter(index.themes, query: "boos4721").count, 1)
        XCTAssertEqual(ThemeMarketSearch.filter(index.themes, query: "ktm").count, 1)
        XCTAssertEqual(ThemeMarketSearch.filter(index.themes, query: "不存在").count, 0)
    }
    // MARK: - build47 多镜像竞速

    func testMirrorCandidatesCoverMeasuredMirrors() {
        let candidates = ThemeMarketMirror.candidates(path: "pure_minimal/pure_minimal.ntm")
        let hosts = candidates.map { $0.host ?? "" }
        XCTAssertEqual(hosts, [
            "cdn.jsdelivr.net",
            "fastly.jsdelivr.net",
            "gcore.jsdelivr.net",
            "gh-proxy.org",
            "gh-proxy.com",
            "raw.githubusercontent.com",
            "ghproxy.net",
        ])
        XCTAssertTrue(candidates.allSatisfy { $0.scheme == "https" })
        XCTAssertTrue(candidates.allSatisfy { $0.absoluteString.hasSuffix("themes/pure_minimal/pure_minimal.ntm") })
        // 已失效/限流线路不收录
        XCTAssertFalse(hosts.contains("mirror.ghproxy.com"))
        XCTAssertFalse(hosts.contains("ghfast.top"))
        XCTAssertFalse(hosts.contains("cdn.statically.io"))
        // 无重复
        XCTAssertEqual(Set(candidates.map(\.absoluteString)).count, candidates.count)
    }

    func testEntryAndIndexUseMirrorCandidates() {
        let entry = ThemeMarketEntry(
            id: "pure_minimal", name: "n", author: "a", description: "d",
            version: "1", size: 759_008,
            sha256: String(repeating: "a", count: 64), crc32: "0x1025abc5",
            previewPath: "pure_minimal/preview.png",
            downloadPath: "pure_minimal/pure_minimal.ntm",
            firmware: "1.6.2", license: "MIT")
        XCTAssertEqual(entry.downloadCandidates,
                       ThemeMarketMirror.candidates(path: "pure_minimal/pure_minimal.ntm"))
        XCTAssertEqual(entry.previewCandidates,
                       ThemeMarketMirror.candidates(path: "pure_minimal/preview.png"))
        XCTAssertEqual(ThemeMarketEndpoint.indexCandidates,
                       ThemeMarketMirror.candidates(path: "index.json"))
        XCTAssertGreaterThan(entry.downloadCandidates.count, 2)
    }

    func testRaceVerdictFirstValidWins() {
        XCTAssertEqual(MarketDownloadRacePolicy.verdict(finishedValid: [], totalCandidates: 7),
                       .keepWaiting)
        XCTAssertEqual(MarketDownloadRacePolicy.verdict(finishedValid: [false, false], totalCandidates: 7),
                       .keepWaiting)
        XCTAssertEqual(MarketDownloadRacePolicy.verdict(finishedValid: [false, true], totalCandidates: 7),
                       .winner(index: 1))
        XCTAssertEqual(MarketDownloadRacePolicy.verdict(finishedValid: [true], totalCandidates: 7),
                       .winner(index: 0))
        XCTAssertEqual(MarketDownloadRacePolicy.verdict(finishedValid: [false, false, false], totalCandidates: 3),
                       .allFailed)
    }

    func testRaceProgressUsesFastestChainAndClamps() {
        XCTAssertEqual(MarketDownloadRacePolicy.progress(receivedBytes: [], expectedBytes: 100), 0)
        XCTAssertEqual(MarketDownloadRacePolicy.progress(receivedBytes: [10, 50, 30], expectedBytes: 100), 0.5)
        XCTAssertEqual(MarketDownloadRacePolicy.progress(receivedBytes: [200], expectedBytes: 100), 1)
        XCTAssertEqual(MarketDownloadRacePolicy.progress(receivedBytes: [10], expectedBytes: 0), 0)
    }

    func testSpeedLabelFormatting() {
        XCTAssertEqual(MarketDownloadRacePolicy.speedLabel(bytesPerSecond: 500), "500 B/s")
        XCTAssertEqual(MarketDownloadRacePolicy.speedLabel(bytesPerSecond: 2048), "2 KB/s")
        XCTAssertEqual(MarketDownloadRacePolicy.speedLabel(bytesPerSecond: 1_572_864), "1.5 MB/s")
    }

    // MARK: - build47 打开自动刷新

    private func diffEntry(id: String, version: String, sha: String) -> ThemeMarketEntry {
        ThemeMarketEntry(id: id, name: id, author: "a", description: "d",
                         version: version, size: 100, sha256: sha, crc32: "0x00000000",
                         previewPath: "\(id)/preview.png", downloadPath: "\(id)/\(id).ntm",
                         firmware: "1.6.2", license: "MIT")
    }

    func testIndexDiffMarksNewAndUpdated() {
        let shaA = String(repeating: "a", count: 64)
        let shaB = String(repeating: "b", count: 64)
        let old = ThemeMarketIndex(version: 1, updatedAt: nil, themes: [
            diffEntry(id: "keep", version: "1", sha: shaA),
            diffEntry(id: "bump", version: "1", sha: shaA),
            diffEntry(id: "repack", version: "1", sha: shaA),
        ])
        let new = ThemeMarketIndex(version: 1, updatedAt: nil, themes: [
            diffEntry(id: "keep", version: "1", sha: shaA),
            diffEntry(id: "bump", version: "2", sha: shaA),
            diffEntry(id: "repack", version: "1", sha: shaB),
            diffEntry(id: "fresh", version: "1", sha: shaA),
        ])
        let diff = ThemeMarketIndexDiff.diff(old: old, new: new)
        XCTAssertEqual(diff.newIDs, ["fresh"])
        XCTAssertEqual(diff.updatedIDs, ["bump", "repack"])
        XCTAssertEqual(ThemeMarketIndexDiff.noticeText(for: diff),
                       "市场已更新：新增 1 个主题，2 个主题有新版本")
    }

    func testIndexDiffFirstLoadAndNoChange() {
        let shaA = String(repeating: "a", count: 64)
        let index = ThemeMarketIndex(version: 1, updatedAt: nil, themes: [
            diffEntry(id: "only", version: "1", sha: shaA),
        ])
        // 首次加载无旧索引：不标记
        XCTAssertTrue(ThemeMarketIndexDiff.diff(old: nil, new: index).isEmpty)
        // 无变化：不标记、无提示
        let same = ThemeMarketIndexDiff.diff(old: index, new: index)
        XCTAssertTrue(same.isEmpty)
        XCTAssertNil(ThemeMarketIndexDiff.noticeText(for: same))
    }

    func testOpenAlwaysRefreshes() {
        // 打开自动刷新走 force 路径：缓存再新也刷新
        let now = Date()
        XCTAssertTrue(ThemeMarketCachePolicy.shouldRefresh(fetchedAt: now, now: now, force: true))
        XCTAssertFalse(ThemeMarketCachePolicy.shouldRefresh(fetchedAt: now, now: now, force: false))
    }

}

import XCTest
@testable import MiOSFlasherCore

final class AppUpdateTests: XCTestCase {
    private func suite() -> UserDefaults {
        let name = "AppUpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - Tag parsing

    func testParsesCanonicalTag() {
        let tag = AppUpdateReleaseParser.parseTag("v1.6.2-build31")
        XCTAssertEqual(tag?.versionName, "1.6.2")
        XCTAssertEqual(tag?.build, 31)
        XCTAssertEqual(tag?.canonicalTag, "v1.6.2-build31")
        XCTAssertEqual(tag?.assetName, "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")
        XCTAssertEqual(tag?.downloadURL.absoluteString,
                       "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")
    }

    func testAcceptsTagVariants() {
        XCTAssertEqual(AppUpdateReleaseParser.parseTag("  v1.6.2-build29 \n")?.build, 29)
        // "V" 前缀与无 v 前缀也接受
        XCTAssertEqual(AppUpdateReleaseParser.parseTag("V2.0.0-build1")?.versionName, "2.0.0")
        XCTAssertEqual(AppUpdateReleaseParser.parseTag("2-build7")?.build, 7)
        XCTAssertEqual(AppUpdateReleaseParser.parseTag("v1.6.2.1-build100")?.versionName, "1.6.2.1")
    }

    func testRejectsMalformedTags() {
        let bad = [
            "", "v1.6.2", "1.6.2", "v1.6.2-build", "v1.6.2-build0", "v1.6.2-build-5",
            "v1.6.2-buildabc", "build31", "v-build31", "v1..2-build31", "v1.6.2-build31x",
            "v1.6.2-beta-build31", "v1.6.2-build31-extra", "v1234567.1-build1",
            "v1.6.2.3.4-build1", "v1.6.2-build9999999999", "v.1-build1", "v1.-build1"
        ]
        for raw in bad {
            XCTAssertNil(AppUpdateReleaseParser.parseTag(raw), "应按格式无效拒绝: \(raw)")
        }
    }

    // MARK: - Release JSON

    func testParsesReleaseJSONWithDigestAndAsset() throws {
        let json = """
        {
          "tag_name": "v1.6.2-build31",
          "html_url": "https://github.com/Boos4721/MiOSFlasher/releases/tag/v1.6.2-build31",
          "body": "## MiOSFlasher 1.6.2\\n\\n- 新功能 A\\n- 修复 B\\n",
          "assets": [
            {"name": "MiOSFlasher-1.6.2-build31-unsigned.ipa", "size": 100, "browser_download_url": "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-unsigned.ipa"},
            {"name": "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa", "size": 10942485, "digest": "sha256:\(String(repeating: "a", count: 64))", "browser_download_url": "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa"}
          ]
        }
        """
        let info = try XCTUnwrap(AppUpdateReleaseParser.parseReleaseJSON(Data(json.utf8)))
        XCTAssertEqual(info.versionName, "1.6.2")
        XCTAssertEqual(info.versionCode, 31)
        XCTAssertEqual(info.tag, "v1.6.2-build31")
        XCTAssertEqual(info.assetName, "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")
        XCTAssertEqual(info.assetSize, 10_942_485)
        XCTAssertEqual(info.digest, String(repeating: "a", count: 64))
        XCTAssertTrue(info.downloadURL.absoluteString.hasSuffix("-adhoc-hotspot.ipa"))
        XCTAssertEqual(info.releasePageURL?.absoluteString,
                       "https://github.com/Boos4721/MiOSFlasher/releases/tag/v1.6.2-build31")
        XCTAssertEqual(info.notesSummary, "MiOSFlasher 1.6.2\n- 新功能 A\n- 修复 B")
    }

    func testReleaseJSONRejectsBadPayloads() {
        // 缺 tag / 无效 tag / 无匹配 asset / 非 JSON / 超限
        XCTAssertNil(AppUpdateReleaseParser.parseReleaseJSON(Data("not json".utf8)))
        XCTAssertNil(AppUpdateReleaseParser.parseReleaseJSON(Data("{\"tag_name\":\"v1.6.2\"}".utf8)))
        let noAsset = """
        {"tag_name":"v1.6.2-build31","body":"","assets":[{"name":"other.ipa","browser_download_url":"https://evil.example/other.ipa"}]}
        """
        XCTAssertNil(AppUpdateReleaseParser.parseReleaseJSON(Data(noAsset.utf8)))
        XCTAssertNil(AppUpdateReleaseParser.parseReleaseJSON(Data()))
        let oversized = Data(repeating: 0x20, count: AppUpdateEndpoint.maxJSONBytes + 1)
        XCTAssertNil(AppUpdateReleaseParser.parseReleaseJSON(oversized))
        // 超过 IPA 上限的 size 视为未知而非拒绝
        let bigSize = """
        {"tag_name":"v1.6.2-build31","assets":[{"name":"MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa","size":999999999}]}
        """
        let info = AppUpdateReleaseParser.parseReleaseJSON(Data(bigSize.utf8))
        XCTAssertNotNil(info)
        XCTAssertNil(info?.assetSize)
        // 恶意 browser_download_url 不采纳，回退到按约定构造的 github.com 地址
        let spoof = """
        {"tag_name":"v1.6.2-build31","assets":[{"name":"MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa","browser_download_url":"https://evil.example/x.ipa"}]}
        """
        let safe = AppUpdateReleaseParser.parseReleaseJSON(Data(spoof.utf8))
        XCTAssertEqual(safe?.downloadURL.host, "github.com")
    }

    func testRedirectParsing() {
        let url = URL(string: "https://github.com/Boos4721/MiOSFlasher/releases/tag/v1.6.2-build31")!
        let info = AppUpdateReleaseParser.info(forTagRedirect: url)
        XCTAssertEqual(info?.versionCode, 31)
        XCTAssertEqual(info?.versionName, "1.6.2")
        XCTAssertEqual(info?.assetName, "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")
        XCTAssertNil(info?.digest)
        XCTAssertNil(AppUpdateReleaseParser.parseRedirectURL(URL(string: "https://github.com/Boos4721/MiOSFlasher/releases/latest")!))
        XCTAssertNil(AppUpdateReleaseParser.parseRedirectURL(URL(string: "https://evil.example/Boos4721/MiOSFlasher/releases/tag/v1.6.2-build31")!))
        XCTAssertNil(AppUpdateReleaseParser.parseRedirectURL(URL(string: "https://github.com/Other/MiOSFlasher/releases/tag/v1.6.2-build31")!))
    }

    // MARK: - Build comparison & force marker

    func testBuildComparisonAndForce() {
        let optional = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.2", build: 31))
        XCTAssertTrue(optional.updateAvailable(currentBuild: 30))
        XCTAssertFalse(optional.updateAvailable(currentBuild: 31))
        XCTAssertFalse(optional.updateAvailable(currentBuild: 32))
        XCTAssertFalse(optional.isForceUpdate(currentBuild: 30))
        XCTAssertEqual(optional.minimumBuild, 0)

        let minMarker = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                      releaseNotes: "更新内容\nmin-build: 31", assetName: optional.assetName,
                                      downloadURL: optional.downloadURL)
        XCTAssertTrue(minMarker.isForceUpdate(currentBuild: 30))
        XCTAssertFalse(minMarker.isForceUpdate(currentBuild: 31))

        let force = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                  releaseNotes: "- [force] 必须更新", assetName: optional.assetName,
                                  downloadURL: optional.downloadURL)
        XCTAssertEqual(force.minimumBuild, 31, "[force] 等价于 min-build 等于本版本 build")
        XCTAssertTrue(force.isForceUpdate(currentBuild: 30))
        XCTAssertFalse(force.isForceUpdate(currentBuild: 31))
    }

    func testForceMarkerParsing() {
        XCTAssertEqual(AppReleaseMarkers.parse("**min-build: 31**"), AppReleaseMarkers(minimumBuild: 31, hasForceFlag: false))
        XCTAssertEqual(AppReleaseMarkers.parse("- `min-build: 32`"), AppReleaseMarkers(minimumBuild: 32, hasForceFlag: false))
        XCTAssertEqual(AppReleaseMarkers.parse("> min-build：33"), AppReleaseMarkers(minimumBuild: 33, hasForceFlag: false))
        XCTAssertEqual(AppReleaseMarkers.parse("固定更新\n[force]"), AppReleaseMarkers(minimumBuild: nil, hasForceFlag: true))
        XCTAssertEqual(AppReleaseMarkers.parse("min-build: 31\n[force]").effectiveMinimumBuild(latestBuild: 40), 40)
        XCTAssertEqual(AppReleaseMarkers.parse("min-build: 45\n[force]").effectiveMinimumBuild(latestBuild: 31), 45)
        // 非标记行不误识别
        XCTAssertEqual(AppReleaseMarkers.parse("min-build 是可选标记"), .none)
        XCTAssertEqual(AppReleaseMarkers.parse("min-build: abc"), .none)
        XCTAssertEqual(AppReleaseMarkers.parse("min-build: -1"), .none)
        XCTAssertEqual(AppReleaseMarkers.parse("注：min-build: 31 只在行首有效"), .none)
        XCTAssertEqual(AppReleaseMarkers.parse(""), .none)
    }

    func testMinVersionMarkerParsing() {
        let markers = AppReleaseMarkers.parse("更新内容\nmin-version: 1.6.3-build4")
        XCTAssertEqual(markers.minimumVersionName, "1.6.3")
        XCTAssertEqual(markers.minimumVersionBuild, 4)
        XCTAssertEqual(AppReleaseMarkers.parse("min-version: 1.6.3").minimumVersionBuild, 0)
        XCTAssertEqual(AppReleaseMarkers.parse("min-version: abc"), .none)
        XCTAssertEqual(AppReleaseMarkers.parse("注：min-version: 1.6.3-build4 只在行首有效"), .none)
        // 摘要跳过 min-version 标记行
        XCTAssertEqual(AppUpdateNotes.summary("闲鱼倒卖狗死全家\nmin-version: 1.6.3-build4\n[force]"),
                       "闲鱼倒卖狗死全家")
    }

    func testForceUpdateIsVersionAwareAcrossBuildReset() {
        // 最低 1.6.3 build4：1.6.2 build48 的 build 号更大也必须强制（只比 build 会漏判）
        let info = AppUpdateInfo(versionName: "1.6.3", versionCode: 4, tag: "v1.6.3-build4",
                                 releaseNotes: "闲鱼倒卖狗死全家\n[force]\nmin-version: 1.6.3-build4",
                                 assetName: "MiOSFlasher-1.6.3-build4-adhoc-hotspot.ipa",
                                 downloadURL: AppUpdateEndpoint.assetURL(tag: "v1.6.3-build4",
                                                                        assetName: "MiOSFlasher-1.6.3-build4-adhoc-hotspot.ipa"))
        XCTAssertEqual(info.minimumVersionName, "1.6.3")
        XCTAssertEqual(info.minimumVersionBuild, 4)
        XCTAssertEqual(info.minimumVersionDisplay, "1.6.3 build 4")
        XCTAssertTrue(info.isForceUpdate(currentBuild: 48, currentVersion: "1.6.2"))
        XCTAssertTrue(info.isForceUpdate(currentBuild: 3, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 4, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 5, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 1, currentVersion: "1.6.4"))
        let store = AppUpdateStore(defaults: UserDefaults(suiteName: "force-version-test")!)
        XCTAssertEqual(store.promptPolicy(for: info, currentBuild: 48, currentVersion: "1.6.2"), .forced)
        XCTAssertEqual(store.promptPolicy(for: info, currentBuild: 3, currentVersion: "1.6.3"), .forced)
        XCTAssertEqual(store.promptPolicy(for: info, currentBuild: 4, currentVersion: "1.6.3"), .none)
    }

    func testBuild50TransitionReachesLegacyBuildOnlyChecker() {
        // 1.6.2 build49 及更早只比 build 号（updateAvailable/isForceUpdate 无版本号）：
        // build50 > 49 才能被旧版发现；min-build: 50 让旧版走强制更新。
        let info = AppUpdateInfo(versionName: "1.6.3", versionCode: 50, tag: "v1.6.3-build50",
                                 releaseNotes: "闲鱼倒卖狗死全家\n[force]\nmin-build: 50\nmin-version: 1.6.3-build50",
                                 assetName: "MiOSFlasher-1.6.3-build50-adhoc-hotspot.ipa",
                                 downloadURL: AppUpdateEndpoint.assetURL(tag: "v1.6.3-build50",
                                                                        assetName: "MiOSFlasher-1.6.3-build50-adhoc-hotspot.ipa"))
        XCTAssertTrue(info.updateAvailable(currentBuild: 49))
        XCTAssertTrue(info.updateAvailable(currentBuild: 48))
        XCTAssertTrue(info.isForceUpdate(currentBuild: 49))
        XCTAssertFalse(info.updateAvailable(currentBuild: 50))
        // 新版（版本感知）：1.6.3 build5 也被强制统一到 build50 编号
        XCTAssertTrue(info.isForceUpdate(currentBuild: 5, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 50, currentVersion: "1.6.3"))
    }


    func testBuild56ForceThresholdIsAnnouncementBuild() {
        // 防倒卖公告 1.6.3 build3 引入：低于它强制，新的不强制。
        // min-version 给版本感知客户端（build4+）；min-build: 50 给只比 build 的
        // 旧客户端（1.6.2 build49 及更早、1.6.3 build1-3），50 是过渡编号门槛。
        let notes = "闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。\nmin-build: 50\nmin-version: 1.6.3-build3"
        let info = AppUpdateInfo(versionName: "1.6.4", versionCode: 56, tag: "v1.6.4-build56",
                                 releaseNotes: notes,
                                 assetName: "MiOSFlasher-1.6.4-build56-adhoc-hotspot.ipa",
                                 downloadURL: AppUpdateEndpoint.assetURL(tag: "v1.6.4-build56",
                                                                        assetName: "MiOSFlasher-1.6.4-build56-adhoc-hotspot.ipa"),
                                 manifestMinBuild: 50, manifestForceUpdate: false,
                                 manifestMinVersionName: "1.6.3", manifestMinVersionBuild: 3)
        XCTAssertFalse(info.forceUpdateFlag)
        XCTAssertEqual(info.minimumVersionName, "1.6.3")
        XCTAssertEqual(info.minimumVersionBuild, 3)
        XCTAssertEqual(info.minimumBuild, 50)
        // 版本感知客户端：公告版之前强制，公告版及之后不强制
        XCTAssertTrue(info.isForceUpdate(currentBuild: 49, currentVersion: "1.6.2"))
        XCTAssertTrue(info.isForceUpdate(currentBuild: 2, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 3, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 4, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 50, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 55, currentVersion: "1.6.4"))
        // 只比 build 的旧客户端：build<50 强制（含 1.6.2 build48/49 与 1.6.3 build1-3；
        // build3 旧解析器无法与 build1/2 区分，其强制弹窗可稍后）
        XCTAssertTrue(info.isForceUpdate(currentBuild: 49))
        XCTAssertTrue(info.isForceUpdate(currentBuild: 48))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 50))
        XCTAssertTrue(info.updateAvailable(currentBuild: 49))
    }

    func testManifestMinVersionRemoteConfig() throws {
        let manifest = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(version: "1.6.3", build: 4, notes: "闲鱼倒卖狗死全家",
                         minBuild: 4, forceUpdate: true,
                         announcement: "本软件免费开源，禁止倒卖。闲鱼倒卖狗死全家。",
                         minVersionName: "1.6.3", minVersionBuild: 4)))
        XCTAssertEqual(manifest.minVersionName, "1.6.3")
        XCTAssertEqual(manifest.minVersionBuild, 4)
        let tag = try XCTUnwrap(AppUpdateReleaseParser.parseTag("v1.6.3-build4"))
        let info = try XCTUnwrap(manifest.updateInfo(for: tag))
        XCTAssertTrue(info.isForceUpdate(currentBuild: 48, currentVersion: "1.6.2"))
        XCTAssertTrue(info.isForceUpdate(currentBuild: 3, currentVersion: "1.6.3"))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 4, currentVersion: "1.6.3"))
        // minVersionName 为 null 的清单（无最低版本）照常解析
        let nullJSON = String(decoding: manifestJSON(), as: UTF8.self)
            .replacingOccurrences(of: "\"assets\"", with: "\"minVersionName\": null, \"minVersionBuild\": 0, \"assets\"")
        XCTAssertNotNil(AppUpdateReleaseParser.parseManifestJSON(Data(nullJSON.utf8)))
        // 非法最低版本号整体拒绝
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(minVersionName: "1.6.x", minVersionBuild: 4)))
    }

    func testNotesSummarySkipsMarkersTablesAndRules() {
        let notes = """
        ## MiOSFlasher 1.6.2

        | Asset | SHA |
        | --- | --- |
        | a.bin | abc |

        - 修复 A
        - 修复 B
        min-build: 31
        [force]

        ---
        - 修复 C
        - 修复 D
        - 修复 E
        - 修复 F
        - 修复 G
        """
        let summary = AppUpdateNotes.summary(notes)
        XCTAssertEqual(summary, "MiOSFlasher 1.6.2\n- 修复 A\n- 修复 B\n- 修复 C\n- 修复 D\n- 修复 E")
        XCTAssertEqual(summary.components(separatedBy: "\n").count, 6)
    }

    // MARK: - Routes

    func testRouteURLConstruction() {
        let original = URL(string: "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")!
        XCTAssertEqual(AppDownloadRoute.github.url(for: original), original)
        for route in [AppDownloadRoute.ghProxyCom, .githubTbap, .ghm, .ghProxyCDN] {
            let url = route.url(for: original)
            XCTAssertEqual(url.absoluteString, "https://\(route.rawValue)/\(original.absoluteString)")
        }
        // 非 GitHub host 不改写
        let other = URL(string: "https://example.com/a.ipa")!
        XCTAssertEqual(AppDownloadRoute.ghProxyCom.url(for: other), other)
        let raw = URL(string: "https://raw.githubusercontent.com/a/b/c")!
        XCTAssertEqual(AppDownloadRoute.ghProxyCom.url(for: raw).absoluteString,
                       "https://gh-proxy.com/https://raw.githubusercontent.com/a/b/c")
    }

    func testAPIProxyURL() {
        let api = AppUpdateEndpoint.apiURL
        XCTAssertEqual(AppDownloadRoute.ghProxyCom.apiURL(for: api)?.absoluteString,
                       "https://gh-proxy.com/https://api.github.com/repos/Boos4721/MiOSFlasher/releases/latest")
        XCTAssertEqual(AppDownloadRoute.ghProxyCDN.apiURL(for: api)?.absoluteString,
                       "https://cdn.gh-proxy.org/https://api.github.com/repos/Boos4721/MiOSFlasher/releases/latest")
        XCTAssertNil(AppDownloadRoute.github.apiURL(for: api))
        XCTAssertNil(AppDownloadRoute.githubTbap.apiURL(for: api))
        XCTAssertNil(AppDownloadRoute.ghm.apiURL(for: api))
    }

    func testFallbackOrder() {
        XCTAssertEqual(AppDownloadRoute.allCases.count, 5)
        XCTAssertEqual(AppDownloadRoute.default, .ghProxyCom)
        XCTAssertEqual(AppDownloadRoute.fallbackOrder(preferred: .github),
                       [.github, .ghProxyCom, .githubTbap, .ghm, .ghProxyCDN])
        XCTAssertEqual(AppDownloadRoute.fallbackOrder(preferred: .ghm),
                       [.ghm, .github, .ghProxyCom, .githubTbap, .ghProxyCDN])
        XCTAssertEqual(AppDownloadRoute.fallbackOrder(preferred: .ghProxyCom),
                       [.ghProxyCom, .github, .githubTbap, .ghm, .ghProxyCDN])
        XCTAssertEqual(Set(AppDownloadRoute.fallbackOrder(preferred: .ghm)), Set(AppDownloadRoute.allCases))
    }

    // MARK: - Digest

    func testDigestVerification() {
        let payload = Data("hello ipa".utf8)
        // SHA-256("hello ipa")
        let actual = AppUpdateDigest.sha256Hex(of: payload)
        XCTAssertEqual(actual.count, 64)
        // 自带实现的 SHA-256 与已知向量一致
        XCTAssertEqual(AppUpdateDigest.sha256Hex(of: Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(AppUpdateDigest.normalize("SHA256:" + actual.uppercased()), actual)
        XCTAssertEqual(AppUpdateDigest.normalize(actual), actual)
        XCTAssertNil(AppUpdateDigest.normalize("sha256:xyz"))
        XCTAssertNil(AppUpdateDigest.normalize(nil))
        XCTAssertNil(AppUpdateDigest.normalize(String(repeating: "g", count: 64)))
        XCTAssertNil(AppUpdateDigest.normalize(String(repeating: "z", count: 64))) // 含非 hex 字符
        XCTAssertNil(AppUpdateDigest.normalize(actual + "0"), "长度必须为 64")

        XCTAssertEqual(AppUpdateDigest.verify(payload, expected: "sha256:" + actual), .matched(sha256: actual))
        XCTAssertEqual(AppUpdateDigest.verify(payload, expected: String(repeating: "0", count: 64)),
                       .mismatched(expected: String(repeating: "0", count: 64), actual: actual))
        XCTAssertEqual(AppUpdateDigest.verify(payload, expected: nil), .unverified(sha256: actual))
        XCTAssertEqual(AppUpdateDigest.verify(payload, expected: "bogus"), .unverified(sha256: actual))
        // 一位不同也拒绝
        let tweaked = actual.dropLast() + (actual.last == "0" ? "1" : "0")
        if case .mismatched = AppUpdateDigest.verify(payload, expected: String(tweaked)) {} else {
            XCTFail("tweaked digest must mismatch")
        }
    }

    // MARK: - Persistence, throttle, ignore

    func testAutoCheckEveryLaunchWithoutThrottle() {
        let defaults = suite()
        let store = AppUpdateStore(defaults: defaults)
        XCTAssertTrue(store.autoCheckEnabled, "默认开启自动检查")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(store.shouldAutoCheck(now: t0), "首次无记录应检查")

        store.markChecked(at: t0)
        XCTAssertTrue(store.shouldAutoCheck(now: t0), "每次启动都检查：同一时刻也不节流")
        XCTAssertTrue(store.shouldAutoCheck(now: t0.addingTimeInterval(1)), "节流已移除")
        XCTAssertTrue(store.shouldAutoCheck(now: t0.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(store.shouldAutoCheck(now: t0.addingTimeInterval(24 * 3600 + 5)))

        store.autoCheckEnabled = false
        XCTAssertFalse(store.shouldAutoCheck(now: t0.addingTimeInterval(100 * 3600)), "关闭开关后不检查")
        store.autoCheckEnabled = true
        XCTAssertTrue(store.shouldAutoCheck(now: t0.addingTimeInterval(100 * 3600)))

        // 持久化：新 store 实例读取同样的值
        let reopened = AppUpdateStore(defaults: defaults)
        XCTAssertEqual(reopened.lastCheckAt, t0)
        XCTAssertTrue(reopened.autoCheckEnabled)
    }

    func testLaunchUpdatePolicyDirect() {
        XCTAssertTrue(LaunchUpdatePolicy.shouldAutoCheck(autoCheckEnabled: true))
        XCTAssertFalse(LaunchUpdatePolicy.shouldAutoCheck(autoCheckEnabled: false))
        XCTAssertFalse(LaunchUpdatePolicy.shouldSurfaceFailure(manual: false), "自动检查失败必须静默")
        XCTAssertTrue(LaunchUpdatePolicy.shouldSurfaceFailure(manual: true), "手动检查可展示失败")
    }

    func testIgnoredVersionPersistence() {
        let defaults = suite()
        let store = AppUpdateStore(defaults: defaults)
        let info31 = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.2", build: 31))
        let info32 = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.2", build: 32))

        XCTAssertEqual(store.promptPolicy(for: info31, currentBuild: 30), .optional)
        XCTAssertEqual(store.promptPolicy(for: info31, currentBuild: 31), .none, "已是最新不提示")

        store.ignore(build: 31)
        XCTAssertEqual(store.ignoredBuild, 31)
        XCTAssertEqual(store.promptPolicy(for: info31, currentBuild: 30), .none, "忽略后同版本不再提示")
        XCTAssertEqual(AppUpdateStore(defaults: defaults).ignoredBuild, 31, "忽略版本需持久化")
        XCTAssertEqual(store.promptPolicy(for: info32, currentBuild: 30), .optional, "更新的 build 仍会提示")

        // 强制更新无视忽略版本
        let forced = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                   releaseNotes: "[force]", assetName: info31.assetName,
                                   downloadURL: info31.downloadURL)
        XCTAssertEqual(store.promptPolicy(for: forced, currentBuild: 30), .forced)
        store.clearIgnored()
        XCTAssertNil(store.ignoredBuild)
        XCTAssertEqual(store.promptPolicy(for: info31, currentBuild: 30), .optional)
    }

    func testRoutePreferencePersists() {
        let defaults = suite()
        let store = AppUpdateStore(defaults: defaults)
        XCTAssertEqual(store.preferredRoute, .ghProxyCom, "默认线路 gh-proxy.com")
        store.preferredRoute = .githubTbap
        XCTAssertEqual(AppUpdateStore(defaults: defaults).preferredRoute, .githubTbap)
        defaults.set("bogus", forKey: AppUpdateStore.routeKey)
        XCTAssertEqual(store.preferredRoute, .ghProxyCom, "未知值回退默认")
    }

    func testCacheRoundTripAndExpiry() {
        let defaults = suite()
        let store = AppUpdateStore(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let info = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                 releaseNotes: "min-build: 31\n- 修复", assetName: "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa",
                                 downloadURL: URL(string: "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")!,
                                 assetSize: 1234, digest: "sha256:" + String(repeating: "b", count: 64),
                                 releasePageURL: AppUpdateEndpoint.releasePageURL(tag: "v1.6.2-build31"))
        store.saveCache(info, at: t0)
        let cached = store.cachedInfo(now: t0.addingTimeInterval(6 * 24 * 3600))
        XCTAssertEqual(cached, info, "缓存应完整还原并保留 min-build 语义")
        XCTAssertEqual(cached?.minimumBuild, 31)
        XCTAssertEqual(cached?.digest, String(repeating: "b", count: 64))
        XCTAssertNil(store.cachedInfo(now: t0.addingTimeInterval(8 * 24 * 3600)), "7 天后过期")
        XCTAssertNil(AppUpdateStore(defaults: suite()).cachedInfo(now: t0))
    }

    func testDownloadDestinationValidationAndPrune() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AppUpdateFiles-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let dir = AppUpdateFiles.directory(documents: root)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        XCTAssertNotNil(AppUpdateFiles.destination(for: "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa", documents: root))
        XCTAssertNil(AppUpdateFiles.destination(for: "../evil.ipa", documents: root))
        XCTAssertNil(AppUpdateFiles.destination(for: "a/b.ipa", documents: root))
        XCTAssertNil(AppUpdateFiles.destination(for: "notes.txt", documents: root))
        XCTAssertNil(AppUpdateFiles.destination(for: "", documents: root))

        let names = ["a.ipa", "b.ipa", "c.ipa", "d.ipa"]
        for (i, name) in names.enumerated() {
            let url = dir.appendingPathComponent(name)
            try Data([UInt8(i)]).write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 60)],
                                 ofItemAtPath: url.path)
        }
        try Data([1]).write(to: dir.appendingPathComponent("keep.txt"))
        AppUpdateFiles.prune(directory: dir, keeping: 3)
        let remaining = try fm.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(remaining, ["b.ipa", "c.ipa", "d.ipa", "keep.txt"])
    }

    // MARK: - update.json manifest

    private func manifestJSON(version: String = "1.6.2",
                              build: Int = 31,
                              tag: String? = nil,
                              notes: String = "更新内容\n- 修复 A\nmin-build: 30",
                              minBuild: Int = 30,
                              forceUpdate: Bool = false,
                              digestA: String = String(repeating: "a", count: 64),
                              digestB: String = String(repeating: "b", count: 64),
                              badURL: String? = nil,
                              announcement: String? = nil,
                              minVersionName: String? = nil,
                              minVersionBuild: Int? = nil) -> Data {
        let tagValue = tag ?? "v\(version)-build\(build)"
        let unsigned = "MiOSFlasher-\(version)-build\(build)-unsigned.ipa"
        let hotspot = "MiOSFlasher-\(version)-build\(build)-adhoc-hotspot.ipa"
        let urlB = badURL ?? "https://github.com/Boos4721/MiOSFlasher/releases/download/\(tagValue)/\(hotspot)"
        let json = """
        {
          "versionName": "\(version)",
          "versionCode": \(build),
          "tag": "\(tagValue)",
          "releaseNotes": "\(notes.replacingOccurrences(of: "\n", with: "\\n"))",
          "minBuild": \(minBuild),
          "forceUpdate": \(forceUpdate),
          \(announcement.map { "\"announcement\": \"\($0)\"," } ?? "")
          \(minVersionName.map { "\"minVersionName\": \"\($0)\", \"minVersionBuild\": \(minVersionBuild ?? 0)," } ?? "")
          "assets": [
            {"name": "\(unsigned)", "size": 1000, "sha256": "\(digestA)", "downloadURL": "https://github.com/Boos4721/MiOSFlasher/releases/download/\(tagValue)/\(unsigned)"},
            {"name": "\(hotspot)", "size": 2000, "sha256": "\(digestB)", "downloadURL": "\(urlB)"}
          ]
        }
        """
        return Data(json.utf8)
    }

    func testManifestParsesValidUpdateJSONWithBothAssetsAndMinBuildFields() throws {
        let manifest = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(manifestJSON()))
        XCTAssertEqual(manifest.versionName, "1.6.2")
        XCTAssertEqual(manifest.versionCode, 31)
        XCTAssertEqual(manifest.tag, "v1.6.2-build31")
        XCTAssertEqual(manifest.minBuild, 30)
        XCTAssertFalse(manifest.forceUpdate)
        XCTAssertEqual(manifest.assets.count, 2)
        XCTAssertEqual(manifest.assets.map(\.name), [
            "MiOSFlasher-1.6.2-build31-unsigned.ipa",
            "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa"
        ])
        XCTAssertEqual(manifest.assets[1].size, 2000)
        XCTAssertEqual(manifest.assets[1].sha256, String(repeating: "b", count: 64))

        let tag = try XCTUnwrap(AppUpdateReleaseParser.parseTag("v1.6.2-build31"))
        let info = try XCTUnwrap(manifest.updateInfo(for: tag))
        XCTAssertEqual(info.assetName, "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")
        XCTAssertEqual(info.digest, String(repeating: "b", count: 64))
        XCTAssertEqual(info.digestSource, .manifest)
        XCTAssertEqual(info.assetSize, 2000)
        XCTAssertEqual(info.minimumBuild, 30)
        XCTAssertTrue(info.isForceUpdate(currentBuild: 29))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 30))
        XCTAssertEqual(info.notesSummary, "更新内容\n- 修复 A")
        XCTAssertEqual(AppUpdateEndpoint.manifestURL(tag: "v1.6.2-build31").absoluteString,
                       "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/update.json")
    }

    func testManifestAnnouncementHotUpdateAndFallback() throws {
        let manifest = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(announcement: "闲鱼倒卖狗死全家")))
        XCTAssertEqual(manifest.announcement, "闲鱼倒卖狗死全家")
        let tag = try XCTUnwrap(AppUpdateReleaseParser.parseTag("v1.6.2-build31"))
        XCTAssertEqual(manifest.updateInfo(for: tag)?.announcement, "闲鱼倒卖狗死全家")
        // 无 announcement 的旧清单：nil，弹窗回退内置文案
        let legacy = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(manifestJSON()))
        XCTAssertNil(legacy.announcement)
        XCTAssertEqual(AntiResaleNotice.resolved(remote: nil), AntiResaleNotice.body)
        XCTAssertEqual(AntiResaleNotice.resolved(remote: "  "), AntiResaleNotice.body)
        XCTAssertEqual(AntiResaleNotice.resolved(remote: " 远程文案 "), "远程文案")
        XCTAssertEqual(AntiResaleNotice.title, "闲鱼倒卖狗死全家")
    }

    func testManifestForceUpdateFlagPromotesMinimumBuildToVersionCode() throws {
        let manifest = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(minBuild: 0, forceUpdate: true)))
        let tag = try XCTUnwrap(AppUpdateReleaseParser.parseTag("v1.6.2-build31"))
        let info = try XCTUnwrap(manifest.updateInfo(for: tag))
        XCTAssertTrue(info.forceUpdateFlag)
        XCTAssertEqual(info.minimumBuild, 31, "forceUpdate=true forces builds below versionCode")
        XCTAssertTrue(info.isForceUpdate(currentBuild: 30))
        XCTAssertFalse(info.isForceUpdate(currentBuild: 31))

        let manifestMin = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(minBuild: 34, forceUpdate: false)))
        let infoMin = try XCTUnwrap(manifestMin.updateInfo(for: tag))
        XCTAssertEqual(infoMin.minimumBuild, 34, "explicit minBuild can exceed versionCode")
        XCTAssertTrue(infoMin.isForceUpdate(currentBuild: 33))
    }

    func testManifestRejectsMalformedOrTamperedPayloads() {
        // Missing fields / non-JSON / empty / oversized
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(Data()))
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(Data("not json".utf8)))
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(Data("{\"versionName\":\"1.6.2\"}".utf8)))
        let oversized = Data(repeating: 0x20, count: AppUpdateEndpoint.maxJSONBytes + 1)
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(oversized))
        // Tag/version mismatch
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(manifestJSON(tag: "v1.6.2-build30")))
        // Invalid SHA-256 (not 64 hex)
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(digestB: "sha256:xyz")))
        // Tampered downloadURL host/path
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(badURL: "https://evil.example/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")))
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(
            manifestJSON(badURL: "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/other.ipa")))
        // Missing digest entirely
        let missingDigest = """
        {"versionName":"1.6.2","versionCode":31,"tag":"v1.6.2-build31","releaseNotes":"",
         "minBuild":0,"forceUpdate":false,
         "assets":[{"name":"MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa","size":10,
                    "downloadURL":"https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa"}]}
        """
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(Data(missingDigest.utf8)))
        // Oversized asset
        let bigSize = String(decoding: manifestJSON(), as: UTF8.self)
            .replacingOccurrences(of: "\"size\": 2000", with: "\"size\": 999999999")
        XCTAssertNil(AppUpdateReleaseParser.parseManifestJSON(Data(bigSize.utf8)))
    }

    func testManifestIsPreferredOverAPIInfo() throws {
        let tag = try XCTUnwrap(AppUpdateReleaseParser.parseTag("v1.6.2-build31"))
        let apiInfo = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: tag.canonicalTag,
                                    releaseNotes: "API notes",
                                    assetName: tag.assetName,
                                    downloadURL: tag.downloadURL,
                                    assetSize: 2000,
                                    digest: "sha256:" + String(repeating: "a", count: 64))
        XCTAssertEqual(apiInfo.digestSource, .api)

        let manifest = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(manifestJSON(
            minBuild: 31, forceUpdate: false, digestB: String(repeating: "c", count: 64))))
        let resolved = AppUpdateReleaseParser.resolveUpdateInfo(tag: tag, manifest: manifest, apiInfo: apiInfo)
        XCTAssertEqual(resolved.digestSource, .manifest)
        XCTAssertEqual(resolved.digest, String(repeating: "c", count: 64))
        XCTAssertEqual(resolved.assetSize, 2000)
        XCTAssertEqual(resolved.minimumBuild, 31)
        XCTAssertEqual(resolved.notesSummary, "更新内容\n- 修复 A")

        // Manifest missing/invalid → falls back to API digest path.
        XCTAssertEqual(AppUpdateReleaseParser.resolveUpdateInfo(tag: tag, manifest: nil, apiInfo: apiInfo), apiInfo)
        let mismatchedTag = try XCTUnwrap(AppUpdateReleaseParser.parseTag("v1.6.2-build30"))
        let wrongManifest = try XCTUnwrap(AppUpdateReleaseParser.parseManifestJSON(manifestJSON()))
        let fallback = AppUpdateReleaseParser.resolveUpdateInfo(tag: mismatchedTag, manifest: wrongManifest, apiInfo: apiInfo)
        XCTAssertEqual(fallback.digestSource, .api, "manifest for another tag must not be used")

        // Neither manifest nor API → tag-only info without digest (requires confirmation downstream).
        let bare = AppUpdateReleaseParser.resolveUpdateInfo(tag: tag, manifest: nil, apiInfo: nil)
        XCTAssertNil(bare.digest)
        XCTAssertEqual(bare.digestSource, .none)
        XCTAssertTrue(bare.requiresIntegrityConfirmation)
    }

    func testIntegrityCheckMandatoryRejectsMismatchAndFlagsUnverified() {
        let payload = Data("ipa bytes".utf8)
        let actual = AppUpdateDigest.sha256Hex(of: payload)

        let manifestInfo = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                         releaseNotes: "", assetName: "a.ipa",
                                         downloadURL: URL(string: "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/a.ipa")!,
                                         assetSize: payload.count,
                                         digest: String(repeating: "0", count: 64),
                                         digestSource: .manifest)
        if case .mismatch(let expected, let got) = AppUpdateDigest.check(payload, info: manifestInfo) {
            XCTAssertEqual(expected, String(repeating: "0", count: 64))
            XCTAssertEqual(got, actual)
        } else {
            XCTFail("manifest digest mismatch must hard-reject")
        }
        let matchedInfo = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                        releaseNotes: "", assetName: "a.ipa",
                                        downloadURL: manifestInfo.downloadURL,
                                        assetSize: payload.count, digest: actual,
                                        digestSource: .manifest)
        XCTAssertEqual(AppUpdateDigest.check(payload, info: matchedInfo), .matched(sha256: actual))

        // API digest mismatch also rejects.
        let apiMismatch = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                        releaseNotes: "", assetName: "a.ipa",
                                        downloadURL: manifestInfo.downloadURL,
                                        assetSize: payload.count,
                                        digest: String(repeating: "1", count: 64))
        if case .mismatch = AppUpdateDigest.check(payload, info: apiMismatch) {} else {
            XCTFail("API digest mismatch must reject")
        }

        // Neither manifest nor API digest → explicit unverified requiring confirmation.
        let noDigest = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                     releaseNotes: "", assetName: "a.ipa",
                                     downloadURL: manifestInfo.downloadURL)
        XCTAssertEqual(AppUpdateDigest.check(payload, info: noDigest),
                       .unverified(sha256: actual, requiresConfirmation: true))
        XCTAssertTrue(noDigest.requiresIntegrityConfirmation)

        // Defensive: manifest source without digest is never silently accepted.
        let brokenManifest = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                           releaseNotes: "", assetName: "a.ipa",
                                           downloadURL: manifestInfo.downloadURL,
                                           digestSource: .manifest)
        XCTAssertEqual(AppUpdateDigest.check(payload, info: brokenManifest),
                       .manifestDigestMissing(actual: actual))
    }

    func testCacheRoundTripPreservesManifestDigestSourceAndForceFields() {
        let defaults = suite()
        let store = AppUpdateStore(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let info = AppUpdateInfo(versionName: "1.6.2", versionCode: 31, tag: "v1.6.2-build31",
                                 releaseNotes: "",
                                 assetName: "MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa",
                                 downloadURL: URL(string: "https://github.com/Boos4721/MiOSFlasher/releases/download/v1.6.2-build31/MiOSFlasher-1.6.2-build31-adhoc-hotspot.ipa")!,
                                 assetSize: 100, digest: String(repeating: "d", count: 64),
                                 digestSource: .manifest, manifestMinBuild: 30, manifestForceUpdate: true)
        store.saveCache(info, at: t0)
        let cached = store.cachedInfo(now: t0.addingTimeInterval(60))
        XCTAssertEqual(cached?.digestSource, .manifest)
        XCTAssertEqual(cached?.minimumBuild, 31)
        XCTAssertEqual(cached?.forceUpdateFlag, true)
        XCTAssertEqual(cached, info)
    }
}

extension AppUpdateTests {
    /// 1.6.3 build1 起 build 号重新计数：跨版本更新先比 versionName。
    func testUpdateAvailableAcrossVersionReset() {
        let v163b1 = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.3", build: 1))
        XCTAssertTrue(v163b1.updateAvailable(currentBuild: 49, currentVersion: "1.6.2"),
                      "1.6.3 build1 对 1.6.2 build49 是更新")
        XCTAssertFalse(v163b1.updateAvailable(currentBuild: 1, currentVersion: "1.6.3"))
        let v163b2 = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.3", build: 2))
        XCTAssertTrue(v163b2.updateAvailable(currentBuild: 1, currentVersion: "1.6.3"))
        // Pure 实测回归：1.6.2 build48 检查不到 1.6.3 新版（旧版仅比 build 号）。
        XCTAssertTrue(v163b2.updateAvailable(currentBuild: 48, currentVersion: "1.6.2"),
                      "1.6.3 build2 对 1.6.2 build48 是更新")
        let v162b50 = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.2", build: 50))
        XCTAssertFalse(v162b50.updateAvailable(currentBuild: 1, currentVersion: "1.6.3"),
                       "旧版本线不算更新")
        XCTAssertEqual(AppUpdateInfo.compareVersionNames("1.6.3", "1.6.2"), 1)
        XCTAssertEqual(AppUpdateInfo.compareVersionNames("1.6.3", "1.6.3"), 0)
        XCTAssertEqual(AppUpdateInfo.compareVersionNames("1.6.2", "1.6.10"), -1)
    }
}

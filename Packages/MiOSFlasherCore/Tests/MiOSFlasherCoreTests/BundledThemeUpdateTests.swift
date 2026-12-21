import XCTest
@testable import MiOSFlasherCore

final class BundledThemeUpdateTests: XCTestCase {
    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MiOSFlasherCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MiOSFlasherCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
    }

    private func repoManifest() throws -> BundledThemeManifest {
        let url = repoRoot().appendingPathComponent("builtin-themes/pure_minimal.json")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(BundledThemeManifestParser.parse(data, expectedName: "pure_minimal"))
    }

    private func repoThemeData() throws -> Data {
        try Data(contentsOf: repoRoot().appendingPathComponent("builtin-themes/pure_minimal.ntm"))
    }

    private func userDefaultsSuite() -> UserDefaults {
        let name = "BundledThemeUpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func manifestJSON(name: String = "pure_minimal",
                              title: String = "简约 · pure_minimal",
                              version: String = "20261221-756288",
                              size: Int = 756288,
                              sha256: String = "e3584d9465195d953f3f208e16d60f8c9a9a91a6e6a565d076c211fe1926d99e",
                              crc32: String = "0x802a159d",
                              url: String = "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.ntm") -> Data {
        let json = """
        {
          "name": "\(name)",
          "title": "\(title)",
          "version": "\(version)",
          "size": \(size),
          "sha256": "\(sha256)",
          "crc32": "\(crc32)",
          "url": "\(url)"
        }
        """
        return Data(json.utf8)
    }

    // MARK: - Manifest parse / compare

    func testManifestParsesAndComparesEffectiveHash() throws {
        let manifest = try repoManifest()
        XCTAssertEqual(manifest.name, "pure_minimal")
        XCTAssertEqual(manifest.title, "简约 · pure_minimal")
        XCTAssertEqual(manifest.version, "20261221-756288")
        XCTAssertEqual(manifest.size, 756288)
        XCTAssertEqual(manifest.sha256, "e3584d9465195d953f3f208e16d60f8c9a9a91a6e6a565d076c211fe1926d99e")
        XCTAssertEqual(manifest.crc32, "0x802a159d")
        XCTAssertEqual(manifest.crc32Value, 0x802A_159D)
        XCTAssertEqual(manifest.url.absoluteString,
                       "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.ntm")

        XCTAssertFalse(manifest.updateAvailable(effectiveSHA256: manifest.sha256), "相同 SHA-256 无更新")
        XCTAssertFalse(manifest.updateAvailable(effectiveSHA256: manifest.sha256.uppercased()),
                       "大写 SHA-256 归一化后仍视为相同")
        XCTAssertTrue(manifest.updateAvailable(effectiveSHA256: String(repeating: "1", count: 64)),
                      "不同 SHA-256 视为有更新")

        // 大小写/前缀宽容：sha256 字段可带 sha256: 前缀或大写，crc32 可大写。
        let variant = manifestJSON(sha256: "SHA256:" + String(repeating: "A", count: 64),
                                   crc32: "0XEE4E4F7D")
        let parsed = try XCTUnwrap(BundledThemeManifestParser.parse(variant, expectedName: "pure_minimal"))
        XCTAssertEqual(parsed.sha256, String(repeating: "a", count: 64))
        XCTAssertEqual(parsed.crc32, "0xee4e4f7d")
    }

    func testManifestRejectsMalformedOrTamperedPayloads() {
        XCTAssertNil(BundledThemeManifestParser.parse(Data()))
        XCTAssertNil(BundledThemeManifestParser.parse(Data("not json".utf8)))
        XCTAssertNil(BundledThemeManifestParser.parse(Data("{}".utf8)))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(), expectedName: "pure_island"),
                     "清单 name 与期望主题不一致时拒绝")

        // 非法 name（路径穿越/大写）
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(name: "../pure_minimal")))
        // 非法标题 / 版本
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(title: "   ")))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(version: "2026/12/21")))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(version: "")))
        // 非法大小
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(size: 0)))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(size: NtmPackage.maxBytes + 1)))
        // 非法 sha256 / crc32
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(sha256: "sha256:xyz")))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(sha256: String(repeating: "g", count: 64))))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(crc32: "0x1234")))
        XCTAssertNil(BundledThemeManifestParser.parse(manifestJSON(crc32: "nothex")))
        // 被篡改的 url（其他 host / 其他主题 / 其他路径）
        XCTAssertNil(BundledThemeManifestParser.parse(
            manifestJSON(url: "https://evil.example/builtin-themes/pure_minimal.ntm")))
        XCTAssertNil(BundledThemeManifestParser.parse(
            manifestJSON(url: "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_island.ntm")))
        XCTAssertNil(BundledThemeManifestParser.parse(
            manifestJSON(url: "https://raw.githubusercontent.com/Other/MiOSFlasher/main/builtin-themes/pure_minimal.ntm")))
        // 超大 JSON / 缺少字段
        let oversized = Data(repeating: 0x20, count: BundledThemeUpdateEndpoint.maxManifestBytes + 1)
        XCTAssertNil(BundledThemeManifestParser.parse(oversized))
        let missing = Data("{\"name\":\"pure_minimal\"}".utf8)
        XCTAssertNil(BundledThemeManifestParser.parse(missing))
    }

    // MARK: - Route fallback URLs

    func testRouteFallbackURLsForManifestAndAsset() throws {
        let manifestURL = BundledThemeUpdateEndpoint.manifestURL(name: "pure_minimal")
        XCTAssertEqual(manifestURL.absoluteString,
                       "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.json")
        let assetURL = BundledThemeUpdateEndpoint.assetURL(name: "pure_minimal")
        XCTAssertEqual(assetURL.absoluteString,
                       "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.ntm")

        let manifestCandidates = BundledThemeUpdateRoutes.manifestCandidates(name: "pure_minimal",
                                                                             preferred: .ghProxyCom)
        XCTAssertEqual(manifestCandidates.map(\.route),
                       [.ghProxyCom, .github, .githubTbap, .ghm, .ghProxyCDN])
        XCTAssertEqual(manifestCandidates[0].url.absoluteString,
                       "https://gh-proxy.com/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.json")
        XCTAssertEqual(manifestCandidates[1].url, manifestURL, "github 线路直连不改写")
        XCTAssertEqual(manifestCandidates[4].url.absoluteString,
                       "https://cdn.gh-proxy.org/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.json")

        let directFirst = BundledThemeUpdateRoutes.manifestCandidates(name: "pure_minimal",
                                                                      preferred: .github)
        XCTAssertEqual(directFirst.first?.route, .github)
        XCTAssertEqual(directFirst.first?.url, manifestURL)
        XCTAssertEqual(directFirst.dropFirst().first?.url.absoluteString,
                       "https://gh-proxy.com/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.json")

        let manifest = try repoManifest()
        let assetCandidates = BundledThemeUpdateRoutes.assetCandidates(manifest: manifest, preferred: .ghm)
        XCTAssertEqual(assetCandidates.map(\.route),
                       [.ghm, .github, .ghProxyCom, .githubTbap, .ghProxyCDN])
        XCTAssertEqual(assetCandidates[0].url.absoluteString,
                       "https://ghm.078465.xyz/https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/builtin-themes/pure_minimal.ntm")
        XCTAssertEqual(assetCandidates[1].url, assetURL)
        XCTAssertEqual(assetCandidates.count, AppDownloadRoute.allCases.count)
    }

    // MARK: - Verification (hard reject)

    func testVerifierAcceptsValidPackageAndRejectsSizeShaCrcAndBadNtm() throws {
        let data = try repoThemeData()
        let manifest = try repoManifest()
        let package = try BundledThemeUpdateVerifier.verify(data: data, manifest: manifest)
        XCTAssertEqual(package.slug, "pure_minimal")
        XCTAssertEqual(package.totalBytes, 756288)

        // 大小不一致 → 硬拒绝
        XCTAssertThrowsError(try BundledThemeUpdateVerifier.verify(data: data.dropLast(), manifest: manifest)) { error in
            XCTAssertEqual(error as? BundledThemeUpdateVerificationError,
                           .sizeMismatch(expected: 756288, actual: 756287))
        }

        // 内容被改动（即使大小一致）→ SHA-256 硬拒绝
        var tampered = [UInt8](data)
        tampered[tampered.count - 1] ^= 0x01
        let tamperedData = Data(tampered)
        XCTAssertThrowsError(try BundledThemeUpdateVerifier.verify(data: tamperedData, manifest: manifest)) { error in
            guard case .sha256Mismatch(let expected, let actual)? = error as? BundledThemeUpdateVerificationError else {
                return XCTFail("SHA-256 不一致必须硬拒绝，实际: \(error)")
            }
            XCTAssertEqual(expected, manifest.sha256)
            XCTAssertEqual(actual, AppUpdateDigest.sha256Hex(of: tamperedData))
        }

        // 正确 SHA-256 但 CRC32 清单不符 → 拒绝
        let wrongCRC = BundledThemeManifest(name: manifest.name,
                                            title: manifest.title,
                                            version: manifest.version,
                                            size: manifest.size,
                                            sha256: manifest.sha256,
                                            crc32: "0x00000000",
                                            url: manifest.url)
        XCTAssertThrowsError(try BundledThemeUpdateVerifier.verify(data: data, manifest: wrongCRC)) { error in
            XCTAssertEqual(error as? BundledThemeUpdateVerificationError,
                           .crc32Mismatch(expected: "0x00000000", actual: "0x802a159d"))
        }

        // 大小/SHA-256/CRC32 都对，但不是合法 NTM 包 → 拒绝
        var garbage = [UInt8](repeating: 0x2A, count: 256)
        garbage[0] = 0x00
        let garbageData = Data(garbage)
        let garbageManifest = BundledThemeManifest(name: manifest.name,
                                                   title: manifest.title,
                                                   version: manifest.version,
                                                   size: garbageData.count,
                                                   sha256: AppUpdateDigest.sha256Hex(of: garbageData),
                                                   crc32: String(format: "0x%08x", CRC32.checksum(garbage)),
                                                   url: manifest.url)
        XCTAssertThrowsError(try BundledThemeUpdateVerifier.verify(data: garbageData, manifest: garbageManifest)) { error in
            guard case .invalidPackage? = error as? BundledThemeUpdateVerificationError else {
                return XCTFail("非法 NTM 包必须拒绝，实际: \(error)")
            }
        }
    }

    // MARK: - Store round-trip + corrupt fallback

    func testStoreRoundTripAndCorruptCopyFallsBackToBundled() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("BundledThemeStore-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let bundledURL = root.appendingPathComponent("pure_minimal.ntm")
        let data = try repoThemeData()
        try data.write(to: bundledURL)
        let manifest = try repoManifest()
        let directory = root.appendingPathComponent("BundledThemeUpdates", isDirectory: true)
        let store = BundledThemeUpdateStore(directory: directory)

        // 初始：无沙盒更新，使用内置副本
        XCTAssertNil(store.validStoredURL(for: "pure_minimal"))
        let initial = try XCTUnwrap(store.resolve(name: "pure_minimal", bundledURL: bundledURL))
        XCTAssertEqual(initial.source, .bundled)
        XCTAssertEqual(initial.url, bundledURL)
        XCTAssertEqual(initial.sha256, manifest.sha256)
        XCTAssertFalse(initial.isUpdated)
        XCTAssertEqual(store.effectiveURL(for: "pure_minimal", bundledURL: bundledURL), bundledURL)

        // 保存到沙盒 BundledThemeUpdates/<name>.ntm + metadata
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let record = try store.save(data: data, manifest: manifest, at: when)
        XCTAssertEqual(record.name, "pure_minimal")
        XCTAssertEqual(record.version, manifest.version)
        XCTAssertEqual(record.sha256, manifest.sha256)
        XCTAssertEqual(record.crc32, manifest.crc32)
        XCTAssertEqual(record.updatedAt, when)
        let storedFile = try XCTUnwrap(store.fileURL(for: "pure_minimal"))
        let metadataFile = try XCTUnwrap(store.metadataURL(for: "pure_minimal"))
        XCTAssertEqual(storedFile.lastPathComponent, "pure_minimal.ntm")
        XCTAssertEqual(storedFile.deletingLastPathComponent().lastPathComponent, "BundledThemeUpdates")
        XCTAssertTrue(fm.fileExists(atPath: storedFile.path))
        XCTAssertTrue(fm.fileExists(atPath: metadataFile.path))

        // 重新打开 store：沙盒副本优先
        let reopened = BundledThemeUpdateStore(directory: directory)
        XCTAssertEqual(reopened.validStoredRecord(for: "pure_minimal"), record)
        XCTAssertEqual(reopened.validStoredURL(for: "pure_minimal"), storedFile)
        let updated = try XCTUnwrap(reopened.resolve(name: "pure_minimal", bundledURL: bundledURL))
        XCTAssertEqual(updated.source, .updated)
        XCTAssertEqual(updated.url, storedFile)
        XCTAssertEqual(updated.version, manifest.version)
        XCTAssertEqual(updated.sha256, manifest.sha256)
        XCTAssertEqual(updated.size, manifest.size)
        XCTAssertEqual(reopened.effectiveURL(for: "pure_minimal", bundledURL: bundledURL), storedFile)

        // 沙盒副本损坏（同长度改 1 字节）→ 自动回退内置副本
        var corrupted = [UInt8](data)
        corrupted[100] ^= 0xFF
        try Data(corrupted).write(to: storedFile, options: .atomic)
        XCTAssertNil(reopened.validStoredRecord(for: "pure_minimal"))
        XCTAssertNil(reopened.validStoredURL(for: "pure_minimal"))
        let fallback = try XCTUnwrap(reopened.resolve(name: "pure_minimal", bundledURL: bundledURL))
        XCTAssertEqual(fallback.source, .bundled)
        XCTAssertEqual(fallback.url, bundledURL)
        XCTAssertEqual(fallback.sha256, manifest.sha256)
        XCTAssertEqual(reopened.effectiveURL(for: "pure_minimal", bundledURL: bundledURL), bundledURL)

        // 元数据损坏同样回退
        try data.write(to: storedFile, options: .atomic)
        try Data("{broken".utf8).write(to: metadataFile, options: .atomic)
        XCTAssertNil(reopened.validStoredURL(for: "pure_minimal"))
        XCTAssertEqual(reopened.resolve(name: "pure_minimal", bundledURL: bundledURL)?.source, .bundled)

        // 重新保存恢复后，删除沙盒副本也回退内置
        try reopened.save(data: data, manifest: manifest, at: when)
        XCTAssertEqual(reopened.resolve(name: "pure_minimal", bundledURL: bundledURL)?.source, .updated)
        reopened.removeStored(for: "pure_minimal")
        XCTAssertEqual(reopened.resolve(name: "pure_minimal", bundledURL: bundledURL)?.source, .bundled)

        // 默认目录名符合约定
        XCTAssertEqual(BundledThemeUpdateStore.defaultDirectory().lastPathComponent, "BundledThemeUpdates")
        XCTAssertNil(store.fileURL(for: "../evil"))
    }

    func testStoreRejectsMismatchedManifestWithoutWriting() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("BundledThemeStoreReject-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let store = BundledThemeUpdateStore(directory: root)
        let data = try repoThemeData()
        let manifest = try repoManifest()
        let bad = BundledThemeManifest(name: manifest.name,
                                       title: manifest.title,
                                       version: "20261222-756288",
                                       size: manifest.size,
                                       sha256: String(repeating: "0", count: 64),
                                       crc32: manifest.crc32,
                                       url: manifest.url)
        XCTAssertThrowsError(try store.save(data: data, manifest: bad))
        XCTAssertNil(store.validStoredURL(for: "pure_minimal"))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("pure_minimal.ntm").path))
    }

    // MARK: - Ignore per version + launch policy

    func testThemeIgnorePerVersionAndPromptPolicy() throws {
        let defaults = userDefaultsSuite()
        let prefs = BundledThemeUpdatePreferences(defaults: defaults)
        let manifest = try repoManifest()
        let oldSHA = String(repeating: "1", count: 64)

        XCTAssertEqual(prefs.promptPolicy(for: manifest, effectiveSHA256: manifest.sha256), .none,
                       "已是最新不提示")
        XCTAssertNil(prefs.ignoredVersion(for: "pure_minimal"))
        XCTAssertEqual(prefs.promptPolicy(for: manifest, effectiveSHA256: oldSHA), .optional)

        prefs.ignore(version: manifest.version, for: "pure_minimal")
        XCTAssertEqual(prefs.ignoredVersion(for: "pure_minimal"), manifest.version)
        XCTAssertEqual(prefs.promptPolicy(for: manifest, effectiveSHA256: oldSHA),
                       .ignored(version: manifest.version), "忽略的版本不再提示")
        // 持久化 + 按主题独立
        let reopened = BundledThemeUpdatePreferences(defaults: defaults)
        XCTAssertEqual(reopened.promptPolicy(for: manifest, effectiveSHA256: oldSHA),
                       .ignored(version: manifest.version))
        XCTAssertNil(reopened.ignoredVersion(for: "pure_island"))
        XCTAssertEqual(reopened.promptPolicy(for: manifest, effectiveSHA256: manifest.sha256), .none,
                       "即使忽略版本，已是最新仍不提示")

        // 新版本（不同 version）仍会提示
        let newer = BundledThemeManifest(name: manifest.name,
                                         title: manifest.title,
                                         version: "20261223-756288",
                                         size: manifest.size,
                                         sha256: String(repeating: "2", count: 64),
                                         crc32: manifest.crc32,
                                         url: manifest.url)
        XCTAssertEqual(reopened.promptPolicy(for: newer, effectiveSHA256: oldSHA), .optional)

        prefs.clearIgnored(for: "pure_minimal")
        XCTAssertNil(prefs.ignoredVersion(for: "pure_minimal"))
        XCTAssertEqual(prefs.promptPolicy(for: manifest, effectiveSHA256: oldSHA), .optional)
    }

    func testLaunchPolicyIgnoredDisabledAndSilentFailure() {
        let defaults = userDefaultsSuite()
        let appStore = AppUpdateStore(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let info = AppUpdateInfo(tag: ParsedReleaseTag(versionName: "1.6.2", build: 36))

        // 开关开启：每次启动都检查（即便刚检查过）
        appStore.markChecked(at: t0)
        XCTAssertTrue(appStore.shouldAutoCheck(now: t0))
        XCTAssertTrue(LaunchUpdatePolicy.shouldAutoCheck(autoCheckEnabled: appStore.autoCheckEnabled))

        // 忽略版本不提示
        appStore.ignore(build: 36)
        XCTAssertEqual(appStore.promptPolicy(for: info, currentBuild: 35), AppUpdatePromptPolicy.none)
        let themePrefs = BundledThemeUpdatePreferences(defaults: defaults)
        let manifest = BundledThemeManifest(name: "pure_minimal",
                                            title: "简约 · pure_minimal",
                                            version: "20261222-756288",
                                            size: 756288,
                                            sha256: String(repeating: "a", count: 64),
                                            crc32: "0x802a159d",
                                            url: BundledThemeUpdateEndpoint.assetURL(name: "pure_minimal"))
        themePrefs.ignore(version: manifest.version, for: "pure_minimal")
        XCTAssertEqual(themePrefs.promptPolicy(for: manifest, effectiveSHA256: String(repeating: "b", count: 64)),
                       .ignored(version: manifest.version))

        // 设置开关关闭：不检查（App 与主题共用）
        appStore.autoCheckEnabled = false
        XCTAssertFalse(appStore.shouldAutoCheck(now: t0))
        XCTAssertFalse(LaunchUpdatePolicy.shouldAutoCheck(autoCheckEnabled: appStore.autoCheckEnabled))

        // 失败静默（不弹窗）；手动检查才展示
        XCTAssertFalse(LaunchUpdatePolicy.shouldSurfaceFailure(manual: false))
        XCTAssertTrue(LaunchUpdatePolicy.shouldSurfaceFailure(manual: true))
    }

    // MARK: - Catalog (pure_minimal now, pure_island reserved)

    func testCatalogReservesPureIslandUntilFilesExist() {
        let minimalOnly = BundledThemeCatalog.updatableThemes { $0 == "pure_minimal.ntm" }
        XCTAssertEqual(minimalOnly.map(\.name), ["pure_minimal"])
        XCTAssertFalse(BundledThemeCatalog.pureMinimal.isReserved)
        XCTAssertTrue(BundledThemeCatalog.pureIsland.isReserved)

        let both = BundledThemeCatalog.updatableThemes { $0 == "pure_minimal.ntm" || $0 == "pure_island.ntm" }
        XCTAssertEqual(both.map(\.name), ["pure_minimal", "pure_island"],
                       "pure_island 文件存在时自动激活")
        XCTAssertTrue(BundledThemeCatalog.updatableThemes { _ in false }.isEmpty)
        XCTAssertEqual(BundledThemeCatalog.entry(named: "pure_minimal"), BundledThemeCatalog.pureMinimal)
        XCTAssertEqual(BundledThemeCatalog.entry(named: "pure_island"), BundledThemeCatalog.pureIsland)
        XCTAssertNil(BundledThemeCatalog.entry(named: "unknown"))
        XCTAssertTrue(BundledThemeCatalog.isValidThemeName("pure_minimal"))
        XCTAssertFalse(BundledThemeCatalog.isValidThemeName("../pure_minimal"))
        XCTAssertFalse(BundledThemeCatalog.isValidThemeName("Pure_Minimal"))
    }
}

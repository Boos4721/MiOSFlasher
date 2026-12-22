import XCTest
@testable import MiOSFlasherCore

final class AssetsManifestTests: XCTestCase {
    private let sampleJSON = """
    {
      "schema": 1,
      "upstream": {
        "repository": "example/upstream",
        "release": "v9.9.9",
        "apkAsset": "miosflasher_v9.9.9.apk"
      },
      "assets": [
        {"name": "fw.bin", "role": "firmware", "size": 123, "sha256": "aa"},
        {"name": "stock.bin", "role": "rollback", "size": 45, "sha256": "bb"},
        {"name": "a.ntm", "role": "theme", "size": 67, "sha256": "cc"},
        {"name": "b.ntm", "role": "theme", "size": 89, "sha256": "dd"}
      ]
    }
    """

    func testDecodeAndLookupRoles() throws {
        let manifest = try AssetsManifest.decode(Data(sampleJSON.utf8))
        XCTAssertEqual(manifest.schema, 1)
        XCTAssertEqual(manifest.upstream.repository, "example/upstream")
        XCTAssertEqual(manifest.upstream.release, "v9.9.9")
        XCTAssertEqual(manifest.apkDownloadURL?.absoluteString,
                       "https://github.com/example/upstream/releases/download/v9.9.9/miosflasher_v9.9.9.apk")
        XCTAssertEqual(manifest.firmwareAsset?.name, "fw.bin")
        XCTAssertEqual(manifest.firmwareAsset?.resourceName, "fw")
        XCTAssertEqual(manifest.firmwareAsset?.fileExtension, "bin")
        XCTAssertEqual(manifest.rollbackAsset?.name, "stock.bin")
        XCTAssertEqual(manifest.themeAssets.map(\.name), ["a.ntm", "b.ntm"])
        XCTAssertEqual(manifest.asset(named: "b.ntm")?.size, 89)
        XCTAssertNil(manifest.asset(named: "missing.ntm"))
        XCTAssertEqual(manifest.assets(role: "theme").count, 2)
    }

    func testLabelsDeriveFromManifest() throws {
        let manifest = try AssetsManifest.decode(Data(sampleJSON.utf8))
        XCTAssertEqual(manifest.firmwareVersion, "9.9.9")
        XCTAssertEqual(manifest.firmwareTitle, "mios-tft v9.9.9（米系主题）")
        XCTAssertEqual(manifest.firmwareShortTitle, "米系 v9.9.9")
        XCTAssertEqual(manifest.firmwareLoadedLabel, "米系 mios-tft v9.9.9")
    }

    func testRepositoryManifestVersionConsistency() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let manifest = try AssetsManifest.decode(Data(contentsOf: repoRoot.appendingPathComponent("assets.json")))
        XCTAssertEqual(manifest.upstream.apkAsset, "miosflasher_\(manifest.upstream.release).apk")
        XCTAssertEqual(manifest.firmwareVersion, String(manifest.upstream.release.dropFirst()))
        XCTAssertTrue(manifest.firmwareTitle.contains(manifest.upstream.release))
    }

    /// 防回归：App 与 Core 源码不得硬编码上游版本号字面量（如 "1.6.1"），
    /// 版本号只能来自 assets.json / Info.plist 派生。TFT 版本 "2.5.15" 不在拦截范围。
    func testNoHardcodedUpstreamVersionLiteralsInSources() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pattern = try NSRegularExpression(pattern: #"1\.\d+\.\d+"#)
        var offenders: [String] = []
        for root in ["App", "Packages/MiOSFlasherCore/Sources"] {
            let dir = repoRoot.appendingPathComponent(root)
            guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                // FirmwareCatalog 是降级回退版本目录数据本身，版本号即其内容，豁免。
                if url.lastPathComponent == "FirmwareCatalog.swift" { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                if pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                    offenders.append(url.path.replacingOccurrences(of: repoRoot.path + "/", with: ""))
                }
            }
        }
        XCTAssertTrue(offenders.isEmpty, "硬编码版本号字面量出现在: \(offenders.joined(separator: ", "))")
    }

    /// 防回归（build34）：用户可见文案统一用「模拟器」，不得再出现旧称「模拟预览」
    /// （与「演示视频」区分：模拟器=手动调参，演示视频=自动播放）。扫描 App/Core 源码与 README。
    func testNoLegacySimulatorPreviewWordingInSources() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        var offenders: [String] = []
        func scan(_ url: URL) throws {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("模拟" + "预览") {
                offenders.append(url.path.replacingOccurrences(of: repoRoot.path + "/", with: ""))
            }
        }
        for rootName in ["App", "Packages/MiOSFlasherCore/Sources"] {
            let dir = repoRoot.appendingPathComponent(rootName)
            guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                try scan(url)
            }
        }
        try scan(repoRoot.appendingPathComponent("README.md"))
        XCTAssertTrue(offenders.isEmpty, "旧称「模拟" + "预览」仍出现在: \(offenders.joined(separator: ", "))")
    }

    func testDecodeRejectsMalformedJSON() {
        XCTAssertThrowsError(try AssetsManifest.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try AssetsManifest.decode(Data("{\"schema\":1}".utf8)))
    }

    func testRepositoryManifestIsWellFormedAndMatchesLocalAssets() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MiOSFlasherCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MiOSFlasherCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
        let manifestURL = repoRoot.appendingPathComponent("assets.json")
        let manifest = try AssetsManifest.decode(Data(contentsOf: manifestURL))
        XCTAssertEqual(manifest.schema, 1)
        XCTAssertFalse(manifest.upstream.repository.isEmpty)
        XCTAssertTrue(manifest.upstream.release.hasPrefix("v"))
        XCTAssertTrue(manifest.upstream.apkAsset.hasSuffix(".apk"))
        XCTAssertEqual(manifest.firmwareAsset?.name, "mios-tft.bin")
        XCTAssertEqual(manifest.rollbackAsset?.name, "Stock_TFT_2.5.15_FullAB_Rollback.bin")
        XCTAssertEqual(Set(manifest.themeAssets.map(\.name)),
                       ["xiaomi_os.ntm", "eva_system01.ntm", "bmw_id8.ntm", "ktm_track_big.ntm"])
        for asset in manifest.assets {
            XCTAssertGreaterThan(asset.size, 0, asset.name)
            XCTAssertEqual(asset.sha256.count, 64, asset.name)
            XCTAssertTrue(asset.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase }, asset.name)
            let local = repoRoot.appendingPathComponent("App/Resources/\(asset.name)")
            if let data = try? Data(contentsOf: local) {
                XCTAssertEqual(data.count, asset.size, "\(asset.name) size vs assets.json")
                XCTAssertEqual(Hex.encode(SHA256Hash.hash([UInt8](data))).lowercased(), asset.sha256.lowercased(),
                               "\(asset.name) sha256 vs assets.json")
            }
        }
    }
}

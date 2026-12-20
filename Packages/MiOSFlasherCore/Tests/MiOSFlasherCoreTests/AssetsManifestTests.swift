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
                       ["eva_system01.ntm", "bmw_id8.ntm", "ktm_track_big.ntm"])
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

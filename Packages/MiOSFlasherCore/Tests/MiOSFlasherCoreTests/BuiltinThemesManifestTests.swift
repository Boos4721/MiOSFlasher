import CryptoKit
import XCTest
@testable import MiOSFlasherCore

/// 内置自制主题清单（builtin-themes/builtin-themes.json）与仓库内主题文件的一致性：
/// 更新简约主题时替换 builtin-themes/pure_minimal.ntm 后必须同步清单哈希，
/// 本测试保证清单与文件永远对齐（CI 与本地都跑）。
final class BuiltinThemesManifestTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MiOSFlasherCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MiOSFlasherCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
    }

    func testBuiltinThemesManifestMatchesRepositoryFiles() throws {
        let manifestURL = repoRoot.appendingPathComponent("builtin-themes/builtin-themes.json")
        let data = try Data(contentsOf: manifestURL)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["schema"] as? Int, 1)
        let themes = try XCTUnwrap(root["themes"] as? [[String: Any]])
        XCTAssertFalse(themes.isEmpty)
        for theme in themes {
            let name = try XCTUnwrap(theme["name"] as? String)
            let size = try XCTUnwrap(theme["size"] as? Int)
            let sha256 = try XCTUnwrap(theme["sha256"] as? String)
            let fileURL = repoRoot.appendingPathComponent("builtin-themes/\(name)")
            let fileData = try Data(contentsOf: fileURL)
            XCTAssertEqual(fileData.count, size, name)
            let digest = SHA256.hash(data: fileData).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, sha256, name)
        }
        // 简约主题必须在清单内（build34 起随 App 内置）。
        XCTAssertTrue(themes.contains { ($0["name"] as? String) == "pure_minimal.ntm" })
    }
}

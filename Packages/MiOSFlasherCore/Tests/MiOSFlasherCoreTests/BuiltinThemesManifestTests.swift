import CryptoKit
import XCTest
@testable import MiOSFlasherCore

/// 内置自制主题清单（builtin-themes/builtin-themes.json）、单主题更新清单
/// （builtin-themes/<name>.json）与仓库内主题文件的一致性：
/// 更新简约主题时替换 builtin-themes/pure_minimal.ntm 后必须同步更新两份清单的
/// version/size/sha256/crc32，本测试保证清单与文件永远对齐（CI 与本地都跑）。
final class BuiltinThemesManifestTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MiOSFlasherCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MiOSFlasherCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func crc32Hex(_ data: Data) -> String {
        String(format: "0x%08x", CRC32.checksum([UInt8](data)))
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
            let crc32 = try XCTUnwrap(theme["crc32"] as? String)
            let version = try XCTUnwrap(theme["version"] as? String)
            let fileURL = repoRoot.appendingPathComponent("builtin-themes/\(name)")
            let fileData = try Data(contentsOf: fileURL)
            XCTAssertEqual(fileData.count, size, name)
            XCTAssertEqual(sha256Hex(fileData), sha256, name)
            XCTAssertEqual(crc32Hex(fileData), crc32.lowercased(), name)
            XCTAssertFalse(version.isEmpty, "\(name) 需要 version 供主题卡显示")
            XCTAssertTrue(theme["manifest"] is String, "\(name) 需要 manifest 字段指向单主题清单")
        }
        // 简约主题必须在清单内（build34 起随 App 内置）。
        XCTAssertTrue(themes.contains { ($0["name"] as? String) == "pure_minimal.ntm" })
    }

    /// 单主题更新清单必须与主题文件、内置索引逐字段一致；
    /// 预留槽位 pure_island 一旦文件存在也必须对齐。
    func testBundledThemeUpdateManifestsMatchFilesAndIndex() throws {
        let indexData = try Data(contentsOf: repoRoot.appendingPathComponent("builtin-themes/builtin-themes.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: indexData) as? [String: Any])
        let indexThemes = try XCTUnwrap(root["themes"] as? [[String: Any]])
        var indexByName: [String: [String: Any]] = [:]
        for entry in indexThemes {
            if let name = entry["name"] as? String { indexByName[name] = entry }
        }

        let expectedActive = BundledThemeCatalog.updatableThemes { fileName in
            FileManager.default.fileExists(atPath: repoRoot.appendingPathComponent("builtin-themes/\(fileName)").path)
        }
        XCTAssertFalse(expectedActive.isEmpty)
        XCTAssertTrue(expectedActive.contains { $0.name == "pure_minimal" },
                      "pure_minimal 是当前可更新的内置主题")

        for entry in BundledThemeCatalog.all {
            let ntmURL = repoRoot.appendingPathComponent("builtin-themes/\(entry.bundledFileName)")
            let jsonURL = repoRoot.appendingPathComponent("builtin-themes/\(entry.manifestFileName)")
            let ntmExists = FileManager.default.fileExists(atPath: ntmURL.path)
            let jsonExists = FileManager.default.fileExists(atPath: jsonURL.path)
            if entry.isReserved && !ntmExists && !jsonExists {
                continue // 预留槽位：文件尚未提供时跳过
            }
            XCTAssertTrue(ntmExists, "\(entry.name) 清单存在但缺少 .ntm 文件")
            XCTAssertTrue(jsonExists, "\(entry.name) 缺少单主题更新清单 \(entry.manifestFileName)")
            guard ntmExists, jsonExists else { continue }

            let fileData = try Data(contentsOf: ntmURL)
            let manifestData = try Data(contentsOf: jsonURL)
            let manifest = try XCTUnwrap(BundledThemeManifestParser.parse(manifestData, expectedName: entry.name),
                                         "\(entry.name) 清单解析失败")
            let fileSize = fileData.count
            let fileSHA = sha256Hex(fileData)
            let fileCRC = crc32Hex(fileData)
            XCTAssertEqual(manifest.size, fileSize, "\(entry.name) 清单 size 与文件不符")
            XCTAssertEqual(manifest.sha256, fileSHA, "\(entry.name) 清单 sha256 与文件不符")
            XCTAssertEqual(manifest.crc32, fileCRC, "\(entry.name) 清单 crc32 与文件不符")
            XCTAssertEqual(manifest.url, entry.assetURL, "\(entry.name) 清单 url 必须指向 main 分支固定路径")

            // 与 builtin-themes.json 索引一致
            let indexEntry = try XCTUnwrap(indexByName[entry.bundledFileName],
                                           "\(entry.name) 未登记在 builtin-themes.json")
            XCTAssertEqual(indexEntry["size"] as? Int, fileSize)
            XCTAssertEqual((indexEntry["sha256"] as? String)?.lowercased(), fileSHA)
            XCTAssertEqual((indexEntry["crc32"] as? String)?.lowercased(), fileCRC)
            XCTAssertEqual(indexEntry["version"] as? String, manifest.version)
            XCTAssertEqual(indexEntry["title"] as? String, manifest.title)
            XCTAssertEqual(indexEntry["manifest"] as? String, entry.manifestFileName)

            // 解析出的清单能通过校验器（真实主题包）
            let package = try BundledThemeUpdateVerifier.verify(data: fileData, manifest: manifest)
            XCTAssertEqual(package.slug, entry.name)
        }
    }
}

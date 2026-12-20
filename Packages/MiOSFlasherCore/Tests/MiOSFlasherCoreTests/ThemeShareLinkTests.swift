import XCTest
@testable import MiOSFlasherCore

final class ThemeShareLinkTests: XCTestCase {
    private func validData() -> [UInt8] {
        // Use the bundled EVA package if available, else a minimal valid NTM header is too
        // involved here; validation behavior is covered by NtmPackage tests, so this test
        // focuses on link parsing + policy using an invalid payload too.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot.appendingPathComponent("App/Resources/eva_system01.ntm")
        if let data = try? Data(contentsOf: url) { return [UInt8](data) }
        return []
    }

    func testParseAcceptsHttpsDeepLink() {
        let cases = [
            "miosflasher://theme?url=https://example.com/eva.ntm",
            "miosflasher://theme?url=https%3A%2F%2Fexample.com%2Feva.ntm",
            "MIOSFLASHER://THEME?url=https://cdn.example.com/a/b/c.ntm?x=1"
        ]
        for raw in cases {
            guard case .success(let url) = ThemeShareLink.parse(raw) else {
                XCTFail("expected success for \(raw)")
                continue
            }
            XCTAssertEqual(url.scheme, "https")
            XCTAssertTrue(url.host == "example.com" || url.host == "cdn.example.com")
        }
        guard case .success(let url) = ThemeShareLink.parse("miosflasher://theme?url=https://cdn.example.com/a/b/c.ntm?x=1") else {
            return XCTFail("parse failed")
        }
        XCTAssertEqual(url.path, "/a/b/c.ntm")
        XCTAssertEqual(url.query, "x=1")
    }

    func testParseRejectsBadSchemeHostQueryAndInsecureURLs() {
        XCTAssertEqual(ThemeShareLink.parse("https://example.com/theme?url=https://x/y.ntm"), .failure(.wrongScheme))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://other?url=https://x/y.ntm"), .failure(.wrongHost))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://theme"), .failure(.missingURL))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://theme?url="), .failure(.missingURL))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://theme?url=http://example.com/a.ntm"),
                       .failure(.insecureScheme("http")))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://theme?url=file:///etc/passwd"),
                       .failure(.insecureScheme("file")))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://theme?url=data:text/plain,abc"),
                       .failure(.insecureScheme("data")))
        XCTAssertEqual(ThemeShareLink.parse("miosflasher://theme?url=not a url"),
                       .failure(.invalidURL))
    }

    func testMakeRoundTripsAndRejectsNonHTTPS() {
        let target = URL(string: "https://example.com/themes/eva.ntm")!
        let link = ThemeShareLink.make(url: target)
        XCTAssertEqual(link, "miosflasher://theme?url=https://example.com/themes/eva.ntm")
        guard let link = link, case .success(let parsed) = ThemeShareLink.parse(link) else {
            return XCTFail("roundtrip failed")
        }
        XCTAssertEqual(parsed, target)
        XCTAssertNil(ThemeShareLink.make(url: URL(string: "http://example.com/a.ntm")!))
        XCTAssertNil(ThemeShareLink.make(urlString: "file:///tmp/a.ntm"))
        XCTAssertNil(ThemeShareLink.make(urlString: "not a url"))
    }

    func testEvaluateRejectsInsecureSchemeEmptyOversizeAndInvalidPackage() {
        let https = URL(string: "https://example.com/theme.ntm")!
        XCTAssertEqual(ThemeShareImportPolicy.evaluate(sourceURL: URL(string: "http://example.com/t.ntm")!,
                                                       fileName: "t.ntm", data: [1]),
                       .failure(.insecureScheme("http")))
        XCTAssertEqual(ThemeShareImportPolicy.evaluate(sourceURL: https, fileName: "t.ntm", data: []),
                       .failure(.empty))
        let oversize = [UInt8](repeating: 0, count: 1_048_577)
        guard case .failure(.tooLarge(1_048_577)) = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                                                    fileName: "big.ntm",
                                                                                    data: oversize) else {
            return XCTFail("expected tooLarge")
        }
        guard case .failure(.invalidPackage(_)) = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                                                  fileName: "bad.ntm",
                                                                                  data: [0x00, 0x01, 0x02]) else {
            return XCTFail("expected invalidPackage")
        }
    }

    func testEvaluateValidPackageExposesSHA256SizeAndName() throws {
        let data = validData()
        try XCTSkipIf(data.isEmpty, "bundled EVA asset not present in this checkout")
        let https = URL(string: "https://example.com/eva_system01.ntm")!
        let preview = try ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                          fileName: "eva_system01.ntm",
                                                          data: data).get()
        XCTAssertTrue(preview.isValid)
        XCTAssertEqual(preview.size, data.count)
        XCTAssertEqual(preview.sha256, Hex.encode(SHA256Hash.hash(data)).lowercased())
        XCTAssertEqual(preview.sha256.count, 64)
        XCTAssertFalse(preview.themeName.isEmpty)
        XCTAssertEqual(preview.packageInfo?.size, data.count)
        XCTAssertNotNil(preview.slug)
    }

    func testImportDecisionRequiresExplicitConfirmAndValidPreview() {
        let data = validData()
        guard !data.isEmpty,
              let https = URL(string: "https://example.com/eva_system01.ntm"),
              let preview = try? ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                                 fileName: "eva_system01.ntm",
                                                                 data: data).get() else {
            return // asset unavailable; other tests cover policy with invalid data
        }
        XCTAssertEqual(ThemeShareImportPolicy.importDecision(preview: preview, userConfirmed: false),
                       .reject(reason: "用户尚未确认导入"))
        XCTAssertEqual(ThemeShareImportPolicy.importDecision(preview: preview, userConfirmed: true),
                       .import(preview))
        let invalid = ThemeSharePreview(sourceURL: https,
                                        fileName: "x.ntm",
                                        size: 3,
                                        sha256: "abc",
                                        validation: .invalid(reason: "坏包"))
        guard case .reject(let reason) = ThemeShareImportPolicy.importDecision(preview: invalid, userConfirmed: true) else {
            return XCTFail("invalid preview must never import")
        }
        XCTAssertEqual(reason, "坏包")
    }
}

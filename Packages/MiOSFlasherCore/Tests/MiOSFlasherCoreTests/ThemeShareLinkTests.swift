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
        let oversize = [UInt8](repeating: 0, count: ThemeShareDownloadPolicy.maxBytes + 1)
        guard case .failure(.tooLarge(ThemeShareDownloadPolicy.maxBytes + 1)) = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                                                                               fileName: "big.ntm",
                                                                                                               data: oversize) else {
            return XCTFail("expected tooLarge")
        }
        // 上限内但超过 NTM 包 1 MB 限制：由 NTM 校验拒绝（不是下载超限）。
        let overPackage = [UInt8](repeating: 0, count: ThemeShareDownloadPolicy.maxBytes)
        guard case .failure(.invalidPackage(_)) = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                                                  fileName: "over.ntm",
                                                                                  data: overPackage) else {
            return XCTFail("expected invalidPackage for oversize NTM within download cap")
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


final class ThemeSharePayloadTests: XCTestCase {
    private func validData() -> [UInt8] {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot.appendingPathComponent("App/Resources/eva_system01.ntm")
        if let data = try? Data(contentsOf: url) { return [UInt8](data) }
        return []
    }

    func testDeepLinkRoundTripWithSHA256AndName() throws {
        let target = URL(string: "https://files.catbox.moe/eva-549f2597.ntm")!
        let sha = String(repeating: "a1", count: 32)
        let link = try XCTUnwrap(ThemeShareLink.make(url: target, sha256: sha.uppercased(), name: "EVA 战术蜂窝"))
        XCTAssertTrue(link.hasPrefix("miosflasher://theme?url="))
        let payload = try ThemeShareLink.parsePayload(link).get()
        XCTAssertEqual(payload.url, target)
        XCTAssertEqual(payload.sha256, sha)
        XCTAssertEqual(payload.name, "EVA 战术蜂窝")
        XCTAssertEqual(payload.deepLink, link)

        // `parse` remains back-compatible and returns just the URL.
        XCTAssertEqual(try ThemeShareLink.parse(link).get(), target)
    }

    func testDeepLinkBackCompatWithoutSHAAndName() throws {
        let link = "miosflasher://theme?url=https%3A%2F%2Fexample.com%2Fa.ntm"
        let payload = try ThemeShareLink.parsePayload(link).get()
        XCTAssertEqual(payload.url.absoluteString, "https://example.com/a.ntm")
        XCTAssertNil(payload.sha256)
        XCTAssertNil(payload.name)
        // Empty params are treated as absent.
        let empty = try ThemeShareLink.parsePayload("miosflasher://theme?url=https://example.com/a.ntm&sha256=&name=").get()
        XCTAssertNil(empty.sha256)
        XCTAssertNil(empty.name)
    }

    func testDeepLinkRejectsMalformedSHA256() {
        XCTAssertEqual(ThemeShareLink.parsePayload("miosflasher://theme?url=https://example.com/a.ntm&sha256=xyz"),
                       .failure(.invalidSHA256))
        XCTAssertEqual(ThemeShareLink.parsePayload("miosflasher://theme?url=https://example.com/a.ntm&sha256=" + String(repeating: "g", count: 64)),
                       .failure(.invalidSHA256))
        XCTAssertNil(ThemeShareLink.make(url: URL(string: "https://example.com/a.ntm")!, sha256: "1234", name: "x"))
    }

    func testEvaluateSHA256MismatchHardRejectsWithExactMessage() {
        let https = URL(string: "https://example.com/eva.ntm")!
        let data = validData()
        let wrong = String(repeating: "0", count: 64)
        let result = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                     fileName: "eva.ntm",
                                                     data: data.isEmpty ? [1, 2, 3] : data,
                                                     expectedSHA256: wrong)
        guard case .failure(let error) = result else {
            return XCTFail("expected sha mismatch")
        }
        XCTAssertEqual(error, .sha256Mismatch(expected: wrong, actual: ThemeShareDigest.sha256Hex(of: data.isEmpty ? [1, 2, 3] : data)))
        XCTAssertEqual(error.message, "文件校验失败：SHA-256 不匹配，已拒绝导入")
    }

    func testEvaluateMatchingSHA256AndBackCompatWithoutExpected() throws {
        let data = validData()
        try XCTSkipIf(data.isEmpty, "bundled EVA asset not present in this checkout")
        let https = URL(string: "https://example.com/eva_system01.ntm")!
        let sha = ThemeShareDigest.sha256Hex(of: data)
        let preview = try ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                          fileName: "eva_system01.ntm",
                                                          data: data,
                                                          expectedSHA256: sha.uppercased()).get()
        XCTAssertEqual(preview.sha256, sha)
        // Back-compat: nil / empty expected still works.
        XCTAssertNoThrow(try ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                             fileName: "eva_system01.ntm",
                                                             data: data,
                                                             expectedSHA256: nil).get())
        XCTAssertNoThrow(try ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                             fileName: "eva_system01.ntm",
                                                             data: data,
                                                             expectedSHA256: "").get())
    }
}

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

    func testDownloadHeadersUseDownloaderUserAgent() {
        let headers = ThemeShareDownloadPolicy.requestHeaders()
        XCTAssertEqual(headers["Accept"], "application/octet-stream")
        // filebin 只对含 curl 标识的下载器 UA 返回直链，浏览器型 UA 返回 HTML。
        XCTAssertTrue(headers["User-Agent"]?.contains("curl") == true)
        XCTAssertTrue(ThemeShareDownloadPolicy.fallbackUserAgent.hasPrefix("curl"))
    }

    func testEvaluateHTMLResponseIsNotReportedAsSHAMismatch() {
        let https = URL(string: "https://filebin.net/miosflasher-x/x.ntm")!
        let html = [UInt8]("<!DOCTYPE html><html><head><title>filebin</title></head></html>".utf8)
        let wrong = String(repeating: "0", count: 64)
        XCTAssertEqual(ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                       fileName: "x.ntm",
                                                       data: html,
                                                       expectedSHA256: wrong),
                       .failure(.htmlResponse))
        XCTAssertTrue(ThemeShareDownloadError.htmlResponse.message.contains("网页"))
        // Content-Type 为 text/html 时同样识别（哪怕正文嗅探不命中）。
        XCTAssertEqual(ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                       fileName: "x.ntm",
                                                       data: [0x4E, 0x54, 0x4D, 0x31, 0x00],
                                                       contentType: "text/html; charset=utf-8"),
                       .failure(.htmlResponse))
        // BOM + 前导空白的 HTML 也识别。
        var bomHTML: [UInt8] = [0xEF, 0xBB, 0xBF, 0x20, 0x0A]
        bomHTML += [UInt8]("<html>hi</html>".utf8)
        XCTAssertTrue(ThemeShareContentSniff.looksLikeHTML(data: bomHTML, contentType: nil))
        XCTAssertFalse(ThemeShareContentSniff.looksLikeHTML(data: [0x4E, 0x54, 0x4D, 0x31], contentType: "application/octet-stream"))
    }

    func testEvaluateBadMagicIsInvalidPackageNotSHAMismatch() {
        let https = URL(string: "https://example.com/x.ntm")!
        let wrong = String(repeating: "0", count: 64)
        guard case .failure(.invalidPackage(_)) = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                                                  fileName: "x.ntm",
                                                                                  data: [0x00, 0x01, 0x02, 0x03, 0x04],
                                                                                  expectedSHA256: wrong) else {
            return XCTFail("expected invalidPackage for bad magic")
        }
        XCTAssertTrue(ThemeShareContentSniff.hasNTMMagic([0x4E, 0x54, 0x4D, 0x31, 0x00]))
        XCTAssertFalse(ThemeShareContentSniff.hasNTMMagic([0x4E, 0x54, 0x4D]))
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
        // 无内置资产时用带 NTM1 魔数的字节，确保走到 SHA 校验而不是包头校验
        // （干净检出没有未跟踪的 eva_system01.ntm 残留文件）。
        let payload: [UInt8] = data.isEmpty ? Array("NTM1".utf8) + [1, 2, 3] : data
        let result = ThemeShareImportPolicy.evaluate(sourceURL: https,
                                                     fileName: "eva.ntm",
                                                     data: payload,
                                                     expectedSHA256: wrong)
        guard case .failure(let error) = result else {
            return XCTFail("expected sha mismatch")
        }
        XCTAssertEqual(error, .sha256Mismatch(expected: wrong, actual: ThemeShareDigest.sha256Hex(of: payload)))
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


    func testPayloadAltLinksRoundTripAndLegacyCompat() throws {
        let sha = String(repeating: "a", count: 64)
        let primary = URL(string: "https://files.catbox.moe/eva-1.ntm")!
        let alt1 = URL(string: "https://filebin.net/miosflasher-eva-1/eva-1.ntm")!
        let alt2 = URL(string: "https://h.uguu.se/xyz.ntm")!
        let link = ThemeShareLink.make(url: primary, sha256: sha, name: "EVA", altURLs: [alt1, alt2])!
        XCTAssertTrue(link.contains("alt="))
        guard case .success(let payload) = ThemeShareLink.parsePayload(link) else {
            return XCTFail("alt payload must parse")
        }
        XCTAssertEqual(payload.url, primary)
        XCTAssertEqual(payload.altURLs, [alt1, alt2])
        XCTAssertEqual(payload.sha256, sha)
        XCTAssertEqual(payload.deepLink, link)

        // 旧格式（仅 url）兼容：altURLs 为空
        let legacy = ThemeShareLink.make(url: primary)!
        guard case .success(let legacyPayload) = ThemeShareLink.parsePayload(legacy) else {
            return XCTFail("legacy payload must parse")
        }
        XCTAssertTrue(legacyPayload.altURLs.isEmpty)
        XCTAssertEqual(legacyPayload.downloadCandidates, [primary])

        // 无效 alt（http / 与主链重复）被丢弃，不影响主链
        let dirty = "miosflasher://theme?url=https%3A%2F%2Ffiles.catbox.moe%2Feva-1.ntm&alt=http%3A%2F%2Fevil.example%2Fa.ntm&alt=https%3A%2F%2Ffiles.catbox.moe%2Feva-1.ntm&alt=https%3A%2F%2Ffilebin.net%2Fb%2Feva-1.ntm"
        guard case .success(let dirtyPayload) = ThemeShareLink.parsePayload(dirty) else {
            return XCTFail("dirty alt payload must parse")
        }
        XCTAssertEqual(dirtyPayload.altURLs, [URL(string: "https://filebin.net/b/eva-1.ntm")!])
    }

    func testJsDelivrMirrorConversion() {
        XCTAssertEqual(JsDelivrMirror.convert(URL(string: "https://raw.githubusercontent.com/Boos4721/themes/main/eva.ntm")!)?.absoluteString,
                       "https://cdn.jsdelivr.net/gh/Boos4721/themes@main/eva.ntm")
        XCTAssertEqual(JsDelivrMirror.convert(URL(string: "https://github.com/Boos4721/themes/blob/main/dir/eva.ntm")!)?.absoluteString,
                       "https://cdn.jsdelivr.net/gh/Boos4721/themes@main/dir/eva.ntm")
        XCTAssertEqual(JsDelivrMirror.convert(URL(string: "https://github.com/Boos4721/themes/raw/v1.6.2/eva.ntm")!)?.absoluteString,
                       "https://cdn.jsdelivr.net/gh/Boos4721/themes@v1.6.2/eva.ntm")
        // release 资产 / 非 GitHub / 路径不足 -> nil
        XCTAssertNil(JsDelivrMirror.convert(URL(string: "https://github.com/Boos4721/themes/releases/download/v1/eva.ntm")!))
        XCTAssertNil(JsDelivrMirror.convert(URL(string: "https://files.catbox.moe/eva.ntm")!))
        XCTAssertNil(JsDelivrMirror.convert(URL(string: "https://raw.githubusercontent.com/Boos4721/themes/main")!))
        XCTAssertNil(JsDelivrMirror.convert(URL(string: "http://raw.githubusercontent.com/a/b/main/eva.ntm")!))
    }

    func testDownloadChainPlanOrderAndFailureSummary() {
        let gh = URL(string: "https://raw.githubusercontent.com/Boos4721/themes/main/eva.ntm")!
        let mirror = URL(string: "https://cdn.jsdelivr.net/gh/Boos4721/themes@main/eva.ntm")!
        let cat = URL(string: "https://files.catbox.moe/eva.ntm")!
        // GitHub 主链：镜像优先、原链备用
        XCTAssertEqual(ShareDownloadChain.plan(primary: gh, altURLs: []), [mirror, gh])
        // 主链 + 备用链：主链镜像优先，随后主链，再备用链
        XCTAssertEqual(ShareDownloadChain.plan(primary: gh, altURLs: [cat]), [mirror, gh, cat])
        // 备用链已含镜像时去重
        XCTAssertEqual(ShareDownloadChain.plan(primary: gh, altURLs: [mirror]), [mirror, gh])
        // 普通主链无镜像
        XCTAssertEqual(ShareDownloadChain.plan(primary: cat, altURLs: []), [cat])

        let summary = ShareDownloadChain.failureSummary(attempts: [
            (url: mirror, reason: "服务异常（HTTP 503）"),
            (url: gh, reason: "文件校验失败：SHA-256 不匹配，已拒绝导入")
        ])
        XCTAssertTrue(summary.contains("全部 2 条下载链均失败"))
        XCTAssertTrue(summary.contains("cdn.jsdelivr.net"))
        XCTAssertTrue(summary.contains("raw.githubusercontent.com"))
        XCTAssertTrue(summary.contains("HTTP 503"))
        let single = ShareDownloadChain.failureSummary(attempts: [(url: cat, reason: "服务异常（HTTP 500）")])
        XCTAssertEqual(single, "下载失败：服务异常（HTTP 500）")
    }
}

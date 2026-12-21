import XCTest
@testable import MiOSFlasherCore

final class ThemeShareUploadTests: XCTestCase {
    func testShareRouteDefinitions() {
        // build35：litterbox（500/412）与 0x0.st（停服）已移除；catbox + filebin + uguu（短时效兜底）
        XCTAssertEqual(ShareRoute.autoOrder, [.catbox, .litterbox, .filebin, .uguu])
        XCTAssertEqual(ShareRoute.redundantPair, [.catbox, .litterbox])
        XCTAssertEqual(ShareRoute.allCases.count, 4)
        XCTAssertEqual(ShareRoute.catbox.endpointURL.absoluteString, "https://catbox.moe/user/api.php")
        XCTAssertEqual(ShareRoute.catbox.expectedHost, "files.catbox.moe")
        XCTAssertEqual(ShareRoute.filebin.expectedHost, "filebin.net")
        XCTAssertTrue(ShareRoute.catbox.isPermanent)
        XCTAssertFalse(ShareRoute.filebin.isPermanent)
        XCTAssertTrue(ShareRoute.filebin.expiryNote.contains("6 天"))
        XCTAssertTrue(ShareRoute.catbox.expiryNote.contains("永久"))
        XCTAssertEqual(ShareRoute.filebin.shortExpiryLabel, "6 天过期")

        XCTAssertEqual(ShareRoute.catbox.formFields, [ShareFormField(name: "reqtype", value: "fileupload")])
        XCTAssertTrue(ShareRoute.filebin.formFields.isEmpty)
        XCTAssertTrue(ShareRoute.uguu.formFields.isEmpty)
        XCTAssertEqual(ShareRoute.catbox.fileFieldName, "fileToUpload")
        XCTAssertEqual(ShareRoute.uguu.fileFieldName, "files[]")
        XCTAssertEqual(ShareRoute.uguu.endpointURL.absoluteString, "https://uguu.se/upload")
        XCTAssertTrue(ShareRoute.uguu.expiryNote.contains("3 小时"))
        XCTAssertTrue(ShareRoute.uguu.expiryNote.contains("未验证国内可达"))
        // 上传头与下载头分离：上传必须用浏览器兼容 UA（catbox/litterbox
        // 的 WAF 对非浏览器 UA 做 TLS 重置），下载用下载器 UA。
        let uploadHeaders = ThemeShareUploadPolicy.requestHeaders()
        XCTAssertTrue(uploadHeaders["User-Agent"]?.contains("Mozilla") == true)
        XCTAssertFalse(uploadHeaders["User-Agent"]?.contains("curl") == true)
        XCTAssertNotEqual(ThemeShareUploadPolicy.userAgent, ThemeShareDownloadPolicy.userAgent)
    }

    func testFilebinRequestConstruction() {
        let payload = Data([0x4E, 0x54, 0x4D, 0x31])
        let spec = ShareUploadRequestBuilder.spec(route: .filebin, fileName: "eva-549f2597.ntm", data: payload)
        XCTAssertEqual(spec.url.absoluteString, "https://filebin.net/miosflasher-eva-549f2597/eva-549f2597.ntm")
        XCTAssertEqual(spec.contentType, "application/octet-stream")
        XCTAssertEqual(spec.body, payload)
        XCTAssertEqual(FilebinUpload.binName(fileName: "eva-549f2597.ntm"), "miosflasher-eva-549f2597")
        XCTAssertEqual(FilebinUpload.directURL(fileName: "eva-549f2597.ntm").absoluteString,
                       "https://filebin.net/miosflasher-eva-549f2597/eva-549f2597.ntm")

        let cat = ShareUploadRequestBuilder.spec(route: .catbox, fileName: "eva-549f2597.ntm", data: payload)
        XCTAssertEqual(cat.url.absoluteString, "https://catbox.moe/user/api.php")
        XCTAssertTrue(cat.contentType.hasPrefix("multipart/form-data; boundary="))
        XCTAssertTrue(String(decoding: cat.body, as: UTF8.self).contains("name=\"fileToUpload\""))
    }

    func testFilebinResponseParsing() {
        let okJSON = "{\"bin\":{\"id\":\"miosflasher-eva-549f2597\"},\"file\":{\"filename\":\"eva-549f2597.ntm\",\"bytes\":4}}"
        XCTAssertEqual(FilebinUpload.parseResponse(statusCode: 201, body: okJSON,
                                                   fileName: "eva-549f2597.ntm", expectedBytes: 4),
                       .success(URL(string: "https://filebin.net/miosflasher-eva-549f2597/eva-549f2597.ntm")!))
        // 大小不一致硬拒绝
        guard case .failure(.invalidResponse) = FilebinUpload.parseResponse(statusCode: 201, body: okJSON,
                                                                             fileName: "eva-549f2597.ntm", expectedBytes: 5) else {
            return XCTFail("bytes mismatch must fail")
        }
        // 非 JSON / 错误状态
        guard case .failure(.invalidResponse) = FilebinUpload.parseResponse(statusCode: 200, body: "<html>error</html>",
                                                                             fileName: "eva-549f2597.ntm", expectedBytes: 4) else {
            return XCTFail("non-JSON must fail")
        }
        guard case .failure(.httpStatus(500)) = FilebinUpload.parseResponse(statusCode: 500, body: okJSON,
                                                                             fileName: "eva-549f2597.ntm", expectedBytes: 4) else {
            return XCTFail("500 must fail")
        }
        // 线路感知校验入口走 filebin 解析
        XCTAssertEqual(ShareUploadResponse.validate(route: .filebin, statusCode: 201, body: okJSON,
                                                    fileName: "eva-549f2597.ntm", expectedBytes: 4),
                       .success(URL(string: "https://filebin.net/miosflasher-eva-549f2597/eva-549f2597.ntm")!))
    }

    func testDownloadHostPolicy() {
        XCTAssertTrue(ShareDownloadHostPolicy.isKnownShareHost("files.catbox.moe"))
        XCTAssertTrue(ShareDownloadHostPolicy.isKnownShareHost("filebin.net"))
        XCTAssertTrue(ShareDownloadHostPolicy.isKnownShareHost("storage.filebin.net"))
        XCTAssertFalse(ShareDownloadHostPolicy.isKnownShareHost("evil.example"))
        XCTAssertTrue(ShareDownloadHostPolicy.isValidFilebinDirectURL(URL(string: "https://filebin.net/miosflasher-eva-549f2597/eva-549f2597.ntm")!))
        XCTAssertFalse(ShareDownloadHostPolicy.isValidFilebinDirectURL(URL(string: "http://filebin.net/a/b.ntm")!))
        XCTAssertFalse(ShareDownloadHostPolicy.isValidFilebinDirectURL(URL(string: "https://filebin.net/onlybin")!))
        XCTAssertFalse(ShareDownloadHostPolicy.isValidFilebinDirectURL(URL(string: "https://storage.filebin.net/a/b.ntm")!))
    }

    func testUploadErrorWordingWithRouteContext() {
        XCTAssertEqual(ShareUploadError.httpStatus(500).message(route: .catbox, willFallback: true),
                       "catbox 服务异常（HTTP 500），已自动切换下一线路")
        XCTAssertEqual(ShareUploadError.httpStatus(503).message(route: .filebin, willFallback: false),
                       "filebin 服务异常（HTTP 503）")
        XCTAssertEqual(ShareUploadError.httpStatus(500).message, "服务异常（HTTP 500）")
    }

    func testLegacyHistoryRouteDecodesTolerantly() throws {
        // build35 前的历史条目含 litterbox 线路（build39 已重新加入该线路）：
        // 整表不得丢失，线路正常解码；真正未知线路降级为 nil
        let legacy = """
        [{"id":"11111111-2222-3333-4444-555555555555","themeName":"旧主题","route":"litterbox","url":"https://litter.catbox.moe/old.ntm","sha256":null,"createdAt":0,"expiryNote":"litterbox 临时保存 · 72 小时后自动过期"}]
        """
        let entries = try JSONDecoder().decode([ShareHistoryEntry].self, from: Data(legacy.utf8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.route, .litterbox)
        let unknown = """
        [{"id":"11111111-2222-3333-4444-555555555555","themeName":"旧主题","route":"0x0","url":"https://0x0.st/old.ntm","sha256":null,"createdAt":0,"expiryNote":"旧线路"}]
        """
        let unknownEntries = try JSONDecoder().decode([ShareHistoryEntry].self, from: Data(unknown.utf8))
        XCTAssertEqual(unknownEntries.count, 1)
        XCTAssertNil(unknownEntries.first?.route)
        XCTAssertEqual(entries.first?.url, "https://litter.catbox.moe/old.ntm")
        XCTAssertEqual(entries.first?.expiryNote, "litterbox 临时保存 · 72 小时后自动过期")
    }

    func testMultipartBodyIncludesFieldsAndFile() {
        let payload = Data([0x4E, 0x54, 0x4D, 0x31])
        let boundary = "BOUNDARY123"
        let body = ShareMultipartBuilder.body(route: .catbox,
                                              fileName: "eva-549f2597.ntm",
                                              fileData: payload,
                                              boundary: boundary)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("--BOUNDARY123\r\n"))
        XCTAssertTrue(text.contains("name=\"reqtype\"\r\n\r\nfileupload\r\n"))
        XCTAssertTrue(text.contains("name=\"fileToUpload\"; filename=\"eva-549f2597.ntm\""))
        XCTAssertTrue(text.contains("Content-Type: application/octet-stream"))
        XCTAssertTrue(text.hasSuffix("\r\n--BOUNDARY123--\r\n"))
        XCTAssertTrue(body.range(of: payload) != nil)
        XCTAssertEqual(ShareMultipartBuilder.contentType(boundary: boundary), "multipart/form-data; boundary=BOUNDARY123")
    }

    func testMultipartSanitizesFileNameHeaderInjection() {
        XCTAssertEqual(ShareMultipartBuilder.sanitizeHeaderFileName("a\"b\r\nc.ntm"), "abc.ntm")
        XCTAssertEqual(ShareMultipartBuilder.sanitizeHeaderFileName("  "), "theme.ntm")
    }

    func testUploadResponseValidationAcceptsExpectedHosts() {
        XCTAssertEqual(ShareUploadResponse.validate(route: .catbox, statusCode: 200,
                                                     body: "https://files.catbox.moe/abc123.ntm\n"),
                       .success(URL(string: "https://files.catbox.moe/abc123.ntm")!))
    }

    func testUploadResponseRejectsHTMLAndErrorBodies() {
        let html = "<!DOCTYPE html><html><body>error</body></html>"
        guard case .failure(let error) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: html) else {
            return XCTFail("HTML body must fail")
        }
        if case .invalidResponse = error {} else { XCTFail("expected invalidResponse, got \(error)") }

        let plainError = "Error: file too large"
        guard case .failure(.invalidResponse) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: plainError) else {
            return XCTFail("plain error body must fail")
        }
        guard case .failure(.httpStatus(500)) = ShareUploadResponse.validate(route: .catbox, statusCode: 500, body: "https://files.catbox.moe/a.ntm") else {
            return XCTFail("non-200 must fail")
        }
        guard case .failure(.emptyBody) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: "   ") else {
            return XCTFail("empty must fail")
        }
        guard case .failure(.wrongHost(let expected, let actual)) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: "https://evil.example/a.ntm") else {
            return XCTFail("wrong host must fail")
        }
        XCTAssertEqual(expected, "files.catbox.moe")
        XCTAssertEqual(actual, "evil.example")
        guard case .failure(.insecureURL) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: "http://files.catbox.moe/a.ntm") else {
            return XCTFail("http must fail")
        }
        guard case .failure(.invalidResponse) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: "https://files.catbox.moe/") else {
            return XCTFail("empty path must fail")
        }
        guard case .failure(.invalidResponse) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: "https://files.catbox.moe/a.ntm extra") else {
            return XCTFail("multi-token body must fail")
        }
    }

    func testUploadFileNameBuilder() {
        let sha = "549F2597DDF945C2E908C7F545DD04BFB6306F0D23CEA222E88548C64B15FDFC"
        XCTAssertEqual(ThemeShareNaming.uploadFileName(slug: "eva_system01", sha256: sha),
                       "eva_system01-549f2597.ntm")
        XCTAssertEqual(ThemeShareNaming.uploadFileName(slug: "EVA 战术蜂窝", sha256: sha),
                       "eva-549f2597.ntm")
        XCTAssertEqual(ThemeShareNaming.uploadFileName(slug: nil, sha256: sha),
                       "theme-549f2597.ntm")
        XCTAssertEqual(ThemeShareNaming.uploadFileName(slug: "  --  ", sha256: sha),
                       "theme-549f2597.ntm")
        XCTAssertEqual(ThemeShareNaming.slug(from: "a/b:c.d e"), "a-b-c-d-e")
        XCTAssertLessThanOrEqual(ThemeShareNaming.slug(from: String(repeating: "a", count: 80)).count,
                                 ThemeShareNaming.maxSlugLength)
        XCTAssertEqual(ThemeShareNaming.uploadFileName(slug: "x", sha256: "ABCDEF12"),
                       "x-abcdef12.ntm")
    }


    func testUguuRequestConstruction() {
        let payload = Data([0x4E, 0x54, 0x4D, 0x31])
        let spec = ShareUploadRequestBuilder.spec(route: .uguu, fileName: "eva-549f2597.ntm", data: payload)
        XCTAssertEqual(spec.url.absoluteString, "https://uguu.se/upload")
        XCTAssertTrue(spec.contentType.hasPrefix("multipart/form-data; boundary="))
        let text = String(decoding: spec.body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"files[]\"; filename=\"eva-549f2597.ntm\""))
        XCTAssertTrue(spec.body.range(of: payload) != nil)
    }

    func testUguuResponseParsing() {
        let okJSON = "{\"success\":true,\"files\":[{\"name\":\"eva-549f2597.ntm\",\"url\":\"https://h.uguu.se/abcd1234.ntm\",\"size\":4}]}"
        XCTAssertEqual(UguuUpload.parseResponse(statusCode: 200, body: okJSON, expectedBytes: 4),
                       .success(URL(string: "https://h.uguu.se/abcd1234.ntm")!))
        // 大小不一致硬拒绝
        guard case .failure(.invalidResponse) = UguuUpload.parseResponse(statusCode: 200, body: okJSON, expectedBytes: 5) else {
            return XCTFail("uguu size mismatch must fail")
        }
        // 非 uguu 域名拒绝
        let evilJSON = "{\"success\":true,\"files\":[{\"url\":\"https://evil.example/a.ntm\",\"size\":4}]}"
        guard case .failure(.wrongHost) = UguuUpload.parseResponse(statusCode: 200, body: evilJSON, expectedBytes: 4) else {
            return XCTFail("uguu wrong host must fail")
        }
        // http 拒绝
        let httpJSON = "{\"success\":true,\"files\":[{\"url\":\"http://h.uguu.se/a.ntm\",\"size\":4}]}"
        guard case .failure(.insecureURL) = UguuUpload.parseResponse(statusCode: 200, body: httpJSON, expectedBytes: 4) else {
            return XCTFail("uguu http must fail")
        }
        // success=false / 错误状态
        guard case .failure(.invalidResponse) = UguuUpload.parseResponse(statusCode: 200, body: "{\"success\":false}", expectedBytes: 4) else {
            return XCTFail("uguu success=false must fail")
        }
        guard case .failure(.httpStatus(503)) = UguuUpload.parseResponse(statusCode: 503, body: okJSON, expectedBytes: 4) else {
            return XCTFail("uguu 503 must fail")
        }
        // 线路感知入口
        XCTAssertEqual(ShareUploadResponse.validate(route: .uguu, statusCode: 200, body: okJSON,
                                                    fileName: "eva-549f2597.ntm", expectedBytes: 4),
                       .success(URL(string: "https://h.uguu.se/abcd1234.ntm")!))
        XCTAssertTrue(UguuUpload.isUguuHost("h.uguu.se"))
        XCTAssertTrue(UguuUpload.isUguuHost("uguu.se"))
        XCTAssertFalse(UguuUpload.isUguuHost("notuguu.se"))
        XCTAssertFalse(UguuUpload.isUguuHost("uguu.se.evil.example"))
    }
}

final class ThemeShareHistoryTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "ThemeShareHistoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testEntryMakeStoresRouteExpiryAndDeepLink() {
        let url = URL(string: "https://litter.catbox.moe/abc.ntm")!
        let sha = String(repeating: "ab", count: 32)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let entry = ShareHistoryEntry.make(themeName: "EVA 战术蜂窝", route: .filebin, url: url, sha256: sha.uppercased(), at: date)
        XCTAssertEqual(entry.themeName, "EVA 战术蜂窝")
        XCTAssertEqual(entry.route, .filebin)
        XCTAssertEqual(entry.url, url.absoluteString)
        XCTAssertEqual(entry.sha256, sha)
        XCTAssertEqual(entry.createdAt, date)
        XCTAssertEqual(entry.expiryNote, ShareRoute.filebin.expiryNote)
        XCTAssertEqual(entry.routeLabel, "filebin")
        XCTAssertEqual(entry.shortSHA256, String(sha.prefix(12)))
        let link = entry.deepLink
        XCTAssertNotNil(link)
        let payload = try? ThemeShareLink.parsePayload(link ?? "").get()
        XCTAssertEqual(payload?.url, url)
        XCTAssertEqual(payload?.sha256, sha)
        XCTAssertEqual(payload?.name, "EVA 战术蜂窝")

        let pasted = ShareHistoryEntry.make(themeName: "X", route: nil,
                                            url: URL(string: "https://example.com/x.ntm")!,
                                            sha256: nil, at: date)
        XCTAssertNil(pasted.route)
        XCTAssertEqual(pasted.routeLabel, "粘贴直链")
        XCTAssertEqual(pasted.expiryNote, ShareHistoryEntry.directExpiryNote)
    }

    func testHistoryPersistsOrdersNewestFirstAndCapsAt50() {
        let defaults = makeDefaults()
        let store = ShareHistoryStore(defaults: defaults)
        let base = Date(timeIntervalSince1970: 1_000)
        for index in 0..<60 {
            let entry = ShareHistoryEntry.make(themeName: "Theme \(index)",
                                               route: .catbox,
                                               url: URL(string: "https://files.catbox.moe/\(index).ntm")!,
                                               sha256: String(format: "%064x", index),
                                               at: base.addingTimeInterval(Double(index)))
            store.add(entry)
        }
        let loaded = store.load()
        XCTAssertEqual(loaded.count, ShareHistoryStore.maxEntries)
        XCTAssertEqual(loaded.first?.themeName, "Theme 59")
        XCTAssertEqual(loaded.last?.themeName, "Theme 10")
        for (lhs, rhs) in zip(loaded, loaded.dropFirst()) {
            XCTAssertGreaterThanOrEqual(lhs.createdAt, rhs.createdAt)
        }
        // Persistence round-trip through a fresh store instance.
        let fresh = ShareHistoryStore(defaults: defaults)
        XCTAssertEqual(fresh.load(), loaded)
    }

    func testHistoryRemoveAndClear() {
        let defaults = makeDefaults()
        let store = ShareHistoryStore(defaults: defaults)
        let first = ShareHistoryEntry.make(themeName: "A", route: .catbox,
                                           url: URL(string: "https://files.catbox.moe/a.ntm")!,
                                           sha256: nil, at: Date(timeIntervalSince1970: 10))
        let second = ShareHistoryEntry.make(themeName: "B", route: .catbox,
                                            url: URL(string: "https://0x0.st/b.ntm")!,
                                            sha256: nil, at: Date(timeIntervalSince1970: 20))
        store.add(first)
        store.add(second)
        XCTAssertEqual(store.load().map(\.themeName), ["B", "A"])
        let afterRemove = store.remove(id: second.id)
        XCTAssertEqual(afterRemove.map(\.themeName), ["A"])
        store.clear()
        XCTAssertTrue(store.load().isEmpty)
    }


    func testHistoryAltURLsRoundTrip() throws {
        let defaults = makeDefaults()
        let store = ShareHistoryStore(defaults: defaults)
        let primary = URL(string: "https://files.catbox.moe/eva-1.ntm")!
        let alt = URL(string: "https://filebin.net/miosflasher-eva-1/eva-1.ntm")!
        let entry = ShareHistoryEntry.make(themeName: "EVA", route: .catbox, url: primary,
                                           altURLs: [alt], sha256: String(repeating: "b", count: 64))
        store.add(entry)
        let loaded = store.load()
        XCTAssertEqual(loaded.first?.altURLs, [alt.absoluteString])
        XCTAssertEqual(loaded.first?.altCount, 1)
        let link = try XCTUnwrap(loaded.first?.deepLink)
        guard case .success(let payload) = ThemeShareLink.parsePayload(link) else {
            return XCTFail("history deep link must parse")
        }
        XCTAssertEqual(payload.altURLs, [alt])
    }

    func testLitterboxRouteSpec() {
        let spec = ShareUploadRequestBuilder.spec(route: .litterbox, fileName: "theme-x.ntm", data: Data([0x4E, 0x54, 0x4D, 0x31]))
        XCTAssertEqual(spec.url.absoluteString, "https://litterbox.catbox.moe/resources/internals/api.php")
        XCTAssertTrue(spec.contentType.hasPrefix("multipart/form-data; boundary="))
        let body = String(decoding: spec.body, as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"reqtype\""))
        XCTAssertTrue(body.contains("name=\"time\""))
        XCTAssertTrue(body.contains("72h"))
        XCTAssertTrue(body.contains("name=\"fileToUpload\"; filename=\"theme-x.ntm\""))
        // 响应校验：litter.catbox.moe 直链通过，其他域名拒绝。
        XCTAssertEqual(ShareUploadResponse.validate(route: .litterbox, statusCode: 200, body: "https://litter.catbox.moe/abc123.ntm"),
                       .success(URL(string: "https://litter.catbox.moe/abc123.ntm")!))
        XCTAssertEqual(ShareUploadResponse.validate(route: .litterbox, statusCode: 200, body: "https://files.catbox.moe/abc123.ntm"),
                       .failure(.wrongHost(expected: "litter.catbox.moe", actual: "files.catbox.moe")))
        XCTAssertTrue(ShareDownloadHostPolicy.isKnownShareHost("litter.catbox.moe"))
    }

    func testMultipartBoundaryIsRandomPerUpload() {
        let data = Data([0x01, 0x02])
        let a = ShareUploadRequestBuilder.spec(route: .catbox, fileName: "x.ntm", data: data)
        let b = ShareUploadRequestBuilder.spec(route: .catbox, fileName: "x.ntm", data: data)
        XCTAssertNotEqual(a.contentType, b.contentType)
        XCTAssertTrue(a.contentType.contains("MiOSFlasherBoundary"))
    }

    func testFilebin507MessageAndRetryable() {
        let error = ShareUploadError.httpStatus(507)
        XCTAssertTrue(error.message(route: .filebin, willFallback: true).contains("服务端存储不足"))
        XCTAssertTrue(error.isRetryable)
        XCTAssertTrue(ShareUploadError.transport("TLS 连接被服务器重置").isRetryable)
        XCTAssertTrue(ShareUploadError.httpStatus(503).isRetryable)
        XCTAssertFalse(ShareUploadError.httpStatus(404).isRetryable)
        XCTAssertFalse(ShareUploadError.cancelled.isRetryable)
        XCTAssertFalse(ShareUploadError.wrongHost(expected: "a", actual: "b").isRetryable)
        XCTAssertEqual(ShareUploadRetryPolicy.maxAttempts, 2)
    }
}

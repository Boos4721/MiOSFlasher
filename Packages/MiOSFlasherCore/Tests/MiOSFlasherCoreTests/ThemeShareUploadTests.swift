import XCTest
@testable import MiOSFlasherCore

final class ThemeShareUploadTests: XCTestCase {
    func testShareRouteDefinitions() {
        XCTAssertEqual(ShareRoute.autoOrder, [.catbox, .litterbox, .zeroXZero])
        XCTAssertEqual(ShareRoute.catbox.endpointURL.absoluteString, "https://catbox.moe/user/api.php")
        XCTAssertEqual(ShareRoute.litterbox.endpointURL.absoluteString, "https://litterbox.catbox.moe/resources/internals/api.php")
        XCTAssertEqual(ShareRoute.zeroXZero.endpointURL.absoluteString, "https://0x0.st")
        XCTAssertEqual(ShareRoute.catbox.expectedHost, "files.catbox.moe")
        XCTAssertEqual(ShareRoute.litterbox.expectedHost, "litter.catbox.moe")
        XCTAssertEqual(ShareRoute.zeroXZero.expectedHost, "0x0.st")
        XCTAssertTrue(ShareRoute.catbox.isPermanent)
        XCTAssertFalse(ShareRoute.litterbox.isPermanent)
        XCTAssertFalse(ShareRoute.zeroXZero.isPermanent)
        XCTAssertTrue(ShareRoute.litterbox.expiryNote.contains("72"))
        XCTAssertTrue(ShareRoute.catbox.expiryNote.contains("永久"))
        XCTAssertTrue(ShareRoute.zeroXZero.expiryNote.contains("清理"))

        XCTAssertEqual(ShareRoute.catbox.formFields, [ShareFormField(name: "reqtype", value: "fileupload")])
        XCTAssertEqual(ShareRoute.litterbox.formFields, [
            ShareFormField(name: "reqtype", value: "fileupload"),
            ShareFormField(name: "time", value: "72h")
        ])
        XCTAssertTrue(ShareRoute.zeroXZero.formFields.isEmpty)
        XCTAssertEqual(ShareRoute.catbox.fileFieldName, "fileToUpload")
        XCTAssertEqual(ShareRoute.litterbox.fileFieldName, "fileToUpload")
        XCTAssertEqual(ShareRoute.zeroXZero.fileFieldName, "file")
        XCTAssertNil(ShareRoute.catbox.userAgent)
        XCTAssertNotNil(ShareRoute.zeroXZero.userAgent)
        XCTAssertTrue(ShareRoute.zeroXZero.userAgent?.contains("Mozilla/5.0") == true)
    }

    func testMultipartBodyIncludesFieldsAndFile() {
        let payload = Data([0x4E, 0x54, 0x4D, 0x31])
        let boundary = "BOUNDARY123"
        let litter = ShareMultipartBuilder.body(route: .litterbox,
                                                fileName: "eva-549f2597.ntm",
                                                fileData: payload,
                                                boundary: boundary)
        let text = String(decoding: litter, as: UTF8.self)
        XCTAssertTrue(text.contains("--BOUNDARY123\r\n"))
        XCTAssertTrue(text.contains("name=\"reqtype\"\r\n\r\nfileupload\r\n"))
        XCTAssertTrue(text.contains("name=\"time\"\r\n\r\n72h\r\n"))
        XCTAssertTrue(text.contains("name=\"fileToUpload\"; filename=\"eva-549f2597.ntm\""))
        XCTAssertTrue(text.contains("Content-Type: application/octet-stream"))
        XCTAssertTrue(text.hasSuffix("\r\n--BOUNDARY123--\r\n"))
        XCTAssertTrue(litter.range(of: payload) != nil)
        XCTAssertEqual(ShareMultipartBuilder.contentType(boundary: boundary), "multipart/form-data; boundary=BOUNDARY123")

        let zero = ShareMultipartBuilder.body(route: .zeroXZero,
                                              fileName: "x.ntm",
                                              fileData: payload,
                                              boundary: boundary)
        let zeroText = String(decoding: zero, as: UTF8.self)
        XCTAssertTrue(zeroText.contains("name=\"file\"; filename=\"x.ntm\""))
        XCTAssertFalse(zeroText.contains("reqtype"))
    }

    func testMultipartSanitizesFileNameHeaderInjection() {
        XCTAssertEqual(ShareMultipartBuilder.sanitizeHeaderFileName("a\"b\r\nc.ntm"), "abc.ntm")
        XCTAssertEqual(ShareMultipartBuilder.sanitizeHeaderFileName("  "), "theme.ntm")
    }

    func testUploadResponseValidationAcceptsExpectedHosts() {
        XCTAssertEqual(ShareUploadResponse.validate(route: .catbox, statusCode: 200,
                                                     body: "https://files.catbox.moe/abc123.ntm\n"),
                       .success(URL(string: "https://files.catbox.moe/abc123.ntm")!))
        XCTAssertEqual(ShareUploadResponse.validate(route: .litterbox, statusCode: 200,
                                                     body: "  https://litter.catbox.moe/xyz.ntm  "),
                       .success(URL(string: "https://litter.catbox.moe/xyz.ntm")!))
        XCTAssertEqual(ShareUploadResponse.validate(route: .zeroXZero, statusCode: 200,
                                                     body: "https://0x0.st/o.ntm"),
                       .success(URL(string: "https://0x0.st/o.ntm")!))
    }

    func testUploadResponseRejectsHTMLAndErrorBodies() {
        let html = "<!DOCTYPE html><html><body>error</body></html>"
        guard case .failure(let error) = ShareUploadResponse.validate(route: .catbox, statusCode: 200, body: html) else {
            return XCTFail("HTML body must fail")
        }
        if case .invalidResponse = error {} else { XCTFail("expected invalidResponse, got \(error)") }

        let plainError = "Error: file too large"
        guard case .failure(.invalidResponse) = ShareUploadResponse.validate(route: .litterbox, statusCode: 200, body: plainError) else {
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
        guard case .failure(.invalidResponse) = ShareUploadResponse.validate(route: .zeroXZero, statusCode: 200, body: "https://0x0.st/") else {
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
        let entry = ShareHistoryEntry.make(themeName: "EVA 战术蜂窝", route: .litterbox, url: url, sha256: sha.uppercased(), at: date)
        XCTAssertEqual(entry.themeName, "EVA 战术蜂窝")
        XCTAssertEqual(entry.route, .litterbox)
        XCTAssertEqual(entry.url, url.absoluteString)
        XCTAssertEqual(entry.sha256, sha)
        XCTAssertEqual(entry.createdAt, date)
        XCTAssertEqual(entry.expiryNote, ShareRoute.litterbox.expiryNote)
        XCTAssertEqual(entry.routeLabel, "litterbox")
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
        let second = ShareHistoryEntry.make(themeName: "B", route: .zeroXZero,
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
}

import XCTest
@testable import MiOSFlasherCore

/// build60 社区投稿：合并保留现有节点、社区索引容错解析、投稿校验 / slug 派生 / multipart / 响应解析。
final class ThemeMarketSubmissionTests: XCTestCase {
    private func repoEntry(id: String = "pure_minimal") -> ThemeMarketEntry {
        ThemeMarketEntry(id: id, name: "简约", author: "Boos4721",
                         description: "仓库主题", version: "1",
                         size: 100, sha256: String(repeating: "a", count: 64),
                         crc32: "0x1234abcd",
                         previewPath: "\(id)/preview.png",
                         downloadPath: "\(id)/\(id).ntm",
                         firmware: "1.6.5", license: "MIT")
    }

    private func communityJSON(themes: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["version": 1, "themes": themes])
    }

    func testMergeKeepsRepositoryNodesAndAppendsCommunity() throws {
        let repo = ThemeMarketIndex(version: 1, updatedAt: nil, themes: [repoEntry()])
        let communityData = communityJSON(themes: [[
            "id": "my_theme", "name": "我的主题", "author": "Tester",
            "description": "社区投稿", "version": "1.0", "size": 200,
            "sha256": String(repeating: "b", count: 64), "crc32": "0x00000001",
            "downloadUrl": "https://worker.example/market/my_theme/my_theme.ntm",
            "previewUrl": "https://worker.example/market/my_theme/preview.png",
            "altDownloadUrls": ["https://files.catbox.moe/my_theme.ntm",
                                "https://filebin.net/bin/my_theme.ntm"]
        ]])
        guard case .success(let community) = ThemeMarketIndexParser.parse(
            communityData, source: .community,
            baseURL: URL(string: "https://worker.example/market")) else {
            return XCTFail("社区索引必须可解析")
        }
        let merged = try XCTUnwrap(ThemeMarketIndexMerger.merge(
            repository: repo, community: community))
        XCTAssertEqual(merged.themes.map(\.id), ["pure_minimal", "my_theme"])
        XCTAssertEqual(merged.themes[0].downloadCandidates.count, 7)
        XCTAssertEqual(merged.themes[0].source, .repository)
        let entry = merged.themes[1]
        XCTAssertEqual(entry.source, .community)
        XCTAssertEqual(entry.source.badgeText, "社区投稿")
        XCTAssertEqual(entry.downloadCandidates.map(\.host),
                       ["worker.example", "files.catbox.moe", "filebin.net"])
    }

    func testMergeSameIDKeepsRepoEntryAndMergesCommunityChains() throws {
        let repo = ThemeMarketIndex(version: 1, updatedAt: nil, themes: [repoEntry()])
        let communityData = communityJSON(themes: [[
            "id": "pure_minimal", "name": "简约（社区镜像）",
            "download": "pure_minimal/pure_minimal.ntm",
            "preview": "pure_minimal/preview.png",
            "shareUrls": ["https://files.catbox.moe/pure_minimal.ntm"]
        ]])
        guard case .success(let community) = ThemeMarketIndexParser.parse(
            communityData, source: .community,
            baseURL: URL(string: "https://worker.example/market")) else {
            return XCTFail("社区索引必须可解析")
        }
        let merged = try XCTUnwrap(ThemeMarketIndexMerger.merge(
            repository: repo, community: community))
        XCTAssertEqual(merged.themes.count, 1)
        let entry = merged.themes[0]
        XCTAssertEqual(entry.source, .repository)
        XCTAssertEqual(entry.downloadCandidates.count, 9)
        XCTAssertTrue(entry.downloadCandidates.contains {
            $0.host == "worker.example"
        })
        XCTAssertTrue(entry.downloadCandidates.contains {
            $0.host == "files.catbox.moe"
        })
    }

    func testCommunityParserSkipsBadEntriesAndDefaults() {
        let data = communityJSON(themes: [
            ["id": "Bad ID", "name": "坏条目",
             "downloadUrl": "https://worker.example/x.ntm",
             "previewUrl": "https://worker.example/x.png"],
            ["id": "ok_theme", "name": "好主题",
             "download": "ok_theme/ok_theme.ntm",
             "preview": "ok_theme/preview.png"]
        ])
        guard case .success(let index) = ThemeMarketIndexParser.parse(
            data, source: .community,
            baseURL: URL(string: "https://worker.example/market")) else {
            return XCTFail("社区索引坏条目应跳过而非整表拒绝")
        }
        XCTAssertEqual(index.themes.map(\.id), ["ok_theme"])
        let entry = index.themes[0]
        XCTAssertEqual(entry.author, "社区作者")
        XCTAssertEqual(entry.size, 0)
        XCTAssertEqual(entry.sha256, "")
        XCTAssertEqual(entry.downloadURL.absoluteString,
                       "https://worker.example/market/ok_theme/ok_theme.ntm")
    }

    func testEndpointNormalization() {
        XCTAssertNil(CommunityMarketEndpoint.normalizedBaseURL(""))
        XCTAssertNil(CommunityMarketEndpoint.normalizedBaseURL("http://worker.example"))
        XCTAssertNil(CommunityMarketEndpoint.normalizedBaseURL("不是地址"))
        let base = CommunityMarketEndpoint.normalizedBaseURL("https://worker.example/")
        XCTAssertEqual(base?.absoluteString, "https://worker.example")
        XCTAssertEqual(CommunityMarketEndpoint.indexURL(base: base!).absoluteString,
                       "https://worker.example/market/index.json")
        XCTAssertEqual(CommunityMarketEndpoint.submitURL(base: base!).absoluteString,
                       "https://worker.example/market/submit")
        XCTAssertEqual(CommunityMarketEndpoint.defaultWorkerBaseURLString,
                       "https://market.kto.cc.cd")
    }

    func testSubmissionValidationAndSlug() {
        var submission = ThemeMarketSubmission(
            name: "主题", author: "Tester", description: "简介",
            slug: "my_theme", firmware: "1.6.5", originalDeclared: false)
        XCTAssertEqual(submission.validationMessage, "请先勾选原创声明")
        submission.originalDeclared = true
        XCTAssertNil(submission.validationMessage)
        submission.description = ""
        XCTAssertNil(submission.validationMessage) // 简介可忽略
        submission.slug = "Bad Slug"
        XCTAssertNotNil(submission.validationMessage)

        XCTAssertEqual(ThemeMarketSubmission.derivedSlug(
            packageSlug: "pure_minimal", fileName: "x.ntm"), "pure_minimal")
        XCTAssertEqual(ThemeMarketSubmission.derivedSlug(
            packageSlug: nil, fileName: "My Theme-2.ntm"), "my_theme_2")
        XCTAssertEqual(ThemeMarketSubmission.derivedSlug(
            packageSlug: "明日香", fileName: "明日香.ntm"), "community_theme")
        // 投稿 slug 上限收紧到包头 19：超长拒绝、派生截断 19。
        submission.slug = String(repeating: "a", count: 20)
        XCTAssertNotNil(submission.validationMessage)
        submission.slug = String(repeating: "a", count: 19)
        XCTAssertNil(submission.validationMessage)
        XCTAssertEqual(ThemeMarketSubmission.derivedSlug(
            packageSlug: nil, fileName: "EVA-normal-very-long-name.ntm"),
            "EVA-normal-very-lon")
        // 批量投稿同批 slug 去重（不分大小写）。
        XCTAssertEqual(ThemeMarketSubmission.duplicateSlugs(
            in: ["eva", "EVA", "duke", "duke", "solo"]), ["eva", "duke"])
        XCTAssertTrue(ThemeMarketSubmission.duplicateSlugs(in: ["a", "b"]).isEmpty)
    }

    /// 支持修改 slug：投稿副本改写包内 slug + 重算包头 CRC，大小/载荷不变，改写后仍通过完整校验。
    func testRewritingPackageSlug() throws {
        let payload = [UInt8](repeating: 0xAB, count: 64)
        let total = NtmPackage.headerSize + payload.count
        var data = [UInt8](repeating: 0, count: total)
        func put(_ bytes: [UInt8], at offset: Int) {
            for (index, byte) in bytes.enumerated() { data[offset + index] = byte }
        }
        put(LE.u32(Int(NtmPackage.magic)), at: 0)
        put(LE.u16(NtmPackage.headerSize), at: 4)
        put(LE.u16(NtmPackage.abiVersion), at: 6)
        put(LE.u32(total), at: 8)
        put(LE.u32(Int(CRC32.checksum(payload))), at: 12)
        put(LE.u16(NtmPackage.canvasWidth), at: 20)
        put(LE.u16(NtmPackage.canvasHeight), at: 22)
        put(Array("asuka_eva02".utf8), at: 28)
        put(Array("Asuka".utf8), at: 48)
        put(LE.u32(Int(CRC32.checksum(Array(data[0..<NtmPackage.headerSize])))), at: 16)
        put(payload, at: NtmPackage.headerSize)
        XCTAssertEqual(try NtmPackage.validate(data).slug, "asuka_eva02")

        let rewritten = try NtmPackage.rewritingSlug(data, to: "EVA-normal")
        XCTAssertEqual(rewritten.count, data.count)
        XCTAssertEqual(Array(rewritten[NtmPackage.headerSize...]), payload)
        XCTAssertEqual(try NtmPackage.validate(rewritten).slug, "EVA-normal")
        XCTAssertEqual(try NtmPackage.rewritingSlug(data, to: "asuka_eva02"), data)
        XCTAssertThrowsError(try NtmPackage.rewritingSlug(data, to: "Bad Slug"))
        XCTAssertThrowsError(try NtmPackage.rewritingSlug(
            data, to: String(repeating: "a", count: 20)))
        var broken = data
        broken[NtmPackage.headerSize] ^= 0xFF
        XCTAssertThrowsError(try NtmPackage.rewritingSlug(broken, to: "EVA-normal"))
    }

    func testMultipartBody() {
        let submission = ThemeMarketSubmission(
            name: "我的主题", author: "Tester", description: "简介",
            slug: "my_theme", originalDeclared: true)
        let body = ThemeMarketSubmissionMultipart.body(
            submission: submission, themeFileName: "my_theme.ntm",
            themeData: Data([0x4E, 0x54, 0x4D, 0x31]),
            previewData: Data([0x89, 0x50, 0x4E, 0x47]),
            sha256: String(repeating: "c", count: 64),
            ownerToken: "tok123", boundary: "BOUNDARY")
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"theme\"; filename=\"my_theme.ntm\""))
        XCTAssertTrue(text.contains("name=\"preview\"; filename=\"preview.png\""))
        XCTAssertTrue(text.contains("name=\"name\"\r\n\r\n我的主题"))
        XCTAssertTrue(text.contains("name=\"author\"\r\n\r\nTester"))
        XCTAssertTrue(text.contains("name=\"originalDeclaration\"\r\n\r\n1"))
        XCTAssertTrue(text.contains("name=\"ownerToken\"\r\n\r\ntok123"))
        XCTAssertTrue(text.hasSuffix("--BOUNDARY--\r\n"))
        XCTAssertEqual(ThemeMarketSubmissionMultipart.contentType(boundary: "B"),
                       "multipart/form-data; boundary=B")
    }

    func testResponseParsing() {
        let json = Data(#"{"ok":true,"created":true,"ownerToken":"tok123"}"#.utf8)
        let parsed = ThemeMarketSubmissionResponse.parse(json)
        XCTAssertNil(parsed.id)
        XCTAssertEqual(parsed.manageToken, "tok123")
        XCTAssertNil(ThemeMarketSubmissionResponse.parse(Data()).manageToken)
        // build61: ok 必须明确为 true；裸 token 别名不认。
        XCTAssertEqual(ThemeMarketSubmissionResponse.parse(
            Data(#"{"ok":true,"ownerToken":"t1"}"#.utf8)).ok, true)
        XCTAssertEqual(ThemeMarketSubmissionResponse.parse(
            Data(#"{"ok":false,"error":"x"}"#.utf8)).ok, false)
        XCTAssertNil(ThemeMarketSubmissionResponse.parse(
            Data("<html>challenge</html>".utf8)).ok)
        XCTAssertNil(ThemeMarketSubmissionResponse.parse(
            Data(#"{"ok":true,"token":"unrelated"}"#.utf8)).manageToken)
    }

    /// build61 回归：切换主题时名称/作者必须跟随新主题，不能残留上一个主题的（截图：选 ktm_990 仍显示明日香名）。
    func testSubmitPrefillRefreshesOnThemeSwitch() {
        let ktm = ThemeMarketEntry(
            id: "ktm_990", name: "ktm_990_v1.0.2", author: "douyin哈哈哈哈哈",
            description: "KTM", version: "1.0.2", size: 100,
            sha256: String(repeating: "a", count: 64), crc32: "0x1234abcd",
            previewPath: "ktm_990/preview.png",
            downloadPath: "ktm_990/ktm_990_v1.0.2-perf-anim.ntm",
            firmware: "1.6.5", license: "MIT")
        let bySlug = ThemeMarketSubmitPrefill.resolve(
            selectedDisplayName: "ktm_990_v1.0.2", selectedSlug: "ktm_990",
            selectedFileName: "ktm_990_v1.0.2-perf-anim.ntm",
            marketEntries: [ktm], rememberedAuthor: "热心群众")
        XCTAssertEqual(bySlug.name, "ktm_990_v1.0.2")
        XCTAssertEqual(bySlug.author, "douyin哈哈哈哈哈")
        XCTAssertEqual(bySlug.description, "KTM")
        XCTAssertEqual(bySlug.version, "1.0.2")
        let byFile = ThemeMarketSubmitPrefill.resolve(
            selectedDisplayName: "包内标题", selectedSlug: "other_slug",
            selectedFileName: "ktm_990_v1.0.2-perf-anim.ntm",
            marketEntries: [ktm], rememberedAuthor: "热心群众")
        XCTAssertEqual(byFile.name, "包内标题")
        XCTAssertEqual(byFile.author, "热心群众")
        let noSlug = ThemeMarketSubmitPrefill.resolve(
            selectedDisplayName: "包内标题", selectedSlug: nil,
            selectedFileName: "ktm_990_v1.0.2-perf-anim.ntm",
            marketEntries: [ktm], rememberedAuthor: "热心群众")
        XCTAssertEqual(noSlug.author, "douyin哈哈哈哈哈")
        // 无市场匹配：名称取包内标题，作者回落上次署名，绝不沿用上一个主题的作者。
        let own = ThemeMarketSubmitPrefill.resolve(
            selectedDisplayName: "明日香 · 二号机", selectedSlug: "asuka_eva02",
            selectedFileName: "asuka.ntm",
            marketEntries: [ktm], rememberedAuthor: "Boos4721")
        XCTAssertEqual(own.name, "明日香 · 二号机")
        XCTAssertEqual(own.author, "Boos4721")
        XCTAssertEqual(own.description, "")
        XCTAssertEqual(own.version, "1.0")
        let blank = ThemeMarketSubmitPrefill.resolve(
            selectedDisplayName: "新主题", selectedSlug: nil,
            selectedFileName: "new.ntm",
            marketEntries: [], rememberedAuthor: "")
        XCTAssertEqual(blank.name, "新主题")
        XCTAssertEqual(blank.author, "")
    }
}

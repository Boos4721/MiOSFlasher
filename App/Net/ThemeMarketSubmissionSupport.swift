import Foundation
import Security
import MiOSFlasherCore

/// 社区投稿（build60）App 侧配置：Worker 基地址与ownerToken的本机保存。
/// - 基地址：优先本机手动填写（UserDefaults），否则用 Core 常量
///   `CommunityMarketEndpoint.defaultWorkerBaseURLString`
///   （待后端部署后填正式地址，见该常量注释）。
/// - ownerToken：存钥匙串（与配对密钥同级保护），投稿时带
///   `X-Owner-Token` 头；后端响应返回新令牌时自动更新保存。
enum CommunityMarketConfig {
    private static let baseURLKey = "themeMarket.communityWorkerBaseURL"

    static var storedBaseURLString: String {
        get { UserDefaults.standard.string(forKey: baseURLKey) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: baseURLKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: baseURLKey)
            }
        }
    }

    /// 当前生效的 Worker 基地址列表（build70 热配置）：手动填写
    /// 地址优先，其后是服务端下发域名 + 内置种子兜底，依次切换。
    static func baseURLs(config: RemoteAppConfig) -> [URL] {
        var urls: [URL] = []
        if let manual = CommunityMarketEndpoint.normalizedBaseURL(storedBaseURLString) {
            urls.append(manual)
        }
        for url in config.marketBaseURLs
        where !urls.contains(where: { $0.absoluteString == url.absoluteString }) {
            urls.append(url)
        }
        return urls
    }

    static var baseURL: URL? { baseURLs(config: RemoteConfigStore.cached()).first }

    static var isConfigured: Bool { baseURL != nil }
}

/// ownerToken钥匙串存储：按 slug 分条保存（build61）。
/// build60 全局只存一条，投第二个主题会覆盖第一个的令牌，
/// 之后更新第一个主题必然 409。旧单条令牌（manage-token）
/// 不知道属于哪个 slug，读取时作兜底，投稿成功后迁移到
/// 对应 slug 名下。
enum CommunityMarketTokenStore {
    private static let service = "com.mios.flasher.market"
    private static let legacyAccount = "manage-token"

    private static func account(slug: String) -> String {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? legacyAccount : "manage-token.\(trimmed)"
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func load(account: String) -> String {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else { return "" }
        return token
    }

    /// 该 slug 的令牌；没有时回落旧单条令牌（build60 投稿的）。
    static func load(slug: String = "") -> String {
        let own = load(account: account(slug: slug))
        if !own.isEmpty { return own }
        return slug.isEmpty ? "" : load(account: legacyAccount)
    }

    @discardableResult
    static func save(_ token: String, slug: String = "") -> Bool {
        let query = baseQuery(account: account(slug: slug))
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(trimmed.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
extension AppModel {
    /// 一键投稿：multipart POST 到 Worker `/market/submit`
    /// （.ntm + 模拟器渲染预览图 + 名称/作者/简介等字段）。
    /// 成功后保存后端返回的ownerToken（如有）并刷新市场列表，
    /// 新投稿合并进列表带「社区投稿」角标；仓库条目与现有
    /// 分享/下载节点不受影响。
    func submitCommunityTheme(submission: ThemeMarketSubmission,
                              themeFileName: String,
                              themeData: Data,
                              previewData: Data) async -> Result<String, FailureMessage> {
        let bases = CommunityMarketConfig.baseURLs(config: remoteConfig)
        guard !bases.isEmpty else {
            return .failure(FailureMessage(
                message: "投稿服务地址尚未配置：请在投稿页「高级设置」填写 Worker 地址后重试。"))
        }
        guard remoteConfig.market.submitEnabled else {
            return .failure(FailureMessage(message: "社区投稿暂时关闭，请稍后再试。"))
        }
        if let message = submission.validationMessage {
            return .failure(FailureMessage(message: message))
        }
        // 用户改了 slug：上传副本同步改写包内 slug 并重算包头
        // CRC，服务端「slug 须与包内一致」校验原样通过；本地
        // 原文件不动。sha256/大小都按改写后的包算。
        let uploadData: Data
        let uploadFileName: String
        do {
            let rewritten = try NtmPackage.rewritingSlug(
                [UInt8](themeData), to: submission.slug)
            uploadData = Data(rewritten)
            uploadFileName = rewritten == [UInt8](themeData)
                ? themeFileName : "\(submission.slug).ntm"
        } catch {
            return .failure(FailureMessage(
                message: "改写包内 slug 失败：\(error.localizedDescription)"))
        }
        let sha256 = ThemeShareDigest.sha256Hex(of: [UInt8](uploadData))
        let boundary = "MiOSFlasher-\(UUID().uuidString)"
        let token = CommunityMarketTokenStore.load(slug: submission.slug)
        let body = ThemeMarketSubmissionMultipart.body(
            submission: submission, themeFileName: uploadFileName,
            themeData: uploadData, previewData: previewData,
            sha256: sha256, ownerToken: token, boundary: boundary)
        // build70：域名依次切换——只有传输层失败（连不上）才换下一个
        // 域名重试，服务端已明确回复（成功/拒绝）不重试防重复投稿。
        var lastTransportError: Error?
        for base in bases {
        var request = URLRequest(url: CommunityMarketEndpoint.submitURL(base: base))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(ThemeMarketSubmissionMultipart.contentType(boundary: boundary),
                         forHTTPHeaderField: "Content-Type")
        request.setValue(ThemeShareDownloadPolicy.userAgent,
                         forHTTPHeaderField: "User-Agent")
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Owner-Token")
            // 同一令牌也作管理员令牌发送（build61）：填管理员令牌
            // 时可绕过保留 slug/限频，普通 ownerToken 不受影响。
            request.setValue(token, forHTTPHeaderField: "X-Admin-Token")
        }
        request.httpBody = body
        log("主题市场投稿：\(submission.name)（\(uploadData.count) B · slug \(submission.slug)）→ \(base.host ?? "")")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let parsed = ThemeMarketSubmissionResponse.parse(data)
            // 只认 Worker 明确的 ok:true（build61）：200 挑战页/
            // 代理页不是投稿成功，不能报假成功。
            guard (200..<300).contains(status), parsed.ok == true else {
                let reason = parsed.message ?? "HTTP \(status)（响应不是投稿服务的确认）"
                log("[ERR] 主题市场投稿失败: \(reason)")
                return .failure(FailureMessage(message: "投稿失败：\(reason)"))
            }
            var tokenSaved = true
            if let newToken = parsed.manageToken {
                tokenSaved = CommunityMarketTokenStore.save(newToken, slug: submission.slug)
                log(tokenSaved
                    ? "主题市场投稿：ownerToken 已保存到本机钥匙串"
                    : "[ERR] 主题市场投稿：ownerToken 写钥匙串失败")
            }
            if parsed.manageToken == nil, !token.isEmpty {
                CommunityMarketTokenStore.save(token, slug: submission.slug)
            }
            let statusText = parsed.status.map { "（状态：\($0)）" } ?? ""
            // KV 最终一致：索引全网可见最长约 60 秒，不立刻断言已上架。
            let message = "已提交，稍后出现在市场\(statusText)"
                + (parsed.manageToken == nil ? ""
                   : tokenSaved
                     ? "。ownerToken 已存入本机钥匙串（只返回一次，请勿丢失）"
                     : "。警告：ownerToken 写钥匙串失败，请在高级设置里手动保存：\(parsed.manageToken ?? "")")
            log("主题市场投稿成功: \(submission.name)\(statusText)")
            marketNotice = message
            refreshThemeMarketIndex(force: true)
            return .success(message)
        } catch {
            lastTransportError = error
            log("[WARN] 主题市场投稿域名 \(base.host ?? "") 连不上，切换下一个: \(error.localizedDescription)")
            continue
        }
        }
        let reason = lastTransportError?.localizedDescription ?? "无可用域名"
        log("[ERR] 主题市场投稿失败: \(reason)")
        return .failure(FailureMessage(message: "投稿失败：\(reason)"))
    }
}

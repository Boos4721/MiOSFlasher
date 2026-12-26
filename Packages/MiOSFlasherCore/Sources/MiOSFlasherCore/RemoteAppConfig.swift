import Foundation

/// 热更新配置（build70）：启动弹窗文案、主题市场域名列表、投稿开关
/// 与市场横幅都从服务端 `GET {market}/config.json` 拉取，改配置不用
/// 发新 IPA。App 内置种子域名（kto 为主）只负责第一次找到服务端；
/// 之后以服务端下发的 endpoints 为准并缓存，离线用上次缓存，
/// 无缓存用内置默认值（公告文案与旧版一致，不软化）。
public struct RemoteAppConfig: Equatable, Sendable {
    public struct Announcement: Equatable, Sendable {
        public var id: String
        public var enabled: Bool
        public var title: String
        public var message: String
        public var buttonTitle: String
        /// true = 每次启动都弹；false = 同一 id 只弹一次。
        public var showEveryLaunch: Bool
    }

    public struct Market: Equatable, Sendable {
        /// 市场 Worker 基地址列表（https），第一个为主域名，
        /// 其余依次自动切换。
        public var endpoints: [String]
        public var submitEnabled: Bool
        /// 市场页横幅，空 = 不显示。
        public var notice: String
    }

    public var announcement: Announcement
    public var market: Market
    public var updatedAt: String?

    public static let `default` = RemoteAppConfig(
        announcement: Announcement(
            id: "anti-resale", enabled: true,
            title: AntiResaleNotice.title, message: AntiResaleNotice.body,
            buttonTitle: "知道了", showEveryLaunch: true),
        market: Market(
            endpoints: CommunityMarketEndpoint.seedBaseURLStrings,
            submitEnabled: true, notice: ""),
        updatedAt: nil)

    /// 生效的市场基地址（已规范化去重）；配置里全不合法时回种子。
    public var marketBaseURLs: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for raw in market.endpoints + CommunityMarketEndpoint.seedBaseURLStrings {
            guard let url = CommunityMarketEndpoint.normalizedBaseURL(raw),
                  seen.insert(url.absoluteString).inserted else { continue }
            urls.append(url)
        }
        return urls
    }

    /// 解析服务端 config.json（`{ok, config:{...}}` 或裸 config 对象）。
    /// 字段缺失/不合法逐项回退默认值；整体不是 JSON 对象返回 nil。
    public static func parse(_ data: Data) -> RemoteAppConfig? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else { return nil }
        let raw = (root["config"] as? [String: Any]) ?? root
        var config = RemoteAppConfig.default
        if let a = raw["announcement"] as? [String: Any] {
            if let v = clean(a["id"], max: 64) { config.announcement.id = v }
            if let v = a["enabled"] as? Bool { config.announcement.enabled = v }
            if let v = clean(a["title"], max: 64) { config.announcement.title = v }
            if let v = clean(a["message"], max: 500) { config.announcement.message = v }
            if let v = clean(a["buttonTitle"], max: 16) { config.announcement.buttonTitle = v }
            if let v = a["showEveryLaunch"] as? Bool { config.announcement.showEveryLaunch = v }
        }
        if let m = raw["market"] as? [String: Any] {
            if let list = m["endpoints"] as? [Any] {
                let valid = list.compactMap { $0 as? String }
                    .filter { CommunityMarketEndpoint.normalizedBaseURL($0) != nil }
                if !valid.isEmpty { config.market.endpoints = Array(valid.prefix(8)) }
            }
            if let v = m["submitEnabled"] as? Bool { config.market.submitEnabled = v }
            if let v = m["notice"] as? String {
                config.market.notice = String(
                    v.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            }
        }
        config.updatedAt = raw["updatedAt"] as? String
        return config
    }

    private static func clean(_ value: Any?, max: Int) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(max))
    }

    /// 缓存序列化（UserDefaults 存 Data）。
    public func cacheData() -> Data? {
        let object: [String: Any] = [
            "config": [
                "schemaVersion": 1,
                "announcement": [
                    "id": announcement.id, "enabled": announcement.enabled,
                    "title": announcement.title, "message": announcement.message,
                    "buttonTitle": announcement.buttonTitle,
                    "showEveryLaunch": announcement.showEveryLaunch,
                ],
                "market": [
                    "endpoints": market.endpoints,
                    "submitEnabled": market.submitEnabled,
                    "notice": market.notice,
                ],
                "updatedAt": updatedAt ?? NSNull(),
            ],
        ]
        return try? JSONSerialization.data(withJSONObject: object)
    }
}

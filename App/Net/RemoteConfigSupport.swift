import Foundation
import MiOSFlasherCore

/// 热更新配置（build70）：启动弹窗、市场域名、投稿开关、市场横幅
/// 从服务端 /config.json 拉取并缓存。改文案/换域名在管理页保存即
/// 生效（App 下次启动拉到），不用发新 IPA。拉取按当前生效域名
/// 列表依次尝试（手动填写地址优先），短超时，失败静默用缓存/默认。
enum RemoteConfigStore {
    private static let cacheKey = "remoteConfig.cache.v1"
    private static let shownAnnouncementKey = "remoteConfig.shownAnnouncementID"

    static func cached() -> RemoteAppConfig {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let config = RemoteAppConfig.parse(data) {
            return config
        }
        return .default
    }

    static func save(_ config: RemoteAppConfig) {
        if let data = config.cacheData() {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    static var shownAnnouncementID: String? {
        get { UserDefaults.standard.string(forKey: shownAnnouncementKey) }
        set { UserDefaults.standard.set(newValue, forKey: shownAnnouncementKey) }
    }
}

@MainActor
extension AppModel {
    /// 启动时拉热配置（每次启动，静默失败）。拉到后更新弹窗文案与
    /// 市场域名；已打开的市场列表下次刷新自动走新域名。
    func refreshRemoteConfig() {
        let bases = CommunityMarketConfig.baseURLs(config: remoteConfig)
        Task { @MainActor in
            for base in bases {
                var request = URLRequest(url: CommunityMarketEndpoint.configURL(base: base))
                request.timeoutInterval = 6
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue(ThemeShareDownloadPolicy.userAgent,
                                 forHTTPHeaderField: "User-Agent")
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let config = RemoteAppConfig.parse(data) else { continue }
                remoteConfig = config
                RemoteConfigStore.save(config)
                log("热配置已更新（\(base.host ?? "") · 市场域名 \(config.market.endpoints.count) 个"
                    + (config.updatedAt.map { " · \($0)" } ?? "") + "）")
                return
            }
            log("[WARN] 热配置拉取失败，继续用缓存/默认配置")
        }
    }

    /// 启动弹窗是否应显示（读缓存配置，同步判定；拉取在后台更新文案）。
    var shouldShowAnnouncement: Bool {
        let announcement = remoteConfig.announcement
        guard announcement.enabled else { return false }
        if announcement.showEveryLaunch { return true }
        return RemoteConfigStore.shownAnnouncementID != announcement.id
    }

    func markAnnouncementShown() {
        RemoteConfigStore.shownAnnouncementID = remoteConfig.announcement.id
    }
}

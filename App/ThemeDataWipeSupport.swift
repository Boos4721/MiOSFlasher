import Foundation
import MiOSFlasherCore

/// 刷机「不保留主题数据」（build81）：刷前最后一步经 16869 删除 /data/mios/*.ntm。
/// 复用文件管理器已验证通道：makeThemeClient（UDP 优先、TCP 兜底）+
/// FS_LIST(49) 列清单、FS_DELETE(50) 逐个删除，终局复查清单核对。
/// 断连时关旧通道、重开新通道复查（ThemeDataWipeRunner 负责判定与逐个报出）。

private final class ThemeDataWipeChannel {
    private let host: String
    private let makeClient: (String) throws -> MthClient
    private var client: MthClient?

    init(host: String, makeClient: @escaping (String) throws -> MthClient) {
        self.host = host
        self.makeClient = makeClient
    }

    private func currentClient() throws -> MthClient {
        if let client { return client }
        let fresh = try makeClient(host)
        client = fresh
        return fresh
    }

    func list() throws -> [MthClient.FsEntry] {
        try currentClient().fsList(path: ThemeDataWipePolicy.directory)
    }

    func delete(_ path: String) throws -> Int {
        // allowSystemDanger 永远 false：只删 /data/mios 普通路径，不带系统删除令牌。
        try currentClient().fsDelete(path: path, allowSystemDanger: false)
    }

    func reconnect() throws {
        client?.close()
        client = nil
        // 给热点/车机服务一点恢复时间再重开通道，避免连环撞超时。
        Thread.sleep(forTimeInterval: 0.8)
        client = try makeClient(host)
    }

    func close() {
        client?.close()
        client = nil
    }
}

extension AppModel {

    /// 同步执行删除（调用方须在 detached 任务里跑）；结果逐个核对，失败不假报成功。
    nonisolated func wipeThemeDataBeforeFlash(host: String) -> ThemeDataWipeOutcome {
        let channel = ThemeDataWipeChannel(host: host) { [weak self] host in
            guard let self else { throw NinebotError.transport("会话已结束，无法连接车机删除主题数据") }
            return try self.makeThemeClient(host: host)
        }
        defer { channel.close() }
        log("[主题数据] 已勾选「不保留主题数据」，刷写前删除 \(host) 的 /data/mios/*.ntm（只删 .ntm）...")
        let outcome = ThemeDataWipeRunner.run(
            list: channel.list,
            delete: channel.delete,
            reconnect: channel.reconnect,
            maxReconnects: 3,
            log: { [weak self] message in self?.log(message) })
        if outcome.succeeded {
            log("[主题数据] \(outcome.summary)")
        } else {
            log("[ERR] \(outcome.summary)")
        }
        return outcome
    }
}

import Foundation
import NetworkExtension
import UIKit

/// 一键加入车机 Wi-Fi 热点。
///
/// iOS 没有公开 API 能直接切换 Wi-Fi，唯一的公开途径是 `NEHotspotConfigurationManager`，
/// 它要求**最终安装包的签名**里带 `com.apple.developer.networking.HotspotConfiguration`
/// entitlement。本 App 的包由使用者自行重签，entitlement 未必存在，所以这里做了兜底：
/// 自动加入失败时把密码复制到剪贴板，并尝试直接打开系统「无线局域网」设置页。
enum HotspotJoiner {

    struct Outcome {
        let joined: Bool
        let message: String
    }

    /// joined == true 表示手机已经在车机热点上（含“本来就已连接”的情况）。
    /// 回调保证在主线程。
    static func join(ssid: String, password: String, completion: @escaping (Outcome) -> Void) {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            completion(Outcome(joined: false, message: "还没有车机 SSID，请先点「通过蓝牙读取车机 Wi-Fi 参数」"))
            return
        }

        let config = NEHotspotConfiguration(ssid: name, passphrase: password, isWEP: false)
        // joinOnce = false：把热点记进系统已知网络，切到后台也不掉线，刷机期间更稳。
        config.joinOnce = false

        NEHotspotConfigurationManager.shared.apply(config) { error in
            DispatchQueue.main.async {
                guard let error = error else {
                    completion(Outcome(joined: true, message: "已加入车机热点 \(name)，可点「测试连通」确认"))
                    return
                }
                if isAlreadyAssociated(error) {
                    completion(Outcome(joined: true, message: "手机已在车机热点 \(name) 上"))
                    return
                }
                fallback(ssid: name, password: password, reason: describe(error), completion: completion)
            }
        }
    }

    // NEHotspotConfigurationErrorDomain 的错误码（避免直接引用枚举 case，兼容各 SDK 版本）。
    private static func isAlreadyAssociated(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NEHotspotConfigurationErrorDomain && ns.code == 13
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        guard ns.domain == NEHotspotConfigurationErrorDomain else { return ns.localizedDescription }
        switch ns.code {
        case 0: return "配置无效"
        case 1: return "SSID 不合法"
        case 2: return "WPA 密码不合法"
        case 3: return "WEP 密码不合法"
        case 7: return "你在系统弹窗里点了「取消」"
        case 8: return "系统内部错误，多半是安装包签名里没有 HotspotConfiguration 权限"
        case 9: return "上一个加入请求还没完成"
        case 10: return "系统配置冲突"
        case 12: return "设备不支持保持连接"
        case 14: return "App 不在前台"
        default: return ns.localizedDescription
        }
    }

    private static func fallback(ssid: String, password: String, reason: String,
                                 completion: @escaping (Outcome) -> Void) {
        if !password.isEmpty {
            UIPasteboard.general.string = password
        }
        openWifiSettings()
        let tail = password.isEmpty ? "该热点无密码，直接选中即可。" : "密码已复制到剪贴板，粘贴即可。"
        completion(Outcome(joined: false,
                           message: "系统没能自动加入（\(reason)）。已尝试打开「设置 → 无线局域网」，请选中 \(ssid)，\(tail)"))
    }

    private static func openWifiSettings() {
        // App-Prefs 是私有 scheme，能直达无线局域网页；打不开时退回 App 自己的设置页。
        guard let prefs = URL(string: "App-Prefs:root=WIFI") else { return }
        UIApplication.shared.open(prefs, options: [:]) { success in
            if !success, let app = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(app, options: [:], completionHandler: nil)
            }
        }
    }
}

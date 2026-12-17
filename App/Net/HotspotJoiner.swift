import Foundation
import NetworkExtension
import Network
import UIKit

/// 一键加入车机 Wi-Fi 热点，并**实测**是否真的连上。
///
/// iOS 没有公开 API 能直接切换 Wi-Fi，唯一的公开途径是 `NEHotspotConfigurationManager`，
/// 它要求**最终安装包的签名**里带 `com.apple.developer.networking.HotspotConfiguration`
/// entitlement。本 App 的包由使用者自行重签，entitlement 未必存在，所以做了兜底。
///
/// 重要坑：`apply` 返回「已在这个网络上」(错误码 13) **不等于手机真的连上了**——
/// iOS 只要在已知网络列表里见过这个 SSID 就会直接返回 13，什么都不做。
/// 所以这里 13 之后必须用 TCP 实测，不通就删掉旧配置重新申请，强制真正加入。
enum HotspotJoiner {

    struct Outcome {
        let joined: Bool
        let message: String
    }

    enum ProbeResult {
        case reachable
        case unreachable(String)
    }

    /// joined == true 表示手机确实在车机热点上（TCP 实测可达）。
    /// 回调保证在主线程。
    static func join(ssid: String, password: String, host: String, port: Int,
                     completion: @escaping (Outcome) -> Void) {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            completion(Outcome(joined: false, message: "还没有车机 SSID，请先点「通过蓝牙读取车机 Wi-Fi 参数」"))
            return
        }

        apply(ssid: name, password: password) { error in
            DispatchQueue.main.async {
                guard let error = error else {
                    // 系统接受了加入请求，但真正连上要等几秒，实测一下。
                    probe(host: host, port: port, timeout: 3.0) { result in
                        switch result {
                        case .reachable:
                            completion(Outcome(joined: true, message: "已加入车机热点 \(name)，\(host):\(port) 可达"))
                        case .unreachable(let reason):
                            completion(Outcome(joined: false,
                                               message: "系统已接受加入 \(name)，但 \(host):\(port) 暂不可达（\(reason)）。稍等几秒再点「测试连通」；若一直不通，请到「设置 → 无线局域网」确认已连接该 SSID。"))
                        }
                    }
                    return
                }

                if isAlreadyAssociated(error) {
                    // 13：可能真连着，也可能只是“记得这个 SSID”。先实测。
                    probe(host: host, port: port, timeout: 2.0) { result in
                        switch result {
                        case .reachable:
                            completion(Outcome(joined: true, message: "手机已在车机热点上（\(host):\(port) 可达）"))
                        case .unreachable(let reason):
                            reapply(ssid: name, password: password, host: host, port: port,
                                    reason: reason, completion: completion)
                        }
                    }
                    return
                }

                fallback(ssid: name, password: password, reason: describe(error), completion: completion)
            }
        }
    }

    /// 删掉系统里记住的旧配置后重新申请，强制 iOS 真正去连接这个热点。
    private static func reapply(ssid: String, password: String, host: String, port: Int,
                                reason: String, completion: @escaping (Outcome) -> Void) {
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
        apply(ssid: ssid, password: password) { error in
            DispatchQueue.main.async {
                guard let error = error else {
                    probe(host: host, port: port, timeout: 3.0) { result in
                        switch result {
                        case .reachable:
                            completion(Outcome(joined: true, message: "已重新加入车机热点 \(ssid)，\(host):\(port) 可达"))
                        case .unreachable(let why):
                            completion(Outcome(joined: false,
                                               message: "已重新申请加入 \(ssid)，但 \(host):\(port) 仍不可达（\(why)）。请到「设置 → 无线局域网」手动连接该 SSID。"))
                        }
                    }
                    return
                }
                if isAlreadyAssociated(error) {
                    completion(Outcome(joined: false,
                                       message: "系统仍认为已在 \(ssid) 上，但 \(host):\(port) 不可达（\(reason)）。请到「设置 → 无线局域网」手动连接该 SSID。"))
                    return
                }
                fallback(ssid: ssid, password: password, reason: describe(error), completion: completion)
            }
        }
    }

    private static func apply(ssid: String, password: String, completion: @escaping (Error?) -> Void) {
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        // joinOnce = false：把热点记进系统已知网络，切到后台也不掉线，刷机期间更稳。
        config.joinOnce = false
        NEHotspotConfigurationManager.shared.apply(config, completionHandler: completion)
    }

    /// 用 TCP 实测车机 OTA 端口是否可达（强制走 Wi-Fi 接口）。
    private static func probe(host: String, port: Int, timeout: TimeInterval,
                              completion: @escaping (ProbeResult) -> Void) {
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        guard !trimmedHost.isEmpty, let p = NWEndpoint.Port(rawValue: UInt16(truncatingIfNeeded: port)) else {
            completion(.unreachable("车机地址无效"))
            return
        }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        let connection = NWConnection(to: .hostPort(host: NWEndpoint.Host(trimmedHost), port: p),
                                      using: parameters)
        var finished = false
        var waitingReason: String?
        let finish: (ProbeResult) -> Void = { result in
            if finished { return }
            finished = true
            connection.cancel()
            DispatchQueue.main.async { completion(result) }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                finish(.reachable)
            case .failed(let error):
                finish(.unreachable(describeNW(error)))
            case .waiting(let error):
                waitingReason = describeNW(error)
            default:
                break
            }
        }
        connection.start(queue: DispatchQueue(label: "mios.hotspot.probe"))
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if let waitingReason = waitingReason {
                finish(.unreachable("等待 Wi-Fi 接口：\(waitingReason)"))
            } else {
                finish(.unreachable("超时无应答"))
            }
        }
    }

    private static func describeNW(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .EHOSTUNREACH: return "无路由到主机：手机多半没真正连上这个 Wi-Fi，或「设置 → 本 App → 本地网络」被关"
            case .ENETUNREACH, .ENETDOWN: return "网络不可达：手机没有可用的 Wi-Fi 链路"
            case .ECONNREFUSED: return "连接被拒绝：车机该端口没有在监听"
            case .ETIMEDOUT: return "连接超时：车机没有应答"
            default: return "POSIX \(code.rawValue)"
            }
        case .dns(let code):
            return "DNS \(code)"
        case .tls(let status):
            return "TLS \(status)"
        @unknown default:
            return error.localizedDescription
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

    static func openWifiSettings() {
        // App-Prefs 是私有 scheme，能直达无线局域网页；打不开时退回 App 自己的设置页。
        guard let prefs = URL(string: "App-Prefs:root=WIFI") else { return }
        UIApplication.shared.open(prefs, options: [:]) { success in
            if !success { openAppSettings() }
        }
    }

    /// 打开本 App 的系统设置页（「本地网络」权限开关在这里）。
    static func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
}

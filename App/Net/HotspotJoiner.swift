import Foundation
import NetworkExtension
import UIKit
import MiOSFlasherCore

/// 一键加入车机 Wi-Fi 热点，并**实测**是否真的连上。
final class HotspotJoiner: @unchecked Sendable {

    struct Outcome {
        let joined: Bool
        let message: String
        let classification: HotspotJoinClassification
        let address: String?
    }

    struct FallbackInfo {
        let ssid: String
        let passwordCopied: Bool
        let classification: HotspotJoinClassification
        let reason: String
        let manualPolling: Bool
        let timeout: TimeInterval
    }

    enum ProbeResult {
        case reachable
        case unreachable(String)
    }

    private enum LinkResult {
        case connected(address: String, message: String)
        case noWifi(message: String, classification: HotspotJoinClassification)
        case portUnreachable(address: String?, message: String)
    }

    /// 每次 join 实例自己的进度回调（主线程），避免全局可变状态在多次/多实例间串台。
    var onProgress: ((String) -> Void)?
    /// 轮询到同网段 Wi-Fi 地址时回调（主线程），用于把状态推进到「已连接/验证中」。
    var onAssociated: ((String) -> Void)?
    /// 自动加入失败、进入手动兜底时回调（主线程）；密码已复制到剪贴板。
    var onFallback: ((FallbackInfo) -> Void)?

    private var pollTask: Task<Void, Never>?
    private var cancelled = false

    /// 取消正在进行的轮询（系统 `apply` 无法取消，回调到达后会被忽略）。
    func cancel() {
        cancelled = true
        pollTask?.cancel()
        pollTask = nil
    }

    /// joined == true 表示手机确实在车机热点上（TCP 实测可达）。
    func join(ssid: String, password: String, host: String, port: Int,
              completion: @escaping (Outcome) -> Void) {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            completion(Outcome(joined: false,
                               message: "还没有车机 SSID，请先点「通过蓝牙读取车机 Wi-Fi 参数」",
                               classification: .noWifiAddress,
                               address: nil))
            return
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        guard HotspotAutoJoinPolicy.isValidIPv4(trimmedHost) else {
            completion(Outcome(joined: false,
                               message: "车机 IP「\(trimmedHost.isEmpty ? "(空)" : trimmedHost)」无效，请先读取车机 Wi-Fi 参数或填写正确的 IPv4 地址",
                               classification: .other("车机 IP 无效"),
                               address: nil))
            return
        }
        guard port > 0 && port <= 65535 else {
            completion(Outcome(joined: false,
                               message: "车机端口 \(port) 无效，请先读取车机 Wi-Fi 参数",
                               classification: .other("车机端口无效"),
                               address: nil))
            return
        }
        emit("已向系统申请加入 \(name)（若弹窗请点「加入」）")

        HotspotJoiner.apply(ssid: name, password: password) { [weak self] error in
            guard let self, !self.cancelled else { return }
            guard let error = error else {
                self.emit("系统已接受加入请求，正在等待 Wi-Fi 关联与地址分配...")
                self.startPolling(ssid: name, host: trimmedHost, port: port, timeout: 25) { result in
                    self.handleInitialResult(result, ssid: name, password: password,
                                             host: trimmedHost, port: port, completion: completion)
                }
                return
            }

            if HotspotJoiner.isAlreadyAssociated(error) {
                self.emit("系统提示已记录该热点，正在确认 Wi-Fi 地址和 OTA 端口...")
                self.startPolling(ssid: name, host: trimmedHost, port: port, timeout: 6) { result in
                    switch result {
                    case .connected:
                        self.handleInitialResult(result, ssid: name, password: password,
                                                 host: trimmedHost, port: port, completion: completion)
                    case .portUnreachable, .noWifi:
                        if case .noWifi = result {
                            self.emit("Wi-Fi 尚无车机网段地址，删除旧记录后重新申请...")
                            self.reapply(ssid: name, password: password, host: trimmedHost, port: port,
                                         completion: completion)
                        } else {
                            self.handleInitialResult(result, ssid: name, password: password,
                                                     host: trimmedHost, port: port, completion: completion)
                        }
                    }
                }
                return
            }

            let ns = error as NSError
            let classification = HotspotJoinClassifier.classifyApply(domain: ns.domain,
                                                                    code: ns.code,
                                                                    message: ns.localizedDescription)
            let reason: String
            if classification == .timeout {
                reason = "系统 \(Int(HotspotJoiner.applyTimeout)) 秒内未返回加入结果（若系统弹窗出现请点「加入」）"
            } else {
                reason = HotspotJoiner.describe(error)
            }
            self.enterFallback(ssid: name, password: password, host: trimmedHost, port: port,
                               classification: classification, reason: reason, completion: completion)
        }
    }

    /// 删掉系统里记住的旧配置后重新申请，强制 iOS 真正去连接这个热点。
    private func reapply(ssid: String, password: String, host: String, port: Int,
                         completion: @escaping (Outcome) -> Void) {
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
        HotspotJoiner.apply(ssid: ssid, password: password) { [weak self] error in
            guard let self, !self.cancelled else { return }
            guard let error = error else {
                self.emit("已重新申请加入，正在等待 Wi-Fi 关联与地址分配...")
                self.startPolling(ssid: ssid, host: host, port: port, timeout: 25) { result in
                    self.handleInitialResult(result, ssid: ssid, password: password,
                                             host: host, port: port, completion: completion)
                }
                return
            }
            if HotspotJoiner.isAlreadyAssociated(error) {
                let wifiAddr = NetworkInfo.wifiIPv4Address()
                let classification = HotspotJoinClassifier.classifyTimeout(wifiAddress: wifiAddr, host: host)
                self.enterFallback(ssid: ssid, password: password, host: host, port: port,
                                   classification: classification,
                                   reason: "系统仍认为已在 \(ssid) 上，但 Wi-Fi 没起来",
                                   completion: completion)
                return
            }
            let ns = error as NSError
            let classification = HotspotJoinClassifier.classifyApply(domain: ns.domain,
                                                                    code: ns.code,
                                                                    message: ns.localizedDescription)
            let reason = classification == .timeout
                ? "系统 \(Int(HotspotJoiner.applyTimeout)) 秒内未返回重新加入结果"
                : HotspotJoiner.describe(error)
            self.enterFallback(ssid: ssid, password: password, host: host, port: port,
                               classification: classification, reason: reason, completion: completion)
        }
    }

    private func handleInitialResult(_ result: LinkResult, ssid: String, password: String,
                                     host: String, port: Int,
                                     completion: @escaping (Outcome) -> Void) {
        switch result {
        case .connected(let address, let message):
            completion(Outcome(joined: true, message: message, classification: .applied, address: address))
        case .portUnreachable(_, let message):
            enterFallback(ssid: ssid, password: password, host: host, port: port,
                          classification: .portUnreachable, reason: message, completion: completion)
        case .noWifi(let message, let classification):
            enterFallback(ssid: ssid, password: password, host: host, port: port,
                          classification: classification, reason: message, completion: completion)
        }
    }

    /// 自动加入失败后的统一兜底：复制密码 → 通知 App 展示 SSID/密码/打开设置按钮 →有界轮询检测用户手动连接，连上后继续验证 TCP 并完成流程。
    private func enterFallback(ssid: String, password: String, host: String, port: Int,
                               classification: HotspotJoinClassification, reason: String,
                               completion: @escaping (Outcome) -> Void) {
        guard !cancelled else { return }
        let copied = !password.isEmpty
        if copied {
            UIPasteboard.general.string = password
        }
        let tail = copied ? "密码已复制到剪贴板。" : "该热点无密码。"
        emit("自动加入未成功（\(reason)）。\(tail)已显示 SSID/密码与「打开 Wi-Fi 设置」按钮，正在等待手动连接（最多 \(Int(HotspotAutoJoinPolicy.fallbackPollTimeout)) 秒）...")
        let info = FallbackInfo(ssid: ssid,
                                passwordCopied: copied,
                                classification: classification,
                                reason: reason,
                                manualPolling: true,
                                timeout: HotspotAutoJoinPolicy.fallbackPollTimeout)
        completeOnMain { [weak self] in
            self?.onFallback?(info)
        }
        startManualPolling(ssid: ssid, host: host, port: port,
                           timeout: HotspotAutoJoinPolicy.fallbackPollTimeout,
                           fallbackClassification: classification) { [weak self] result in
            guard let self, !self.cancelled else { return }
            switch result {
            case .connected(let address, let message):
                completion(Outcome(joined: true, message: message, classification: .applied, address: address))
            case .portUnreachable(let address, let message):
                completion(Outcome(joined: false, message: message,
                                   classification: .portUnreachable, address: address))
            case .noWifi(let message, let classification):
                completion(Outcome(joined: false, message: message,
                                   classification: classification, address: nil))
            }
        }
    }

    /// 异步、可取消地轮询 Wi-Fi 接口是否拿到地址（关联 + DHCP 完成的标志），再用 BSD Socket 实测 TCP。
    private func startPolling(ssid: String, host: String, port: Int, timeout: TimeInterval,
                              completion: @escaping (LinkResult) -> Void) {
        pollTask?.cancel()
        let interval = UInt64(1_000_000_000)
        pollTask = Task { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(timeout)
            var attempt = 0
            while !Task.isCancelled && Date() < deadline {
                attempt += 1
                let wifiAddr = NetworkInfo.wifiIPv4Address()
                let sameSubnet = wifiAddr.map { HotspotJoinClassifier.sameSubnet($0, host) } ?? false
                if let addr = wifiAddr, sameSubnet {
                    self.emit("Wi-Fi 已关联，手机地址 \(addr)，正在用 BSD Socket 实测 \(host):\(port)...")
                    self.completeOnMain { [weak self] in self?.onAssociated?(addr) }
                    let result = await self.probeAsync(host: host, port: port, timeout: 4.0)
                    if Task.isCancelled { return }
                    switch result {
                    case .reachable:
                        self.completeOnMain { [weak self] in
                            self?.pollTask = nil
                            completion(.connected(address: addr,
                                                  message: "已加入车机热点 \(ssid)，手机地址 \(addr)，BSD TCP \(host):\(port) 可达"))
                        }
                    case .unreachable(let reason):
                        self.completeOnMain { [weak self] in
                            self?.pollTask = nil
                            completion(.portUnreachable(address: addr,
                                                        message: "Wi-Fi 已连接（\(addr)），但 BSD TCP \(host):\(port) 不可达：\(reason)。无需重新加入热点；若显示端口拒绝，说明车机 OTA 服务未监听，请重新上电仪表。"))
                        }
                    }
                    return
                }
                if attempt % 3 == 0 {
                    let detail = wifiAddr.map { "Wi-Fi 地址 \($0)，与车机 \(host) 不同网段" } ?? "Wi-Fi 还没有地址（未关联或 DHCP 未完成）"
                    self.emit("等待中（\(attempt) 秒）：\(detail)")
                }
                do {
                    try await Task.sleep(nanoseconds: interval)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            let wifiAddr = NetworkInfo.wifiIPv4Address()
            let detail = wifiAddr.map { "当前 Wi-Fi 地址是 \($0)，与车机 \(host) 不在同一网段" } ?? "Wi-Fi 始终没有地址"
            let waitSeconds = Int(timeout.rounded(.up))
            let classification = HotspotJoinClassifier.classifyTimeout(wifiAddress: wifiAddr, host: host)
            self.completeOnMain { [weak self] in
                self?.pollTask = nil
                completion(.noWifi(
                    message: "等待 \(waitSeconds) 秒后仍未连上 \(ssid)：\(detail)。请到「设置 → 无线局域网」手动选择该 SSID（密码已可复制），并确认「设置 → 本 App → 本地网络」已允许。",
                    classification: classification))
            }
        }
    }

    /// fallback 状态下的有界轮询：持续检测手动连接，发现同网段地址后验证 TCP；在 deadline 内成功则回调 connected，否则回调失败分类。
    private func startManualPolling(ssid: String, host: String, port: Int, timeout: TimeInterval,
                                    fallbackClassification: HotspotJoinClassification,
                                    completion: @escaping (LinkResult) -> Void) {
        pollTask?.cancel()
        let interval = UInt64(1_000_000_000)
        pollTask = Task { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(timeout)
            var attempt = 0
            var associatedAddress: String?
            var lastPortError: String?
            while !Task.isCancelled && Date() < deadline {
                attempt += 1
                let wifiAddr = NetworkInfo.wifiIPv4Address()
                let sameSubnet = wifiAddr.map { HotspotJoinClassifier.sameSubnet($0, host) } ?? false
                if let addr = wifiAddr, sameSubnet {
                    if associatedAddress != addr {
                        associatedAddress = addr
                        self.emit("检测到手动连接：Wi-Fi 地址 \(addr)，正在验证 TCP \(host):\(port)...")
                        self.completeOnMain { [weak self] in self?.onAssociated?(addr) }
                    }
                    let result = await self.probeAsync(host: host, port: port, timeout: 4.0)
                    if Task.isCancelled { return }
                    switch result {
                    case .reachable:
                        self.completeOnMain { [weak self] in
                            self?.pollTask = nil
                            completion(.connected(address: addr,
                                                  message: "已检测到手动加入车机热点 \(ssid)，手机地址 \(addr)，BSD TCP \(host):\(port) 可达"))
                        }
                        return
                    case .unreachable(let reason):
                        lastPortError = reason
                        if attempt % 3 == 0 {
                            self.emit("已连接车机 Wi-Fi（\(addr)），但 TCP \(host):\(port) 暂不可达，继续等待...")
                        }
                    }
                } else if attempt % 5 == 0 {
                    let detail = wifiAddr.map { "当前 Wi-Fi 地址 \($0)，与车机 \(host) 不同网段" } ?? "尚未检测到车机 Wi-Fi 地址"
                    self.emit("等待手动连接（\(attempt) 秒）：\(detail)")
                }
                do {
                    try await Task.sleep(nanoseconds: interval)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            let wifiAddr = NetworkInfo.wifiIPv4Address()
            let waitSeconds = Int(timeout.rounded(.up))
            let classification: HotspotJoinClassification
            let message: String
            if let addr = associatedAddress, let error = lastPortError {
                classification = .portUnreachable
                message = "等待 \(waitSeconds) 秒后已连接 \(ssid)（\(addr)），但 TCP \(host):\(port) 仍不可达：\(error)。若端口拒绝，请重新上电仪表后再试。"
            } else {
                classification = HotspotJoinClassifier.classifyTimeout(wifiAddress: wifiAddr, host: host)
                let detail = wifiAddr.map { "当前 Wi-Fi 地址是 \($0)，与车机 \(host) 不在同一网段" } ?? "Wi-Fi 始终没有地址"
                message = "等待 \(waitSeconds) 秒仍未检测到手动加入 \(ssid)：\(detail)（初始原因：\(HotspotJoiner.classificationLabel(fallbackClassification))）。可重试「加入热点」或点「打开 Wi-Fi 设置」手动连接。"
            }
            self.completeOnMain { [weak self] in
                self?.pollTask = nil
                completion(.noWifi(message: message, classification: classification))
            }
        }
    }

    private static func classificationLabel(_ value: HotspotJoinClassification) -> String {
        switch value {
        case .applied: return "已加入"
        case .entitlementUnavailable: return "缺少热点配置权限"
        case .timeout: return "等待超时"
        case .wrongSubnet: return "Wi-Fi 不同网段"
        case .userDenied: return "用户取消"
        case .noWifiAddress: return "无 Wi-Fi 地址"
        case .portUnreachable: return "TCP 端口不可达"
        case .other(let reason): return reason
        }
    }

    private func emit(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled else { return }
            self.onProgress?(message)
        }
    }

    private func completeOnMain(_ body: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled else { return }
            body()
        }
    }

    private func probeAsync(host: String, port: Int, timeout: TimeInterval) async -> ProbeResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let started = Date()
                let channel = NWChannel(host: host, port: UInt16(port))
                do {
                    try channel.open(timeout: timeout)
                    channel.close()
                    let rtt = Int(Date().timeIntervalSince(started) * 1000)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.cancelled else { return }
                        self.onProgress?("BSD TCP 连接成功，耗时 \(rtt) ms")
                    }
                    continuation.resume(returning: .reachable)
                } catch {
                    channel.close()
                    continuation.resume(returning: .unreachable(FriendlyError.message(for: error, context: "验证车机 Wi-Fi 通道")))
                }
            }
        }
    }

    private static let applyTimeoutDomain = HotspotJoinClassifier.timeoutErrorDomain
    fileprivate static let applyTimeout: TimeInterval = 30

    private static func apply(ssid: String, password: String, completion: @escaping (Error?) -> Void) {
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        config.joinOnce = false
        let once = ApplyOnce()
        let finish: (Error?) -> Void = { error in
            guard once.claim() else { return }
            DispatchQueue.main.async { completion(error) }
        }
        NEHotspotConfigurationManager.shared.apply(config, completionHandler: finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + applyTimeout) {
            finish(NSError(domain: applyTimeoutDomain,
                           code: 1,
                           userInfo: [NSLocalizedDescriptionKey: "系统 \(Int(applyTimeout)) 秒内未返回加入结果"]))
        }
    }

    private final class ApplyOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false

        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if finished { return false }
            finished = true
            return true
        }
    }

    private static func isAlreadyAssociated(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == HotspotJoinClassifier.hotspotErrorDomain && ns.code == 13
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        guard ns.domain == HotspotJoinClassifier.hotspotErrorDomain else {
            return FriendlyError.message(for: error, context: "加入车机热点")
        }
        switch ns.code {
        case 0: return "热点配置无效：请重新读取车机 Wi-Fi 参数后再加入"
        case 1: return "车机热点名称不合法：请重新读取 Wi-Fi 参数，或在系统 Wi-Fi 设置里手动连接"
        case 2: return "车机热点密码不合法：请重新读取 Wi-Fi 参数后再加入"
        case 3: return "车机热点密码不合法：请重新读取 Wi-Fi 参数后再加入"
        case 7: return "你在系统弹窗里点了「取消」：重新点「加入热点」，弹窗出现时点「加入」"
        case 8: return "系统拒绝自动加入热点，多半是安装包签名里没有热点权限：请用 adhoc-hotspot 版并自行签名，或在系统 Wi-Fi 设置里手动连接车机热点"
        case 9: return "上一个加入请求还没完成：等几秒再重试"
        case 10: return "系统热点配置冲突：在系统 Wi-Fi 设置里忘记该热点后重试"
        case 12: return "这台设备不支持保持热点连接：请在系统 Wi-Fi 设置里手动连接"
        case 14: return "App 不在前台：回到 App 后再点「加入热点」"
        default: return FriendlyError.message(for: error, context: "加入车机热点")
        }
    }

    static func openWifiSettings() {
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

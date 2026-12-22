import Foundation

/// Outcome classification for hotspot auto-join attempts, shared by the
/// NetworkExtension joiner and the app status machine.
public enum HotspotJoinClassification: Equatable, Sendable {
    case applied
    case entitlementUnavailable
    case timeout
    case wrongSubnet
    case userDenied
    case noWifiAddress
    case portUnreachable
    case other(String)

    public var isSuccess: Bool { self == .applied }
}

public enum HotspotJoinClassifier {
    public static let hotspotErrorDomain = "NEHotspotConfigurationErrorDomain"
    public static let timeoutErrorDomain = "MiOSFlasher.HotspotTimeout"

    public static func sameSubnet(_ a: String, _ b: String) -> Bool {
        let pa = a.split(separator: "."), pb = b.split(separator: ".")
        guard pa.count == 4, pb.count == 4 else { return false }
        return pa[0...2] == pb[0...2]
    }

    /// Classify the error returned by `NEHotspotConfigurationManager.apply`.
    /// Callers pass nil errors as `.applied` directly.
    public static func classifyApply(domain: String, code: Int, message: String) -> HotspotJoinClassification {
        let lower = message.lowercased()
        if domain == timeoutErrorDomain { return .timeout }
        if domain == hotspotErrorDomain {
            switch code {
            case 7: return .userDenied
            case 8: return .entitlementUnavailable
            case 13: return .applied
            case 12: return .other("设备不支持热点配置")
            default:
                if lower.contains("entitlement") || lower.contains("not entitled") || message.contains("HotspotConfiguration") {
                    return .entitlementUnavailable
                }
                return .other(message.isEmpty ? "系统错误 \(code)" : message)
            }
        }
        if message.contains("秒内未返回加入结果") || lower.contains("timeout") || lower.contains("timed out") {
            return .timeout
        }
        if lower.contains("entitlement") || lower.contains("not entitled") || message.contains("HotspotConfiguration") {
            return .entitlementUnavailable
        }
        return .other(message.isEmpty ? "未知错误" : message)
    }

    /// Classify a link polling sample. nil means "still waiting" (no Wi-Fi address yet,
    /// or same-subnet address whose TCP probe has not succeeded yet).
    public static func classifyLink(wifiAddress: String?,
                                    host: String,
                                    reachable: Bool) -> HotspotJoinClassification? {
        if reachable { return .applied }
        guard let address = wifiAddress?.trimmingCharacters(in: .whitespaces), !address.isEmpty else {
            return nil
        }
        return sameSubnet(address, host) ? nil : .wrongSubnet
    }

    public static func classifyTimeout(wifiAddress: String?,
                                       host: String,
                                       portUnreachable: Bool = false) -> HotspotJoinClassification {
        if portUnreachable { return .portUnreachable }
        if let address = wifiAddress?.trimmingCharacters(in: .whitespaces),
           !address.isEmpty,
           !sameSubnet(address, host) {
            return .wrongSubnet
        }
        return .timeout
    }
}

public enum HotspotAutoJoinPolicy {
    /// Bounded fallback polling window used after an automatic join failure to
    /// detect a manual connection in Settings.
    public static let fallbackPollTimeout: TimeInterval = 45

    public static func isValidIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let value = Int(part), value >= 0, value <= 255 else { return false }
            return true
        }
    }

    public static func shouldAutoJoin(enabled: Bool, ssid: String, host: String, port: Int) -> Bool {
        guard enabled else { return false }
        guard !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard isValidIPv4(host.trimmingCharacters(in: .whitespaces)) else { return false }
        return port > 0 && port <= 65535
    }
}

/// UserDefaults persistence for the 「读取后自动连接热点」 toggle. Default ON.
public struct HotspotAutoJoinStore {
    public static let autoJoinKey = "mios.autoJoinHotspotAfterRead"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var autoJoinEnabled: Bool {
        get {
            if defaults.object(forKey: Self.autoJoinKey) == nil { return true }
            return defaults.bool(forKey: Self.autoJoinKey)
        }
        nonmutating set { defaults.set(newValue, forKey: Self.autoJoinKey) }
    }
}

/// 扫描→自动连接→自动认证之后，是否自动继续「读 Wi-Fi 参数→连热点」。
/// 流水线/刷后核对有自己的阶段机，不抢占；每轮认证只自动触发一次，失败不循环重试。
public enum ScanAutoHotspotPolicy {
    public static func shouldAutoReadWifiAfterAuth(autoJoinEnabled: Bool,
                                                   pipelineRunning: Bool,
                                                   pendingPostFlashVerify: Bool,
                                                   alreadyAttempted: Bool,
                                                   hotspotStage: HotspotAutoJoinStage) -> Bool {
        guard autoJoinEnabled, !pipelineRunning, !pendingPostFlashVerify, !alreadyAttempted else {
            return false
        }
        return hotspotStage == .idle
    }

    /// 临时配对成功后是否自动继续「读 Wi-Fi 参数→加入热点」。
    /// 配对是用户刚明确完成的操作，不受「每轮认证只触发一次」限制，
    /// 热点处于已读参数/失败/等待手动时也重新自动走一遍；
    /// 正在连接/验证/已就绪则不重复触发。流水线/刷后核对期间仍不抢占。
    public static func shouldAutoReadWifiAfterPairing(autoJoinEnabled: Bool,
                                                      pipelineRunning: Bool,
                                                      pendingPostFlashVerify: Bool,
                                                      hotspotStage: HotspotAutoJoinStage) -> Bool {
        guard autoJoinEnabled, !pipelineRunning, !pendingPostFlashVerify else {
            return false
        }
        switch hotspotStage {
        case .idle, .parametersRead, .fallback, .failed:
            return true
        case .connecting, .verifying, .ready:
            return false
        }
    }
}

public enum HotspotAutoJoinStage: Equatable, Sendable {
    case idle
    case parametersRead
    case connecting
    case verifying
    case ready
    case fallback
    case failed
}

/// Pure status machine for Wi-Fi read → hotspot join → reachability verification.
/// UI text and network side effects stay in the app layer.
public struct HotspotAutoJoinMachine: Equatable, Sendable {
    public private(set) var stage: HotspotAutoJoinStage = .idle
    public private(set) var failure: HotspotJoinClassification?
    public private(set) var manualPollingActive = false

    public init() {}

    public var showsFallbackGuidance: Bool {
        stage == .fallback || stage == .failed
    }

    public mutating func reset() {
        stage = .idle
        failure = nil
        manualPollingActive = false
    }

    /// Marks parameters as read; returns true when the caller should start
    /// the automatic join immediately (no redundant confirmation).
    @discardableResult
    public mutating func parametersRead(autoJoinEnabled: Bool) -> Bool {
        stage = .parametersRead
        failure = nil
        manualPollingActive = false
        return autoJoinEnabled
    }

    public mutating func beginConnecting() {
        stage = .connecting
        failure = nil
        manualPollingActive = false
    }

    public mutating func beginVerifying() {
        guard stage != .ready else { return }
        stage = .verifying
        failure = nil
    }

    public mutating func reachable() {
        stage = .ready
        failure = nil
        manualPollingActive = false
    }

    public mutating func enterFallback(_ classification: HotspotJoinClassification) {
        stage = .fallback
        failure = classification
        manualPollingActive = true
    }

    public mutating func manualConnectionDetected() {
        guard stage == .fallback || stage == .failed else { return }
        stage = .verifying
        manualPollingActive = true
    }

    public mutating func manualPollingTimedOut(_ classification: HotspotJoinClassification) {
        stage = .failed
        failure = classification
        manualPollingActive = false
    }
}

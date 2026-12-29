import Foundation

/// 两种配对方式（build78 新增手动入口，协议沿用现有实现）：
/// - `temporaryPairing`：临时配对。随机 32B secret 走 0x5C，60 秒内按车把键确认，
///   成功后前 16B 存入本机钥匙串。换新密钥，需要人在车旁。
/// - `savedKeyLogin`：使用本机密钥登录。车辆已保存密钥且本机钥匙串有对应 16B 密钥时，
///   用已存密钥 establish 后走 0x5D 认证；不按车把键、不换密钥。
/// 方式划分参考 huajiaoshu520/NinebotDebug-iOS（MIT）的两种配对入口，代码为本项目自有实现。
public enum PairingMethod: String, CaseIterable, Equatable, Sendable {
    case savedKeyLogin
    case temporaryPairing

    public var title: String {
        switch self {
        case .savedKeyLogin: return "使用本机密钥登录"
        case .temporaryPairing: return "临时配对"
        }
    }

    /// 分段选择器里的短标题。
    public var shortTitle: String {
        switch self {
        case .savedKeyLogin: return "本机密钥登录"
        case .temporaryPairing: return "临时配对"
        }
    }
}

/// 本机密钥登录失败后的回退导向。
public struct SavedKeyLoginFailureGuidance: Equatable, Sendable {
    /// 失败后应导向的方式（始终为临时配对：换新密钥重新建立信任）。
    public let fallbackMethod: PairingMethod
    /// 是否应删除本机已存密钥（仅密钥明确无效时为 true，超时/传输失败保留）。
    public let shouldDeleteSavedKey: Bool
    public let statusText: String

    public init(fallbackMethod: PairingMethod, shouldDeleteSavedKey: Bool, statusText: String) {
        self.fallbackMethod = fallbackMethod
        self.shouldDeleteSavedKey = shouldDeleteSavedKey
        self.statusText = statusText
    }
}

/// 配对方式的选择、可用性、偏好持久化与失败回退策略（纯逻辑，可单测）。
public enum PairingMethodPolicy {
    /// UserDefaults 中保存偏好 raw 值的键。
    public static let preferenceDefaultsKey = "pairing_method_preference"

    /// 手动「使用本机密钥登录」失败后重试一次前的等待（毫秒）。
    public static let manualRetryDelayMilliseconds = 500

    /// 临时配对成功后偏好切回的方式：新密钥已存本机，下次直接本机密钥登录。
    public static let preferenceAfterTemporaryPairingSuccess: PairingMethod = .savedKeyLogin

    /// 解析持久化的偏好 raw 值。缺失/未知值默认本机密钥登录，
    /// 保持 build76 及以前「连接后自动登录」的既有行为。
    public static func resolvePreference(rawValue: String?) -> PairingMethod {
        guard let rawValue, let method = PairingMethod(rawValue: rawValue) else {
            return .savedKeyLogin
        }
        return method
    }

    /// 「使用本机密钥登录」不可用原因；可用时返回 nil。
    /// 条件：已识别车辆 + 车辆已保存密钥 + 本机有对应密钥 + 尚未认证。
    public static func savedKeyLoginUnavailableReason(identityRecognized: Bool,
                                                       vehicleSavedKey: Bool,
                                                       hasLocalKey: Bool,
                                                       authenticated: Bool) -> String? {
        if authenticated { return "已完成认证，无需再次登录" }
        if !identityRecognized { return "先扫描并连接车辆，识别到车辆 SN 后才能使用本机密钥登录" }
        if !vehicleSavedKey { return "车辆未保存密钥，本机密钥登录不可用，请用「临时配对」按车把键确认" }
        if !hasLocalKey { return "本机钥匙串没有这辆车的密钥，请用「临时配对」按车把键确认" }
        return nil
    }

    public static func canUseSavedKeyLogin(identityRecognized: Bool,
                                           vehicleSavedKey: Bool,
                                           hasLocalKey: Bool,
                                           authenticated: Bool) -> Bool {
        savedKeyLoginUnavailableReason(identityRecognized: identityRecognized,
                                       vehicleSavedKey: vehicleSavedKey,
                                       hasLocalKey: hasLocalKey,
                                       authenticated: authenticated) == nil
    }

    /// 「临时配对」不可用原因；可用时返回 nil。
    public static func temporaryPairingUnavailableReason(identityRecognized: Bool,
                                                         authenticated: Bool) -> String? {
        if authenticated { return "已完成认证，无需再次配对" }
        if !identityRecognized { return "先扫描并连接车辆，识别到车辆 SN 后才能临时配对" }
        return nil
    }

    public static func canUseTemporaryPairing(identityRecognized: Bool, authenticated: Bool) -> Bool {
        temporaryPairingUnavailableReason(identityRecognized: identityRecognized,
                                          authenticated: authenticated) == nil
    }

    /// 当前状态下推荐的方式：本机密钥登录可用时优先它（不按车把键、不换密钥），
    /// 否则临时配对。
    public static func recommendedMethod(identityRecognized: Bool,
                                         vehicleSavedKey: Bool,
                                         hasLocalKey: Bool,
                                         authenticated: Bool) -> PairingMethod {
        canUseSavedKeyLogin(identityRecognized: identityRecognized,
                            vehicleSavedKey: vehicleSavedKey,
                            hasLocalKey: hasLocalKey,
                            authenticated: authenticated) ? .savedKeyLogin : .temporaryPairing
    }

    /// 识别到车辆后是否自动用本机密钥登录：
    /// 偏好为本机密钥登录且该方式可用时自动登录（既有行为）；
    /// 偏好为临时配对时不自动登录，等用户手动点。
    public static func shouldAutoLoginOnIdentity(preference: PairingMethod,
                                                 identityRecognized: Bool,
                                                 vehicleSavedKey: Bool,
                                                 hasLocalKey: Bool,
                                                 authenticated: Bool) -> Bool {
        preference == .savedKeyLogin
            && canUseSavedKeyLogin(identityRecognized: identityRecognized,
                                   vehicleSavedKey: vehicleSavedKey,
                                   hasLocalKey: hasLocalKey,
                                   authenticated: authenticated)
    }

    /// 手动本机密钥登录失败后是否值得隔 `manualRetryDelayMilliseconds` 再试一次：
    /// 超时/未知错误可能是偶发，重试一次；密钥明确无效或蓝牙传输已断时重试无意义，
    /// 直接导向临时配对。
    public static func shouldRetryManualSavedKeyLogin(after error: Error) -> Bool {
        switch AutoLoginPolicy.classify(error) {
        case .timeout, .other:
            return true
        case .keyInvalid, .transport:
            return false
        }
    }

    /// 本机密钥登录（手动）最终失败后的回退：导向临时配对；
    /// 仅密钥明确无效时删本机密钥，超时/传输/未知保留（复用 AutoLoginPolicy 分类）。
    public static func failureGuidance(for error: Error) -> SavedKeyLoginFailureGuidance {
        let deleteKey = AutoLoginPolicy.shouldDeleteSavedKey(for: error)
        let statusText: String
        switch AutoLoginPolicy.classify(error) {
        case .keyInvalid:
            statusText = "本机密钥登录失败：已清除无效密钥，请点击「临时配对」并按车把键确认"
        case .timeout:
            statusText = "本机密钥登录超时，已保留本机密钥；可靠近仪表重试，或点击「临时配对」并按车把键确认"
        case .transport:
            statusText = "本机密钥登录时蓝牙通信中断，已保留本机密钥；请重连车辆后重试，或点击「临时配对」"
        case .other:
            statusText = "本机密钥登录未完成，已保留本机密钥；可重试，或点击「临时配对」并按车把键确认"
        }
        return SavedKeyLoginFailureGuidance(fallbackMethod: .temporaryPairing,
                                            shouldDeleteSavedKey: deleteKey,
                                            statusText: statusText)
    }
}

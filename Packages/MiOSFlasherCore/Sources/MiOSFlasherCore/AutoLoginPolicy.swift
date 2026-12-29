import Foundation

public enum AutoLoginErrorKind: Equatable, Sendable {
    /// 有证据表明已保存密钥无效（MAC 不匹配 / 车机明确拒绝）。
    case keyInvalid
    case timeout
    case transport
    case other
}

/// 自动登录失败的分类策略：只有在明确证明密钥无效时才允许删除本机保存的密钥。
public enum AutoLoginPolicy {
    public static func classify(_ error: Error) -> AutoLoginErrorKind {
        if let ninebot = error as? NinebotError {
            switch ninebot {
            case .crypto(let message):
                // 仅 MAC 不匹配/密钥过期可证明密钥无效；其他加密错误（会话未建立、计数器耗尽等）不代表密钥错误，必须保留密钥。
                if message.contains("MAC") || message.contains("密钥已过期") || message.contains("不匹配") {
                    return .keyInvalid
                }
                return .other
            case .rejected:
                return .keyInvalid
            case .timeout:
                return .timeout
            case .transport:
                return .transport
            case .validation:
                return .other
            }
        }
        return .other
    }

    public static func shouldDeleteSavedKey(for error: Error) -> Bool {
        classify(error) == .keyInvalid
    }

    /// 保留密钥时给用户的重试导向提示。
    public static func retryStatusText(for error: Error) -> String {
        switch classify(error) {
        case .timeout:
            return "自动认证超时，已保留本机密钥；请靠近仪表后点「使用本机密钥登录」重试，或点击「临时配对」"
        case .transport:
            return "自动认证时蓝牙通信中断，已保留本机密钥；请重连车辆后点「使用本机密钥登录」重试，或点击「临时配对」"
        case .keyInvalid:
            return "本机保存的密钥已失效，请点击「临时配对」并按车把键确认"
        case .other:
            return "自动认证未完成，已保留本机密钥；可点「使用本机密钥登录」重试，或点击「临时配对」"
        }
    }
}

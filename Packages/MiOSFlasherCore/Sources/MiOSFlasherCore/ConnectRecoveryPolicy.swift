import Foundation

/// BLE 建连失败的分类。连接路径用缓存的设备列表直接建连时，
/// CoreBluetooth 的已知外设状态可能已过期（外设不在广播、缓存被回收），
/// 表现为 retrievePeripherals 无结果、didFailToConnect 或连接挂起超时；
/// 而重新扫描会刷新发现状态，随后再连通常成功。策略据此决定：
/// 可恢复类失败先自动重发现再重试一次，真失败才报错。
public enum ConnectFailureKind: Equatable, Sendable {
    /// 缓存外设已不可见（retrievePeripherals 无结果）。
    case stalePeripheral
    /// CoreBluetooth 明确报告连接失败（didFailToConnect）。
    case connectFailed
    /// 连接看门狗超时（外设未在广播 / 已离开范围时 connect 会一直挂着）。
    case connectTimeout
    /// 蓝牙未初始化或未开启：扫描同样救不了，直接报错。
    case bluetoothUnavailable
    /// 用户取消或被新的连接请求替代。
    case cancelled
}

public enum ConnectRecoveryAction: Equatable, Sendable {
    /// 自动重新扫描发现目标车辆，重新发现后用新外设对象重试建连。
    case rediscoverAndRetry
    /// 不再重试，向用户报告失败。
    case fail
}

/// 连接车辆的自动恢复策略：首次建连失败若属于「缓存状态过期」类，
/// 自动走一遍发现刷新再重试一次（对用户透明，仅状态文案提示）；
/// 重发现窗口内仍找不到车辆广播，或第二次建连仍失败，则判定真失败，
/// 给出准确文案。重试有界：最多 2 次建连 + 1 次重发现。
public enum ConnectRecoveryPolicy {
    /// 首次建连看门狗：缓存路径若挂起，10 秒内转入重发现，不让用户干等。
    public static let firstAttemptTimeout: TimeInterval = 10
    /// 重发现窗口：10 秒内未再收到目标车辆广播即判定车辆不在场。
    public static let rediscoveryWindow: TimeInterval = 10
    /// 重发现后建连看门狗：沿用原 12 秒。
    public static let retryAttemptTimeout: TimeInterval = 12
    public static let maxAttempts = 2

    public static func timeout(forAttempt attempt: Int) -> TimeInterval {
        attempt <= 1 ? firstAttemptTimeout : retryAttemptTimeout
    }

    /// 第 `attempt` 次建连以 `failure` 失败后下一步做什么。
    public static func action(after failure: ConnectFailureKind, attempt: Int) -> ConnectRecoveryAction {
        switch failure {
        case .bluetoothUnavailable, .cancelled:
            return .fail
        case .stalePeripheral, .connectFailed, .connectTimeout:
            return attempt < maxAttempts ? .rediscoverAndRetry : .fail
        }
    }

    /// 重发现时判定广播是否为目标车辆：优先按外设标识匹配；
    /// 标识在蓝牙状态重置后可能变化，广播名（序列号派生、每车唯一）非空且相等时也算命中。
    public static func matchesRediscovery(targetID: UUID, targetName: String,
                                          discoveredID: UUID, discoveredName: String) -> Bool {
        if targetID == discoveredID { return true }
        let target = targetName.trimmingCharacters(in: .whitespacesAndNewlines)
        let discovered = discoveredName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !target.isEmpty && target == discovered
    }

    /// 重发现窗口内未找到车辆广播时的失败文案（真不可达）。
    public static let notFoundMessage = "未发现车辆广播，请确认仪表已上电、靠近仪表后重试"

    /// 建连超时文案，秒数与实际看门狗一致。
    public static func timeoutMessage(attempt: Int) -> String {
        "GATT 连接超时（\(Int(timeout(forAttempt: attempt))) 秒）"
    }

    /// 重发现阶段的状态文案（对用户透明地说明正在自动恢复）。
    public static let rediscoveringStatus = "连接未响应，正在重新搜索车辆..."
    /// 重发现命中后重试建连的状态文案。
    public static let retryingStatus = "已重新发现车辆，正在连接..."
}

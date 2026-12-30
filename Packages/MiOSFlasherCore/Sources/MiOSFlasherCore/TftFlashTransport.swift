import Foundation

/// TFT 固件刷写传输方式（build83 预览）。
///
/// - Wi-Fi：既有路径，TCP 16868 IAP，刷前加入车机热点。
/// - 蓝牙：BLE Encryption2 通道上的 TFT IAP（板 0x23，cmd 7/8/9/10，
///   应答 cmd 11），跳过热点。主题上传不走蓝牙（MTH1 只在 Wi-Fi
///   16869 上成立），DIS 刷写不走 Wi-Fi（板 0x01 只在蓝牙上成立）。
public enum TftFlashTransport: String, CaseIterable, Codable, Equatable, Sendable {
    case wifi
    case bluetooth

    public var title: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .bluetooth: return "蓝牙"
        }
    }

    public var detail: String {
        switch self {
        case .wifi:
            return "默认。加入车机热点后经 TCP 16868 刷写，速度快；删主题数据也只能走这条路。"
        case .bluetooth:
            return "预览。跳过热点，经蓝牙 IAP（板 0x23）刷写，明显慢于 Wi-Fi；保持靠近车辆、不锁屏。主题不支持蓝牙上传。"
        }
    }
}

/// 传输能力边界：哪些操作在哪条传输上成立，集中一处判定，
/// UI 文案与刷写前拦截共用，避免各处口径漂移。
public enum FlashTransportPolicy {
    /// TFT 固件：Wi-Fi 与蓝牙都成立。
    public static func canFlashTftFirmware(_ transport: TftFlashTransport) -> Bool {
        true
    }

    /// 主题上传/启用/删除（MTH1 16869）：只有 Wi-Fi 成立，蓝牙不成立。
    public static func canManageThemes(_ transport: TftFlashTransport) -> Bool {
        transport == .wifi
    }

    public static let themeBluetoothUnsupportedMessage =
        "主题只能通过 Wi-Fi 上传，蓝牙不支持主题传输；蓝牙仅用于 TFT 固件刷写。请连接车机热点后再管理主题。"

    /// DIS 刷写（板 0x01 IAP）：只有蓝牙成立，Wi-Fi 不成立。
    public static func canFlashDis(_ transport: TftFlashTransport) -> Bool {
        transport == .bluetooth
    }

    public static let disWifiUnsupportedMessage =
        "DIS 只能通过蓝牙刷写（板 0x01 IAP），Wi-Fi 不支持刷 DIS。"

    /// 「不保留主题数据」要经 Wi-Fi 16869 删 /data/mios/*.ntm 并逐个复查；
    /// 蓝牙路径勾选时必须阻止刷写并说明需 Wi-Fi，绝不静默跳过删除假报已清。
    public static func discardThemeDataBlockReason(transport: TftFlashTransport,
                                                    discardThemeData: Bool) -> String? {
        guard discardThemeData, transport == .bluetooth else { return nil }
        return "已勾选「不保留主题数据」，但蓝牙刷写无法删除主题数据：删除 /data/mios 下 .ntm 需要 Wi-Fi 通道。请切回 Wi-Fi 刷写，或取消勾选后再用蓝牙刷（主题数据将保留）。"
    }
}

/// Encryption2 16 位 counter 预算（蓝牙刷 TFT 的硬约束）。
///
/// 每发一帧消耗一个 counter，车机应答帧的 counter 也会推进本机
/// counter（见 VehicleSession.dispatch 的 max 推进），所以一趟传输
/// 的 counter 消耗 ≈ 发送帧数 + 应答帧数。4 MB 固件 / 128 B ≈
/// 3.25 万包：batchAck=1 时消耗约 6.5 万，逼近 65536 上限。
/// counter 耗尽后加密帧无法再发，绝不能在传输中途才发现；
/// 刷前按最坏情况（batchAck=1、全量）预检，BEGIN 后按车机报的
/// responsePackCount/resumeIndex 复核，传输中动态复核剩余量，
/// 不足时在耗尽前停下，断开重连（counter 复位）后以 BEGIN
/// 断点索引续传，不假报成功。
public struct BleCounterBudget: Equatable, Sendable {
    public let remainingPackets: Int
    public let expectedAcks: Int
    /// 含 BEGIN/CRC/RESET 控制帧与重传余量的总需求。
    public let requiredHeadroom: Int
    public let headroom: Int

    public var isSufficient: Bool { headroom >= requiredHeadroom }

    /// 控制帧（BEGIN/CRC/RESET 发送 + BEGIN/CRC 应答）与重传余量。
    public static let controlAndRetransmitMargin = 256

    public static func estimate(firmwareBytes: Int,
                                resumeIndex: Int,
                                responsePackCount: Int,
                                headroom: Int) -> BleCounterBudget {
        let totalPackets = max(0, (firmwareBytes + TftOtaSession.chunkSize - 1) / TftOtaSession.chunkSize)
        let startPacket = resumeIndex < 0 ? 0 : min(totalPackets, resumeIndex + 1)
        let remaining = max(0, totalPackets - startPacket)
        let batch = max(1, responsePackCount)
        let acks = remaining == 0 ? 0 : (remaining + batch - 1) / batch
        return BleCounterBudget(
            remainingPackets: remaining,
            expectedAcks: acks,
            requiredHeadroom: remaining + acks + controlAndRetransmitMargin,
            headroom: headroom)
    }

    /// BEGIN 后/传输中按真实剩余包数与 responsePackCount 复核。
    public static func forRemaining(remainingPackets: Int,
                                    responsePackCount: Int,
                                    headroom: Int) -> BleCounterBudget {
        let remaining = max(0, remainingPackets)
        let batch = max(1, responsePackCount)
        let acks = remaining == 0 ? 0 : (remaining + batch - 1) / batch
        return BleCounterBudget(
            remainingPackets: remaining,
            expectedAcks: acks,
            requiredHeadroom: remaining + acks + controlAndRetransmitMargin,
            headroom: headroom)
    }

    /// BEGIN 前的最坏情况预检：batchAck 与断点都未知，按逐包应答、
    /// 全量传输估算。不足时要求断开重连让 counter 复位后再刷，
    /// 而不是发 BEGIN 后才发现中途必然耗尽。
    public static func preflightWorstCase(firmwareBytes: Int, headroom: Int) -> BleCounterBudget {
        estimate(firmwareBytes: firmwareBytes, resumeIndex: -1,
                 responsePackCount: 1, headroom: headroom)
    }

    public var insufficientMessage: String {
        "蓝牙加密 counter 余量不足（剩余约 \(headroom)，本次预计需约 \(requiredHeadroom)）：继续刷会在中途耗尽并断开。已停止，未发送后续数据。请断开蓝牙后重新连接认证（counter 复位），再重新开始刷机，车机会以 BEGIN 断点索引续传；或改用 Wi-Fi 刷写。"
    }
}

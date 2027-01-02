import Foundation

/// Wi-Fi 刷 TFT 固件前的 /data 空间预检（status=3 回滚失败修复）。
///
/// 背景：车机 OTA 把固件包暂存到 /data，残留旧 A/B 主题与 stage.tmp
/// 占满空间时 WRITE 会被 status=3 拒绝，回滚包也刷不进去。刷前经
/// 16869 FS_STAT(cleanOrphans: true) 先回收残留，再用清理后的
/// freeBytes 与固件包大小比较，不足就不发 OTA BEGIN。
///
/// 判定口径：
/// - 清理成功且 freeBytes >= 固件包大小：放行，并报清理数/释放量/剩余。
/// - 清理成功但 freeBytes < 固件包大小：拦截（不发 BEGIN），报剩余/
///   需要/还差多少，并引导删旧主题或勾「不保留主题数据」后重试；
///   若本次已勾选并删过主题，引导改到文件管理页删其他大文件。
/// - 旧固件不支持 FS_STAT（MthStatusError）：剩余空间未知，缺数据
///   不等于零——明确警告后放行，不假报已清理/空间足够。
/// - 清理通道失败（连不上 16869 等）：拦截并给明确引导，不假报成功；
///   此时热点/16869 本应可达，先修通道再刷，避免刷到一半 status=3。
/// - 蓝牙刷写走不了 16869：跳过空间预检并明确说明，不假装查过。
public enum FlashDataPreflight {
    public enum Outcome: Equatable, Sendable {
        /// 空间已核实足够，summary 含清理文件数/释放量/清理后剩余。
        case proceed(summary: String)
        /// 空间未知（旧固件不支持 FS_STAT），警告后放行。
        case proceedUnknown(summary: String)
        /// 不发 BEGIN，message 含数字与下一步引导。
        case blocked(message: String)
    }

    public static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }

    /// 清理成功后按清理后的剩余空间判定。`discardThemeDataApplied`
    /// 为 true 表示本次已勾「不保留主题数据」且主题已删完、这是删后
    /// 复查的结果，空间仍不足时不再重复建议勾选。
    public static func evaluate(stat: MthClient.FsStat,
                                firmwareBytes: Int,
                                discardThemeDataApplied: Bool) -> Outcome {
        let cleaned = stat.reclaimedFiles > 0
            ? "已清理 /data 残留 \(stat.reclaimedFiles) 个文件，释放 \(formatBytes(stat.reclaimedBytes))"
            : "/data 无残留可清理（0 个文件，释放 0 B）"
        if stat.freeBytes >= firmwareBytes {
            return .proceed(summary: "\(cleaned)；清理后剩余 \(formatBytes(stat.freeBytes))，"
                + "固件包需要 \(formatBytes(firmwareBytes))，空间足够，开始刷写")
        }
        let shortfall = firmwareBytes - stat.freeBytes
        let guidance = discardThemeDataApplied
            ? "本次已勾选「不保留主题数据」并删完旧主题，空间仍不够：请到文件管理页删除 /data 里的其他大文件（或主题页删旧主题），腾出至少 \(formatBytes(shortfall)) 后再重试；未发送 BEGIN，车机未被改动"
            : "请先删旧主题腾空间，或勾选「不保留主题数据」后重试（会先删主题再复查空间）；未发送 BEGIN，车机未被改动"
        return .blocked(message: "\(cleaned)；清理后剩余 \(formatBytes(stat.freeBytes))，"
            + "固件包需要 \(formatBytes(firmwareBytes))，还差 \(formatBytes(shortfall))，已拦截刷写。\(guidance)")
    }

    /// 旧固件不支持 FS_STAT：剩余未知，警告继续（缺数据不等于零）。
    public static func unsupportedOutcome(firmwareBytes: Int) -> Outcome {
        .proceedUnknown(summary: "当前固件不支持 FS_STAT，无法清理 /data 残留、剩余空间未知"
            + "（未知不等于 0，也未假报已清理）；固件包需要 \(formatBytes(firmwareBytes))，"
            + "将继续刷写。若中途报 status=3，多半是 /data 空间不足：保持通电，"
            + "先在主题/文件页删旧主题清残留，再重刷（支持断点续传）")
    }

    /// 清理通道失败（非「不支持」）：拦截，给明确引导，不假报。
    public static func failureOutcome(detail: String) -> Outcome {
        .blocked(message: "刷前清理 /data 残留失败，未发送 BEGIN：\(detail)。"
            + "请确认手机已连车机热点、车辆静止通电，先在主题页刷新目录确认 16869 通道正常，"
            + "或手动点「清理残留」成功后再刷；不要在空间未核实的情况下反复重刷")
    }

    /// 蓝牙刷写无法走 16869 清理/预检时的明确说明。
    public static var bluetoothSkipSummary: String {
        "蓝牙刷写无法走 16869 通道，已跳过 /data 残留清理与空间预检（未核实剩余空间）。"
            + "若中途报 status=3，多半是 /data 空间不足：保持通电，连车机热点用 Wi-Fi 刷写"
            + "（刷前会自动清理残留并核空间），或先删旧主题清残留再重刷（支持断点续传）"
    }
}

/// status=3/4/5 类失败（车机写入失败/未就绪/包序不连续及重传上限）
/// 的统一下一步引导。finishFlashFailure 与 TftOtaSession 共用，
/// 保证失败文案一定含可执行的下一步，而不是只有错误码。
public enum FlashFailureGuidance {
    public static let status3NextSteps =
        "下一步：保持车辆通电静止，不要反复断电重刷；先连车机热点，"
        + "在主题/文件页清理 /data 残留、删旧主题（或勾选「不保留主题数据」），"
        + "空间足够后再重新刷写——支持断点续传，会从车机已确认的包附近继续，不必从头刷"

    public static func isStatus3Class(_ message: String) -> Bool {
        message.contains("status=3") || message.contains("status=4")
            || message.contains("status=5")
            || message.contains("请求重传")
            || message.contains("重传次数超过上限")
            || message.contains("车机写入失败")
    }

    /// status=3 类错误补上具体下一步；已带「下一步」或非此类原样返回。
    public static func augment(_ message: String) -> String {
        guard isStatus3Class(message), !message.contains("下一步") else { return message }
        return message + "。" + status3NextSteps
    }
}

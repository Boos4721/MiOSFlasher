import Foundation
import MiOSFlasherCore

/// Wi-Fi 刷 TFT 固件前 /data 预检（status=3 回滚失败修复）：
/// 全部校验/确认通过后、OTA BEGIN 前，经 16869 FS_STAT cleanOrphans
/// 回收旧 A/B 主题与 stage.tmp 残留，再按清理后剩余空间判定是否放行。
/// 判定口径在 Core 的 FlashDataPreflight（可单测）；这里只做通道与
/// 错误分类：MthStatusError = 旧固件不支持 FS_STAT（空间未知，警告
/// 继续）；其余失败 = 通道问题，拦截并引导，不假报已清理。
extension AppModel {

    /// 同步执行预检（调用方须在 detached 任务里跑）。
    /// 返回判定与清理后的 FsStat（不支持/失败时为 nil）。
    nonisolated func preflightDataSpaceBeforeFlash(
        host: String, firmwareBytes: Int, discardThemeDataApplied: Bool
    ) -> (outcome: FlashDataPreflight.Outcome, stat: MthClient.FsStat?) {
        log("[空间预检] 刷写前经 16869 清理 /data 残留并核剩余空间（固件包 \(firmwareBytes) B）...")
        do {
            let client = try makeThemeClient(host: host)
            defer { client.close() }
            let stat = try client.fsStat(cleanOrphans: true)
            let outcome = FlashDataPreflight.evaluate(
                stat: stat, firmwareBytes: firmwareBytes,
                discardThemeDataApplied: discardThemeDataApplied)
            switch outcome {
            case .proceed(let summary), .proceedUnknown(let summary):
                log("[空间预检] \(summary)")
            case .blocked(let message):
                log("[ERR] [空间预检] \(message)")
            }
            return (outcome, stat)
        } catch is MthStatusError {
            // 旧固件不支持 FS_STAT：剩余未知不等于零，警告后继续。
            let outcome = FlashDataPreflight.unsupportedOutcome(firmwareBytes: firmwareBytes)
            if case .proceedUnknown(let summary) = outcome {
                log("[WARN] [空间预检] \(summary)")
            }
            return (outcome, nil)
        } catch {
            let outcome = FlashDataPreflight.failureOutcome(
                detail: FriendlyError.message(for: error, context: "清理 /data 残留"))
            if case .blocked(let message) = outcome {
                log("[ERR] [空间预检] \(message)")
            }
            return (outcome, nil)
        }
    }
}

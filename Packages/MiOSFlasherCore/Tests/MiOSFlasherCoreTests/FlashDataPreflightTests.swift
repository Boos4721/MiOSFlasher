import XCTest
@testable import MiOSFlasherCore

/// status=3 回滚失败修复：刷前 /data 清理+空间预检判定与失败引导。
final class FlashDataPreflightTests: XCTestCase {
    private func stat(free: Int, reclaimedFiles: Int = 0, reclaimedBytes: Int = 0) -> MthClient.FsStat {
        MthClient.FsStat(totalBytes: 16_000_000, freeBytes: free,
                         usedBytes: 16_000_000 - free, miosBytes: 1_000_000,
                         orphanBytes: 0, blockSize: 4096, miosFiles: 3,
                         orphanFiles: 0, reclaimedBytes: reclaimedBytes,
                         reclaimedFiles: reclaimedFiles)
    }

    func testProceedReportsCleanedCountReleasedAndFree() {
        let outcome = FlashDataPreflight.evaluate(
            stat: stat(free: 6_000_000, reclaimedFiles: 4, reclaimedBytes: 2_097_152),
            firmwareBytes: 5_000_000, discardThemeDataApplied: false)
        guard case .proceed(let summary) = outcome else {
            return XCTFail("空间足够应放行: \(outcome)")
        }
        XCTAssertTrue(summary.contains("4 个文件"), summary)
        XCTAssertTrue(summary.contains("2.00 MB"), summary)   // 释放量
        XCTAssertTrue(summary.contains("5.72 MB"), summary)   // 清理后剩余
        XCTAssertTrue(summary.contains("空间足够"), summary)
    }

    func testExactFitProceeds() {
        let outcome = FlashDataPreflight.evaluate(
            stat: stat(free: 5_000_000), firmwareBytes: 5_000_000,
            discardThemeDataApplied: false)
        guard case .proceed = outcome else { return XCTFail("刚好够应放行: \(outcome)") }
    }

    func testInsufficientBlocksWithShortfallAndGuidance() {
        let outcome = FlashDataPreflight.evaluate(
            stat: stat(free: 3_145_728, reclaimedFiles: 1, reclaimedBytes: 1024),
            firmwareBytes: 5_242_880, discardThemeDataApplied: false)
        guard case .blocked(let message) = outcome else {
            return XCTFail("空间不足应拦截: \(outcome)")
        }
        XCTAssertTrue(message.contains("剩余 3.00 MB"), message)
        XCTAssertTrue(message.contains("需要 5.00 MB"), message)
        XCTAssertTrue(message.contains("还差 2.00 MB"), message)
        XCTAssertTrue(message.contains("删旧主题"), message)
        XCTAssertTrue(message.contains("不保留主题数据"), message)
        XCTAssertTrue(message.contains("未发送 BEGIN"), message)
    }

    /// 已勾「不保留主题数据」且删完后复查仍不足：不再重复建议勾选，
    /// 改引导删其他大文件（顺序上删主题在预检之前，不会误拦）。
    func testInsufficientAfterDiscardGuidesToDeleteOtherFiles() {
        let outcome = FlashDataPreflight.evaluate(
            stat: stat(free: 1_000_000), firmwareBytes: 5_000_000,
            discardThemeDataApplied: true)
        guard case .blocked(let message) = outcome else {
            return XCTFail("删主题后仍不足应拦截: \(outcome)")
        }
        XCTAssertTrue(message.contains("已勾选"), message)
        XCTAssertTrue(message.contains("文件管理页"), message)
        XCTAssertTrue(message.contains("未发送 BEGIN"), message)
    }

    /// 旧固件不支持 FS_STAT：空间未知、警告继续，缺数据不等于零，
    /// 不得假报已清理/空间足够。
    func testUnsupportedIsUnknownNotZeroAndProceedsWithWarning() {
        let outcome = FlashDataPreflight.unsupportedOutcome(firmwareBytes: 5_242_880)
        guard case .proceedUnknown(let summary) = outcome else {
            return XCTFail("不支持应警告放行: \(outcome)")
        }
        XCTAssertTrue(summary.contains("不支持 FS_STAT"), summary)
        XCTAssertTrue(summary.contains("未知不等于 0"), summary)
        XCTAssertTrue(summary.contains("继续刷写"), summary)
        XCTAssertFalse(summary.contains("空间足够"), summary)
        XCTAssertTrue(summary.contains("status=3"), summary)
        XCTAssertTrue(summary.contains("断点续传"), summary)
    }

    func testCleanupFailureBlocksWithGuidanceNotFalseSuccess() {
        let outcome = FlashDataPreflight.failureOutcome(detail: "连接车机 16869 失败")
        guard case .blocked(let message) = outcome else {
            return XCTFail("清理失败应拦截: \(outcome)")
        }
        XCTAssertTrue(message.contains("清理 /data 残留失败"), message)
        XCTAssertTrue(message.contains("未发送 BEGIN"), message)
        XCTAssertTrue(message.contains("热点"), message)
        XCTAssertFalse(message.contains("已清理"), message)
    }

    func testBluetoothSkipIsExplicit() {
        let summary = FlashDataPreflight.bluetoothSkipSummary
        XCTAssertTrue(summary.contains("蓝牙"), summary)
        XCTAssertTrue(summary.contains("跳过"), summary)
        XCTAssertTrue(summary.contains("未核实剩余空间"), summary)
        XCTAssertTrue(summary.contains("status=3"), summary)
    }

    func testGuidanceAugmentsStatus3ClassOnce() {
        let augmented = FlashFailureGuidance.augment(
            "TFT Wi-Fi WRITE 被拒绝, status=3 (packet=100/200，约 50%)")
        XCTAssertTrue(augmented.contains("保持车辆通电"), augmented)
        XCTAssertTrue(augmented.contains("清理 /data 残留"), augmented)
        XCTAssertTrue(augmented.contains("断点续传"), augmented)
        XCTAssertTrue(augmented.contains("不要反复断电重刷"), augmented)
        XCTAssertEqual(FlashFailureGuidance.augment(augmented), augmented, "不得重复追加")
    }

    func testGuidanceLeavesOtherFailuresAlone() {
        let message = "固件包校验失败：MD5 不一致"
        XCTAssertEqual(FlashFailureGuidance.augment(message), message)
        XCTAssertTrue(FlashFailureGuidance.isStatus3Class("车机连续请求重传超过上限"))
        XCTAssertTrue(FlashFailureGuidance.isStatus3Class("status=4"))
        XCTAssertTrue(FlashFailureGuidance.isStatus3Class("status=5"))
        XCTAssertFalse(FlashFailureGuidance.isStatus3Class("status=11"))
    }
}

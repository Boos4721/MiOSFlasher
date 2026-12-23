import XCTest
@testable import MiOSFlasherCore

final class FlashLiveActivityPolicyTests: XCTestCase {
    private func snap(progress: Double, stage: String = "刷写中",
                      finished: Bool = false, failed: Bool = false)
        -> FlashLiveActivityPolicy.Snapshot {
        .init(title: "固件刷写", stage: stage, progress: progress,
              detail: "", finished: finished, failed: failed)
    }

    func testProgressClamped() {
        XCTAssertEqual(snap(progress: -0.5).progress, 0)
        XCTAssertEqual(snap(progress: 1.7).progress, 1)
        XCTAssertEqual(snap(progress: .nan).progress, 0)
        XCTAssertEqual(snap(progress: 0.456).percentText, "46%")
    }

    func testFirstUpdateAlwaysPublishes() {
        XCTAssertTrue(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 0), last: nil, lastSentAt: nil, now: Date()))
    }

    func testThrottleInsideWindow() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let last = snap(progress: 0.30)
        XCTAssertFalse(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 0.31), last: last, lastSentAt: t0,
            now: t0.addingTimeInterval(0.4)))
        XCTAssertTrue(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 0.31), last: last, lastSentAt: t0,
            now: t0.addingTimeInterval(1.1)))
    }

    func testProgressJumpAndStageChangePublishImmediately() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let last = snap(progress: 0.30)
        XCTAssertTrue(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 0.36), last: last, lastSentAt: t0,
            now: t0.addingTimeInterval(0.1)))
        XCTAssertTrue(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 0.30, stage: "等待重启"), last: last,
            lastSentAt: t0, now: t0.addingTimeInterval(0.1)))
    }

    func testTerminalStatesPublishImmediately() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let last = snap(progress: 0.99)
        XCTAssertTrue(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 1, finished: true), last: last,
            lastSentAt: t0, now: t0.addingTimeInterval(0.05)))
        XCTAssertTrue(FlashLiveActivityPolicy.shouldPublish(
            next: snap(progress: 0.99, failed: true), last: last,
            lastSentAt: t0, now: t0.addingTimeInterval(0.05)))
    }

    func testDisplayStageStripsPrefixes() {
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("主题传输状态: 已上传 420 KB"), "已上传 420 KB")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("  "), "进行中")
    }

    func testDisplayStageMapsTechnicalLogLines() {
        XCTAssertEqual(
            FlashLiveActivityPolicy.displayStage(
                "状态: BEGIN 握手成功 (batchAck=128, resume=-1, 共 32541 包)，开始高速传输..."),
            "高速传输中")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("状态: 开始高速传输..."), "高速传输中")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("一键刷机: 连接车辆"), "连接车机中")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("状态: 正在连接车机 192.168.1.1:16869 ..."), "连接车机中")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("状态: 刷机指令完成，等待仪表写入并重启（30-60 秒）"), "等待仪表写入重启")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("包信息: mios-tft | 版本 1.6.5 | 4165222 B"), "固件包已就绪")
    }

    func testDisplayStageSanitizesUnknownText() {
        XCTAssertEqual(
            FlashLiveActivityPolicy.displayStage("状态: 正在做一件很长很长很长很长的事情啊啊啊"),
            "正在做一件很长很长很长很长的事情…")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("状态: 待命"), "准备中")
    }

    func testDisplayDetailKeepsRateAndRemainingOnly() {
        XCTAssertEqual(
            FlashLiveActivityPolicy.displayDetail(
                "进度: 3% (1024/32541) | 速率: 30 KB/s | 剩余: 130.1 s"),
            "30 KB/s · 剩余约 2分11秒")
        XCTAssertEqual(
            FlashLiveActivityPolicy.displayDetail(
                "进度: 50% (100/200) | 速率: 128 KB/s | 剩余: 45.0 s | 重传中"),
            "128 KB/s · 剩余约 45秒 · 重传中")
        XCTAssertEqual(
            FlashLiveActivityPolicy.displayDetail("进度: 0% | 速率: - | 剩余: -"), "")
        XCTAssertEqual(FlashLiveActivityPolicy.displayDetail(""), "")
        XCTAssertEqual(FlashLiveActivityPolicy.displayDetail("mios-tft_v1.6.5"), "mios-tft_v1.6.5")
    }

    func testTourExportStages() {
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("渲染演示视频 · 全屏加速"), "渲染中")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("加载主题"), "加载主题中")
        XCTAssertEqual(FlashLiveActivityPolicy.displayStage("编码视频"), "编码中")
    }
}

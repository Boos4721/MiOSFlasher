import Foundation
import UIKit
import MiOSFlasherCore
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Drives the flash / theme-upload Live Activity (Dynamic Island + Lock Screen) and keeps the transfer alive in t…
@MainActor
final class FlashLiveActivityController {
    static let shared = FlashLiveActivityController()

    /// Log sink wired by AppModel so island/background events land in the in-app log like everything else.
    var onLog: ((String) -> Void)?

    private var lastSnapshot: FlashLiveActivityPolicy.Snapshot?
    private var lastSentAt: Date?
    private var currentTitle: String?

    #if canImport(ActivityKit)
    private var activity: Any? // Activity<FlashActivityAttributes>, iOS 16.1+
    #endif

    private init() {}

    var isRunning: Bool { currentTitle != nil }

    /// End activities left behind by a killed process so the island does
    /// not show a zombie operation forever (build72). Finite staleDate on
    /// every update is the second line of defence.
    func cleanupStaleActivities() {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *), currentTitle == nil else { return }
        for stale in Activity<FlashActivityAttributes>.activities {
            Task { await stale.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }

    // MARK: - Lifecycle

    func start(operation: FlashGuard.Operation, stage: String, progress: Double, detail: String) {
        start(title: operation.title, stage: stage, progress: progress, detail: detail)
    }

    /// 通用入口（build59 演示视频导出等）：标题即灵动岛标题。
    func start(title: String, stage: String, progress: Double, detail: String) {
        currentTitle = title
        lastSnapshot = nil
        lastSentAt = nil
        BackgroundContinuationManager.shared.begin(title)
        let snapshot = FlashLiveActivityPolicy.Snapshot(
            title: title,
            stage: FlashLiveActivityPolicy.displayStage(stage),
            progress: progress,
            detail: FlashLiveActivityPolicy.displayDetail(detail))
        requestActivity(snapshot)
        publish(snapshot, force: true)
    }

    func update(stage: String, progress: Double, detail: String) {
        guard let title = currentTitle else { return }
        let snapshot = FlashLiveActivityPolicy.Snapshot(
            title: title,
            stage: FlashLiveActivityPolicy.displayStage(stage),
            progress: progress,
            detail: FlashLiveActivityPolicy.displayDetail(detail))
        publish(snapshot, force: false)
    }

    func finish(success: Bool, detail: String, cancelled: Bool = false) {
        guard let title = currentTitle else {
            return
        }
        let snapshot = FlashLiveActivityPolicy.Snapshot(
            title: title,
            stage: cancelled ? "已取消" : (success ? "已完成" : "失败"),
            progress: success ? 1 : (lastSnapshot?.progress ?? 0),
            detail: FlashLiveActivityPolicy.displayDetail(detail),
            finished: success,
            failed: !success)
        publish(snapshot, force: true)
        endActivity(final: snapshot)
        currentTitle = nil
        BackgroundContinuationManager.shared.end(title)
    }

    // MARK: - ActivityKit plumbing

    private func requestActivity(_ snapshot: FlashLiveActivityPolicy.Snapshot) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else {
            onLog?("[灵动岛] 当前系统低于 iOS 16.2，不支持 Live Activity，仅后台保活")
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            onLog?("[灵动岛] 系统未开启 Live Activity（设置 > MIOS Flasher > 实时活动），仅后台保活")
            return
        }
        for stale in Activity<FlashActivityAttributes>.activities {
            Task { await stale.end(nil, dismissalPolicy: .immediate) }
        }
        let attributes = FlashActivityAttributes(operation: snapshot.title)
        let state = FlashActivityAttributes.ContentState(
            title: snapshot.title, stage: snapshot.stage,
            progress: snapshot.progress, detail: snapshot.detail,
            finished: false, failed: false)
        do {
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(90))
            activity = try Activity.request(attributes: attributes, content: content)
            onLog?("[灵动岛] Live Activity 已启动: \(snapshot.title)（进度显示在灵动岛/锁屏）")
        } catch {
            onLog?("[灵动岛] Live Activity 启动失败: \(error.localizedDescription)（不影响刷写）")
        }
        #endif
    }

    private func publish(_ snapshot: FlashLiveActivityPolicy.Snapshot, force: Bool) {
        let now = Date()
        guard force || FlashLiveActivityPolicy.shouldPublish(
            next: snapshot, last: lastSnapshot, lastSentAt: lastSentAt, now: now)
        else { return }
        lastSnapshot = snapshot
        lastSentAt = now
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *),
              let activity = activity as? Activity<FlashActivityAttributes> else { return }
        let state = FlashActivityAttributes.ContentState(
            title: snapshot.title, stage: snapshot.stage,
            progress: snapshot.progress, detail: snapshot.detail,
            finished: snapshot.finished, failed: snapshot.failed)
        Task {
            await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(90)))
        }
        #endif
    }

    private func endActivity(final snapshot: FlashLiveActivityPolicy.Snapshot) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *),
              let activity = activity as? Activity<FlashActivityAttributes> else { return }
        self.activity = nil
        let state = FlashActivityAttributes.ContentState(
            title: snapshot.title, stage: snapshot.stage,
            progress: snapshot.progress, detail: snapshot.detail,
            finished: snapshot.finished, failed: snapshot.failed)
        Task {
            await activity.end(ActivityContent(state: state, staleDate: Date().addingTimeInterval(30)),
                               dismissalPolicy: .after(Date().addingTimeInterval(30)))
        }
        #endif
    }
}

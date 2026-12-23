import Foundation
import UIKit
import MiOSFlasherCore
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Drives the flash / theme-upload Live Activity (Dynamic Island + Lock
/// Screen) and keeps the transfer alive in the background (build54).
///
/// Honest platform limits: a Live Activity only *displays* progress, it does
/// not keep the app running. Background continuation comes from a UIKit
/// background task, which iOS grants for a limited window (typically tens of
/// seconds to a few minutes); after it expires the system may suspend the
/// app and the TCP transfer can stall until the user returns. The island
/// therefore also serves as the "tap to come back" affordance.
@MainActor
final class FlashLiveActivityController {
    static let shared = FlashLiveActivityController()

    /// Log sink wired by AppModel so island/background events land in the
    /// in-app log like everything else.
    var onLog: ((String) -> Void)?

    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var lastSnapshot: FlashLiveActivityPolicy.Snapshot?
    private var lastSentAt: Date?
    private var currentTitle: String?

    #if canImport(ActivityKit)
    private var activity: Any? // Activity<FlashActivityAttributes>, iOS 16.1+
    #endif

    private init() {}

    var isRunning: Bool { currentTitle != nil }

    // MARK: - Lifecycle

    func start(operation: FlashGuard.Operation, stage: String, progress: Double, detail: String) {
        start(title: operation.title, stage: stage, progress: progress, detail: detail)
    }

    /// 通用入口（build59 演示视频导出等）：标题即灵动岛标题。
    func start(title: String, stage: String, progress: Double, detail: String) {
        currentTitle = title
        lastSnapshot = nil
        lastSentAt = nil
        beginBackgroundTask()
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
            endBackgroundTask()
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
        endBackgroundTask()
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
        // End any stale activity from a previous run before starting anew.
        for stale in Activity<FlashActivityAttributes>.activities {
            Task { await stale.end(nil, dismissalPolicy: .immediate) }
        }
        let attributes = FlashActivityAttributes(operation: snapshot.title)
        let state = FlashActivityAttributes.ContentState(
            title: snapshot.title, stage: snapshot.stage,
            progress: snapshot.progress, detail: snapshot.detail,
            finished: false, failed: false)
        do {
            let content = ActivityContent(state: state, staleDate: nil)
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
            await activity.update(ActivityContent(state: state, staleDate: nil))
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
            // Keep the result on the island/lock screen briefly, then dismiss.
            await activity.end(ActivityContent(state: state, staleDate: nil),
                               dismissalPolicy: .after(Date().addingTimeInterval(30)))
        }
        #endif
    }

    // MARK: - Background continuation

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "MiOSFlasher.liveActivity") { [weak self] in
            Task { @MainActor in
                self?.onLog?("[后台] 系统后台时间到期，App 可能被挂起；请回到前台继续")
                self?.endBackgroundTask()
            }
        }
        if backgroundTask != .invalid {
            onLog?("[后台] 已申请后台运行时间，切后台/锁屏后继续（灵动岛显示进度）")
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

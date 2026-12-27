import Foundation
import UIKit
import UserNotifications
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

/// 后台继续执行管理器（build72）：演示视频导出 / 主题上传 / 固件刷写共用。
///
/// iOS 规则内能做的三层，缺一不可、也不夸大：
/// 1. `beginBackgroundTask` 断言：切后台/锁屏后系统给一段宽限时间（通常约 30 秒，
///    以 `backgroundTimeRemaining` 为准）继续跑；进入后台时重新申请，尽量把宽限
///    从切后台那一刻起算。
/// 2. `BGProcessingTask`：宽限到期或切后台时向系统登记，系统在合适时机（常为
///    充电/空闲时）唤醒 App 给一段 CPU 时间，处理器会等当前操作跑完或到期。
///    它不是即时续命，系统可能延后很久才给。
/// 3. 到期/被挂起时如实通知并留状态：操作本身不取消，回到前台后由各自的
///    续传/重试路径继续（主题上传链路断点续传、刷机 BEGIN 断点索引、
///    演示视频批次重试），而不是假装能无限后台。
///
/// 不需要新 entitlement：`processing` 后台模式与 BGTask 标识只是 Info.plist
/// 声明，自签/adhoc 包同样可用。最低 iOS 15.0 均支持。
@MainActor
final class BackgroundContinuationManager {
    static let shared = BackgroundContinuationManager()

    static let processingTaskIdentifier = "com.mios.flasher.background-continuation"

    /// Log sink wired by AppModel so background events land in the in-app log.
    var onLog: ((String) -> Void)?

    /// 当前正在后台保活的操作名（标题即键，如「导出演示视频」「主题上传」「固件刷写」）。
    private(set) var activeOperations: Set<String> = []
    /// BGProcessingTask 正在给 CPU 时间（演示视频批次等待逻辑据此判断可否继续渲染）。
    private(set) var isProcessingTaskActive = false

    private var assertion: UIBackgroundTaskIdentifier = .invalid
    private var didRegisterProcessingTask = false
    private var notificationRequested = false

    private init() {}

    var hasActiveOperation: Bool { !activeOperations.isEmpty }

    // MARK: - Registration (must happen before launch finishes)

    func registerProcessingTask() {
        #if canImport(BackgroundTasks)
        guard !didRegisterProcessingTask else { return }
        didRegisterProcessingTask = true
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.processingTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                self?.handleProcessingTask(processingTask)
            }
        }
        #endif
    }

    // MARK: - Operation lifecycle

    func begin(_ operation: String) {
        let wasEmpty = activeOperations.isEmpty
        activeOperations.insert(operation)
        requestNotificationAuthorizationIfNeeded()
        if wasEmpty {
            startAssertion(reason: "操作开始")
        }
    }

    func end(_ operation: String) {
        activeOperations.remove(operation)
        if activeOperations.isEmpty {
            endAssertion()
            cancelScheduledProcessingTask()
        }
    }

    /// scenePhase 切到后台/锁屏时调用：重新申请断言把宽限尽量拉满，并登记
    /// BGProcessingTask 作为宽限到期后的系统唤醒机会。
    func noteEnteredBackground() {
        guard hasActiveOperation else { return }
        // 旧断言可能已消耗一部分宽限；换新断言从切后台时刻重新起算。
        endAssertion()
        startAssertion(reason: "切后台")
        scheduleProcessingTask()
        let remaining = UIApplication.shared.backgroundTimeRemaining
        let remainingText = remaining > 3600 ? "充足" : "约 \(Int(remaining)) 秒"
        onLog?("[后台] 已进入后台/锁屏，后台宽限\(remainingText)，操作继续；宽限到期后系统可能挂起，已登记后台处理任务等待唤醒")
    }

    func noteReturnedToForeground() {
        guard hasActiveOperation else { return }
        onLog?("[后台] 已回到前台，操作状态以实际进度为准")
    }

    // MARK: - Background assertion

    private func startAssertion(reason: String) {
        guard assertion == .invalid else { return }
        assertion = UIApplication.shared.beginBackgroundTask(
            withName: "MiOSFlasher.backgroundContinuation"
        ) { [weak self] in
            // 过期处理必须尽快结束断言，否则系统直接杀进程。
            Task { @MainActor in
                self?.handleAssertionExpiration()
            }
        }
        if assertion != .invalid {
            onLog?("[后台] 已申请后台运行时间（\(reason)），切后台/锁屏后继续，灵动岛显示进度")
        } else {
            onLog?("[后台] 后台运行时间申请失败，切后台后系统可能很快挂起，请保持 App 在前台")
        }
    }

    private func endAssertion() {
        guard assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(assertion)
        assertion = .invalid
    }

    private func handleAssertionExpiration() {
        endAssertion()
        guard hasActiveOperation else { return }
        let names = activeOperations.sorted().joined(separator: "、")
        onLog?("[后台] 系统后台宽限到期，\(names)可能被挂起；已登记后台处理任务，回到 App 后将按续传/重试路径继续")
        scheduleProcessingTask()
        deliverNotification(
            title: "后台时间到期",
            body: "\(names)可能已暂停。回到 MIOS Flasher 将继续或确认实际状态，请勿断电、不要远离车机热点。")
    }

    // MARK: - BGProcessingTask

    private func scheduleProcessingTask() {
        #if canImport(BackgroundTasks)
        let request = BGProcessingTaskRequest(identifier: Self.processingTaskIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date()
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            onLog?("[后台] 后台处理任务登记失败：\(error.localizedDescription)（不影响前台继续）")
        }
        #endif
    }

    private func cancelScheduledProcessingTask() {
        #if canImport(BackgroundTasks)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingTaskIdentifier)
        #endif
    }

    #if canImport(BackgroundTasks)
    /// 系统唤醒时给一段 CPU 时间：等当前操作跑完（或系统到期）再交还。
    /// 操作本身跑在各自的 Task/线程上，这里只负责把进程留住。
    private func handleProcessingTask(_ task: BGProcessingTask) {
        guard hasActiveOperation else {
            task.setTaskCompleted(success: true)
            return
        }
        isProcessingTaskActive = true
        let names = activeOperations.sorted().joined(separator: "、")
        onLog?("[后台] 系统后台处理时间已到，继续推进：\(names)")
        var finished = false
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, !finished else { return }
                finished = true
                self.isProcessingTaskActive = false
                self.onLog?("[后台] 后台处理时间到期，操作可能再次挂起；回到 App 后继续")
                self.scheduleProcessingTask()
                task.setTaskCompleted(success: false)
            }
        }
        Task { @MainActor [weak self] in
            while let self, self.hasActiveOperation, !finished {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            guard let self, !finished else { return }
            finished = true
            self.isProcessingTaskActive = false
            task.setTaskCompleted(success: true)
        }
    }
    #endif

    // MARK: - Local notifications

    func requestNotificationAuthorizationIfNeeded() {
        guard !notificationRequested else { return }
        notificationRequested = true
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// 完成/失败/到期通知：仅在 App 不在前台时发，前台已有面板与横幅。
    func deliverNotificationIfBackgrounded(title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        deliverNotification(title: title, body: body)
    }

    private func deliverNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "mios.background.\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false))
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

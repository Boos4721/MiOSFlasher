import SwiftUI
import UIKit

/// 仅用于在启动完成前注册 BGProcessingTask（build72 后台继续导出/上传/刷机）。
final class MiOSFlasherAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundContinuationManager.shared.registerProcessingTask()
        // Killed-process recovery wiring (build72): a BGProcessingTask wake
        // resumes the demo-video checkpoint; assertion expiry pauses it at
        // the next batch. Upload/flash never auto-write from here.
        BackgroundContinuationManager.shared.onProcessingWake = {
            await TourVideoExporter.shared.resumeCheckpointForBackgroundWake()
        }
        BackgroundContinuationManager.shared.onAssertionExpiration = {
            TourVideoExporter.shared.requestPauseAtCheckpoint()
        }
        FlashLiveActivityController.shared.cleanupStaleActivities()
        return true
    }
}

@main
@MainActor
struct MiOSFlasherApp: App {
    @UIApplicationDelegateAdaptor(MiOSFlasherAppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
        }
    }
}

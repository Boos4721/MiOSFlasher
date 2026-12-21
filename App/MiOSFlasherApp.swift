import SwiftUI

@main
@MainActor
struct MiOSFlasherApp: App {
    @StateObject private var model = AppModel()

    init() {
        #if DEBUG
        GPSBackgroundSelfTest.runIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
        }
    }
}

#if DEBUG
/// Simulator-only harness: launched with -gps-background-selftest, it turns
/// background GPS recording on and starts a track, then logs a marker.
/// Exercises the exact toggle path that used to crash without the location
/// background mode. Never compiled into Release/Hotspot builds.
@MainActor
enum GPSBackgroundSelfTest {
    private static var recorder: LocationTrackRecorder?

    static func runIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-gps-background-selftest") else { return }
        let recorder = LocationTrackRecorder()
        self.recorder = recorder
        recorder.backgroundEnabled = true
        recorder.start()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            NSLog("GPS_SELFTEST_OK status=%d background=%@ points=%d error=%@",
                  recorder.authorizationStatus.rawValue,
                  recorder.backgroundEnabled ? "on" : "off",
                  recorder.points.count,
                  recorder.lastError ?? "none")
        }
    }
}
#endif

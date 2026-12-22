import Foundation
import CoreLocation
import MiOSFlasherCore

/// W2 路测 GPS 轨迹记录器（CoreLocation，when-in-use）。
///
/// 后台记录仅在用户主动开启「后台记录 GPS」时才会请求 `.authorizedAlways`，
/// 并需要在系统设置里允许「始终」定位；后台定位明显更耗电，界面文案已如实说明。
@MainActor
final class LocationTrackRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var points: [TelemetryGPSTrack.Point] = []
    @Published private(set) var lastError: String?
    @Published var backgroundEnabled = false {
        didSet { reapplyAuthorizationPolicy() }
    }

    private let manager = CLLocationManager()
    private var startDate: Date?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        authorizationStatus = manager.authorizationStatus
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    var statusText: String {
        switch authorizationStatus {
        case .authorizedAlways: return backgroundEnabled ? "已授权始终定位（可后台记录，较耗电）" : "已授权始终定位（仅前台）"
        case .authorizedWhenInUse: return "已授权使用期间定位（仅前台记录）"
        case .denied, .restricted: return "定位权限被拒绝，请在系统设置中允许"
        case .notDetermined: return "尚未请求定位权限"
        @unknown default: return "定位状态未知"
        }
    }

    func requestPermission() {
        #if DEBUG
        // 截图演示时不弹系统定位授权框，遮挡预览画面。
        if ProcessInfo.processInfo.environment["MIOS_UI_DEMO"] == "1" { return }
        #endif
        manager.requestWhenInUseAuthorization()
    }

    private static func policyAuthorization(for status: CLAuthorizationStatus) -> BackgroundLocationPolicy.Authorization {
        switch status {
        case .authorizedAlways: return .always
        case .authorizedWhenInUse: return .whenInUse
        case .denied, .restricted: return .deniedOrRestricted
        case .notDetermined: return .notDetermined
        @unknown default: return .deniedOrRestricted
        }
    }

    /// Applies the pure authorization policy. Background updates are only
    /// ever enabled under authorizedAlways, and Info.plist declares the
    /// location background mode that setting requires (without it iOS
    /// throws NSInternalInconsistencyException and crashes on toggle).
    private func reapplyAuthorizationPolicy() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MIOS_UI_DEMO"] == "1" { return }
        #endif
        let decision = BackgroundLocationPolicy.decide(
            authorization: Self.policyAuthorization(for: manager.authorizationStatus),
            backgroundEnabled: backgroundEnabled)
        if decision.requestWhenInUse {
            manager.requestWhenInUseAuthorization()
        }
        if decision.requestAlways {
            manager.requestAlwaysAuthorization()
        }
        manager.allowsBackgroundLocationUpdates = decision.allowsBackgroundUpdates
        manager.showsBackgroundLocationIndicator = decision.showsBackgroundIndicator
    }

    /// Start a track. `referenceDate` is the recording zero shared with the
    /// telemetry pipeline so GPS `t` and telemetry `t` line up.
    func start(referenceDate: Date? = nil) {
        lastError = nil
        points = []
        startDate = referenceDate ?? Date()
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            lastError = "定位权限被拒绝，无法记录 GPS 轨迹"
        default:
            startUpdates()
        }
    }

    private func startUpdates() {
        if backgroundEnabled {
            reapplyAuthorizationPolicy()
        }
        manager.startUpdatingLocation()
    }

    func stop() -> TelemetryGPSTrack {
        manager.stopUpdatingLocation()
        return TelemetryGPSTrack(points: points)
    }

    func reset() {
        manager.stopUpdatingLocation()
        points = []
        startDate = nil
        lastError = nil
    }

    /// Filter raw fixes: drop invalid/negative accuracy and stale cached fixes
    /// (older than 2 s before the recording zero). Returns nil when rejected.
    static func point(for location: CLLocation, referenceDate: Date) -> TelemetryGPSTrack.Point? {
        guard location.horizontalAccuracy >= 0 else { return nil }
        let rawT = location.timestamp.timeIntervalSince(referenceDate)
        guard rawT >= -2 else { return nil }
        return TelemetryGPSTrack.Point(t: max(0, rawT),
                                       latitude: location.coordinate.latitude,
                                       longitude: location.coordinate.longitude)
    }

    private func append(_ location: CLLocation) {
        guard let start = startDate,
              let point = Self.point(for: location, referenceDate: start) else { return }
        points.append(point)
        if points.count > TelemetryRecording.maxSamples {
            // Batch-remove 1024 so the UI does not re-publish on every fix.
            points.removeFirst(min(1024, points.count))
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            // Re-apply on every authorization change so a fresh "always"
            // grant enables background updates immediately (and a downgrade
            // in Settings turns them back off) instead of waiting for the
            // next start.
            self.reapplyAuthorizationPolicy()
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                if self.startDate != nil { self.startUpdates() }
            } else if status == .denied || status == .restricted {
                self.lastError = "定位权限被拒绝，无法记录 GPS 轨迹"
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fresh = locations
        Task { @MainActor in
            for location in fresh { self.append(location) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.lastError = message
        }
    }
}

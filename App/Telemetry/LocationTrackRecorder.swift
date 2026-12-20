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
        manager.requestWhenInUseAuthorization()
    }

    private func reapplyAuthorizationPolicy() {
        if backgroundEnabled {
            if manager.authorizationStatus == .authorizedWhenInUse {
                manager.requestAlwaysAuthorization()
            }
            manager.allowsBackgroundLocationUpdates = manager.authorizationStatus == .authorizedAlways
            manager.showsBackgroundLocationIndicator = true
        } else {
            manager.allowsBackgroundLocationUpdates = false
            manager.showsBackgroundLocationIndicator = false
        }
    }

    func start() {
        lastError = nil
        points = []
        startDate = Date()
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

    private func append(_ location: CLLocation) {
        guard let start = startDate else { return }
        let t = max(0, Date().timeIntervalSince(start))
        points.append(.init(t: t, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
        if points.count > TelemetryRecording.maxSamples { points.removeFirst() }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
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

import Foundation
import CoreBluetooth
import CoreLocation
import MiOSFlasherCore

/// 连接自查向导（build59）：采集系统状态组装 Core 快照，判定全在
/// `ConnectionSelfCheck.evaluate` 纯函数里；这里只做采集与 16869 实测。
/// 16869 探测复用主题通道（UDP 优先、TCP 兜底，hello 只读），并走
/// 现有 operation 互斥锁，其他操作进行中时跳过探测不抢占。

/// 定位权限采集/请求。单独持有 CLLocationManager，避免请求弹窗时
/// manager 被释放导致回调丢失。
@MainActor
final class ConnectionSelfCheckLocationProbe: NSObject, CLLocationManagerDelegate {
    static let shared = ConnectionSelfCheckLocationProbe()
    private let manager = CLLocationManager()
    var onAuthorizationChange: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    var authorization: ConnectionSelfCheck.LocationAuthorization {
        switch manager.authorizationStatus {
        case .authorizedAlways: return .always
        case .authorizedWhenInUse: return .whenInUse
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    var servicesEnabled: Bool { CLLocationManager.locationServicesEnabled() }

    func requestWhenInUse() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MIOS_UI_DEMO"] == "1" { return }
        #endif
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.onAuthorizationChange?() }
    }
}

@MainActor
extension AppModel {

    func openConnectionSelfCheck() {
        showConnectionSelfCheck = true
        runConnectionSelfCheck()
    }

    func requestSelfCheckLocationPermission() {
        let probe = ConnectionSelfCheckLocationProbe.shared
        probe.onAuthorizationChange = { [weak self] in
            self?.refreshConnectionSelfCheckItems()
        }
        probe.requestWhenInUse()
    }

    /// 不做 16869 探测、只按当前已知状态刷新清单（定位授权变化等场景）。
    func refreshConnectionSelfCheckItems() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        let portState: ConnectionSelfCheck.ThemePortState
        if let existing = connectionSelfCheckItems.first(where: { $0.kind == .themePort }),
           existing.status == .pass, !host.isEmpty {
            // 保留上次实测通过结论，避免授权回调把通过项刷回未验证。
            portState = .reachable(target: host, transport: "上次实测")
        } else {
            portState = host.isEmpty ? .noTarget : .skippedBusy(reason: "尚未实测")
        }
        connectionSelfCheckItems = ConnectionSelfCheck.evaluate(
            selfCheckSnapshot(themePort: portState))
        connectionSelfCheckCheckedAt = Date()
    }

    func runConnectionSelfCheck() {
        guard !connectionSelfCheckRunning else { return }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        // 先出清单（16869 标为检测中），探测回来再刷新，避免整页空白等待。
        connectionSelfCheckItems = ConnectionSelfCheck.evaluate(
            selfCheckSnapshot(themePort: host.isEmpty ? .noTarget : .probing(target: host)))
        connectionSelfCheckCheckedAt = Date()
        guard !host.isEmpty else { return }
        guard beginOperation(.wifi) else {
            let reason = conflictReason(for: .wifi) ?? "其他操作进行中"
            connectionSelfCheckItems = ConnectionSelfCheck.evaluate(
                selfCheckSnapshot(themePort: .skippedBusy(reason: reason)))
            log("[自查] 16869 探测跳过：\(reason)")
            return
        }
        connectionSelfCheckRunning = true
        log("[自查] 开始连接自查，探测 \(host):16869 ...")
        Task {
            let outcome: Result<String, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let label = client.transportLabel
                    client.close()
                    return .success(label)
                } catch {
                    return .failure(FailureMessage(message: error.localizedDescription))
                }
            }.value
            self.connectionSelfCheckRunning = false
            self.endOperation(.wifi)
            let portState: ConnectionSelfCheck.ThemePortState
            switch outcome {
            case .success(let label):
                portState = .reachable(target: host, transport: label)
            case .failure(let failure):
                portState = .unreachable(target: host, detail: failure.message)
            }
            self.connectionSelfCheckItems = ConnectionSelfCheck.evaluate(
                self.selfCheckSnapshot(themePort: portState))
            self.connectionSelfCheckCheckedAt = Date()
            let summary = ConnectionSelfCheck.summary(of: self.connectionSelfCheckItems)
            self.log("[自查] 完成：通过 \(summary.passCount) / 警告 \(summary.warningCount) / 未通过 \(summary.failCount)")
        }
    }

    private func selfCheckSnapshot(themePort: ConnectionSelfCheck.ThemePortState)
        -> ConnectionSelfCheck.Snapshot {
        let location = ConnectionSelfCheckLocationProbe.shared
        return ConnectionSelfCheck.Snapshot(
            bluetoothState: Self.selfCheckBluetoothState(bluetoothManagerState),
            bluetoothAuthorization: Self.selfCheckBluetoothAuthorization(),
            locationServicesEnabled: location.servicesEnabled,
            locationAuthorization: location.authorization,
            hotspot: ConnectionSelfCheck.hotspotJoinState(
                wifiAddress: NetworkInfo.wifiIPv4Address(), targetIP: tftIP),
            themePort: themePort,
            hasRememberedVehicle: rememberedVehicleSerial != nil,
            savedKeyCount: savedKeyCount,
            authenticated: authenticated)
    }

    private static func selfCheckBluetoothState(_ state: CBManagerState)
        -> ConnectionSelfCheck.BluetoothState {
        switch state {
        case .poweredOn: return .poweredOn
        case .poweredOff: return .poweredOff
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        case .resetting: return .resetting
        default: return .unknown
        }
    }

    private static func selfCheckBluetoothAuthorization()
        -> ConnectionSelfCheck.Authorization {
        switch CBCentralManager.authorization {
        case .allowedAlways: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    /// 自查清单的一键修复：全部复用现有 AppModel 方法。
    func performSelfCheckFix(_ action: ConnectionSelfCheck.FixAction) {
        switch action {
        case .none:
            break
        case .openAppSettings:
            openAppSettings()
        case .openWifiSettings:
            openWifiSettings()
        case .scanVehicles:
            showConnectionSelfCheck = false
            if !scanning { toggleScan() }
        case .readWifiInfo:
            showConnectionSelfCheck = false
            readWifiInfo()
        case .joinHotspot:
            showConnectionSelfCheck = false
            joinHotspot()
        case .recheck:
            runConnectionSelfCheck()
        case .requestLocation:
            requestSelfCheckLocationPermission()
        case .pairVehicle:
            showConnectionSelfCheck = false
            pair()
        }
    }
}

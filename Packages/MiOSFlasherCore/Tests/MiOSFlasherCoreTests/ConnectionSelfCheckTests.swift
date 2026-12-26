import XCTest
@testable import MiOSFlasherCore

final class ConnectionSelfCheckTests: XCTestCase {
    private func snapshot(
        bluetoothState: ConnectionSelfCheck.BluetoothState = .poweredOn,
        bluetoothAuthorization: ConnectionSelfCheck.Authorization = .authorized,
        locationServicesEnabled: Bool = true,
        locationAuthorization: ConnectionSelfCheck.LocationAuthorization = .always,
        hotspot: ConnectionSelfCheck.HotspotJoinState = .joinedSameSubnet(wifiAddress: "192.168.1.20", target: "192.168.1.1"),
        themePort: ConnectionSelfCheck.ThemePortState = .reachable(target: "192.168.1.1", transport: "UDP"),
        hasRememberedVehicle: Bool = true,
        savedKeyCount: Int = 1,
        authenticated: Bool = false
    ) -> ConnectionSelfCheck.Snapshot {
        ConnectionSelfCheck.Snapshot(
            bluetoothState: bluetoothState,
            bluetoothAuthorization: bluetoothAuthorization,
            locationServicesEnabled: locationServicesEnabled,
            locationAuthorization: locationAuthorization,
            hotspot: hotspot,
            themePort: themePort,
            hasRememberedVehicle: hasRememberedVehicle,
            savedKeyCount: savedKeyCount,
            authenticated: authenticated)
    }

    private func item(_ kind: ConnectionSelfCheck.Kind,
                      _ s: ConnectionSelfCheck.Snapshot) -> ConnectionSelfCheck.Item {
        ConnectionSelfCheck.evaluate(s).first { $0.kind == kind }!
    }

    func testAllPass() {
        let items = ConnectionSelfCheck.evaluate(snapshot())
        XCTAssertEqual(items.count, 6)
        XCTAssertEqual(items.map(\.kind), ConnectionSelfCheck.Kind.allCases)
        XCTAssertTrue(items.allSatisfy { $0.status == .pass })
        let summary = ConnectionSelfCheck.summary(of: items)
        XCTAssertEqual(summary.passCount, 6)
        XCTAssertEqual(summary.failCount, 0)
    }

    func testBluetoothDeniedBeatsPoweredOn() {
        let it = item(.bluetooth, snapshot(bluetoothAuthorization: .denied))
        XCTAssertEqual(it.status, .fail)
        XCTAssertEqual(it.fixAction, .openAppSettings)
    }

    func testBluetoothOffFailsAndNotDeterminedWarns() {
        XCTAssertEqual(item(.bluetooth, snapshot(bluetoothState: .poweredOff)).status, .fail)
        let nd = item(.bluetooth, snapshot(bluetoothAuthorization: .notDetermined))
        XCTAssertEqual(nd.status, .warning)
        XCTAssertEqual(nd.fixAction, .scanVehicles)
        XCTAssertEqual(item(.bluetooth, snapshot(bluetoothState: .resetting)).status, .warning)
        XCTAssertEqual(item(.bluetooth, snapshot(bluetoothState: .unsupported)).status, .fail)
    }

    func testLocationNeverFails() {
        for auth in [ConnectionSelfCheck.LocationAuthorization.denied, .restricted, .notDetermined] {
            XCTAssertEqual(item(.location, snapshot(locationAuthorization: auth)).status, .warning, "\(auth)")
        }
        XCTAssertEqual(item(.location, snapshot(locationServicesEnabled: false)).status, .warning)
        XCTAssertEqual(item(.location, snapshot(locationAuthorization: .whenInUse)).status, .pass)
        XCTAssertEqual(item(.location, snapshot(locationAuthorization: .notDetermined)).fixAction, .requestLocation)
        XCTAssertEqual(item(.location, snapshot(locationAuthorization: .denied)).fixAction, .openAppSettings)
    }

    func testLocalNetworkInferredFromPort() {
        XCTAssertEqual(item(.localNetwork, snapshot()).status, .pass)
        let unreachableJoined = snapshot(themePort: .unreachable(target: "192.168.1.1", detail: "超时"))
        XCTAssertEqual(item(.localNetwork, unreachableJoined).status, .warning)
        XCTAssertTrue(item(.localNetwork, unreachableJoined).detail.contains("本地网络"))
        let noTarget = snapshot(hotspot: .noTarget, themePort: .noTarget)
        XCTAssertEqual(item(.localNetwork, noTarget).status, .warning)
    }

    func testHotspotStates() {
        XCTAssertEqual(item(.hotspotJoin, snapshot(hotspot: .noTarget)).status, .warning)
        XCTAssertEqual(item(.hotspotJoin, snapshot(hotspot: .noTarget)).fixAction, .readWifiInfo)
        let other = item(.hotspotJoin, snapshot(
            hotspot: .wifiOtherSubnet(wifiAddress: "192.168.0.20", target: "192.168.1.1")))
        XCTAssertEqual(other.status, .fail)
        XCTAssertEqual(other.fixAction, .joinHotspot)
        XCTAssertEqual(item(.hotspotJoin, snapshot(
            hotspot: .noWifiAddress(target: "192.168.1.1"))).status, .fail)
    }

    func testThemePortStates() {
        XCTAssertEqual(item(.themePort, snapshot(themePort: .noTarget)).status, .warning)
        XCTAssertEqual(item(.themePort, snapshot(
            themePort: .probing(target: "192.168.1.1"))).status, .warning)
        XCTAssertEqual(item(.themePort, snapshot(
            themePort: .skippedBusy(reason: "刷机进行中"))).status, .warning)
        let joinedDown = item(.themePort, snapshot(
            themePort: .unreachable(target: "192.168.1.1", detail: "超时")))
        XCTAssertEqual(joinedDown.status, .fail)
        XCTAssertEqual(joinedDown.fixAction, .recheck)
        let notJoinedDown = item(.themePort, snapshot(
            hotspot: .noWifiAddress(target: "192.168.1.1"),
            themePort: .unreachable(target: "192.168.1.1", detail: "超时")))
        XCTAssertEqual(notJoinedDown.fixAction, .joinHotspot)
    }

    func testRememberedVehicleStates() {
        XCTAssertEqual(item(.rememberedVehicle, snapshot(authenticated: true)).status, .pass)
        XCTAssertEqual(item(.rememberedVehicle, snapshot()).status, .pass)
        let rememberedNoKey = item(.rememberedVehicle, snapshot(savedKeyCount: 0))
        XCTAssertEqual(rememberedNoKey.status, .warning)
        XCTAssertEqual(rememberedNoKey.fixAction, .pairVehicle)
        XCTAssertEqual(item(.rememberedVehicle, snapshot(hasRememberedVehicle: false)).status, .warning)
        let fresh = item(.rememberedVehicle, snapshot(hasRememberedVehicle: false, savedKeyCount: 0))
        XCTAssertEqual(fresh.status, .warning)
        XCTAssertEqual(fresh.fixAction, .scanVehicles)
    }

    func testSummaryHeadlinePrioritizesFail() {
        let items = ConnectionSelfCheck.evaluate(snapshot(bluetoothState: .poweredOff))
        let summary = ConnectionSelfCheck.summary(of: items)
        XCTAssertEqual(summary.failCount, 1)
        XCTAssertTrue(summary.headline.contains("未通过"))
    }

    func testSameSubnet24() {
        XCTAssertTrue(ConnectionSelfCheck.sameSubnet24("192.168.1.20", "192.168.1.1"))
        XCTAssertFalse(ConnectionSelfCheck.sameSubnet24("192.168.0.20", "192.168.1.1"))
        XCTAssertFalse(ConnectionSelfCheck.sameSubnet24("192.168.1", "192.168.1.1"))
        XCTAssertFalse(ConnectionSelfCheck.sameSubnet24("abc", "192.168.1.1"))
        XCTAssertFalse(ConnectionSelfCheck.sameSubnet24("192.168.1.300", "192.168.1.1"))
        XCTAssertFalse(ConnectionSelfCheck.sameSubnet24("", "192.168.1.1"))
    }

    func testHotspotJoinStateAssembly() {
        XCTAssertEqual(ConnectionSelfCheck.hotspotJoinState(wifiAddress: nil, targetIP: ""),
                       .noTarget)
        XCTAssertEqual(ConnectionSelfCheck.hotspotJoinState(wifiAddress: nil, targetIP: "192.168.1.1"),
                       .noWifiAddress(target: "192.168.1.1"))
        XCTAssertEqual(ConnectionSelfCheck.hotspotJoinState(wifiAddress: "192.168.1.9", targetIP: " 192.168.1.1 "),
                       .joinedSameSubnet(wifiAddress: "192.168.1.9", target: "192.168.1.1"))
        XCTAssertEqual(ConnectionSelfCheck.hotspotJoinState(wifiAddress: "10.0.0.9", targetIP: "192.168.1.1"),
                       .wifiOtherSubnet(wifiAddress: "10.0.0.9", target: "192.168.1.1"))
    }
}

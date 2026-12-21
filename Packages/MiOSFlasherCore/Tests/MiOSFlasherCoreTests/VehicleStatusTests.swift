import XCTest
@testable import MiOSFlasherCore

final class VehicleStatusTests: XCTestCase {
    private func row(_ snapshot: VehicleStatusSnapshot, _ id: String) throws -> VehicleStatusRow {
        try XCTUnwrap(snapshot.row(id: id), "missing row \(id)")
    }

    func testMaskedSerialAndM3Catalog() {
        XCTAssertEqual(VehicleStatusBuilder.maskedSerial("2PDE1234567890"), "2PDE******7890")
        XCTAssertNil(VehicleStatusBuilder.maskedSerial(nil))
        XCTAssertEqual(VehicleStatusBuilder.maskedSerial("23DG"), "已隐藏")
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: "23DG0000000001"), "M3")
    }

    func testFullSnapshotFormatsVerifiedReadings() throws {
        let sample = TelemetrySample(t: 0,
                                     speedKmh: 12.5,
                                     gear: "P",
                                     gearCode: 0,
                                     batteryPercent: 89,
                                     turnLeft: false,
                                     turnRight: true,
                                     hazard: false,
                                     beamOn: true,
                                     charging: false,
                                     voltageV: 72.4,
                                     motorTempC: 31,
                                     odometerKm: 1234.5,
                                     tripKm: 12.34)
        let input = VehicleStatusInput(capturedAt: Date(timeIntervalSince1970: 0),
                                       authenticated: true,
                                       hasIdentity: true,
                                       bluetoothReady: true,
                                       statusText: "已认证连接 (Encryption2 就绪)",
                                       serial: "2PDE1234567890",
                                       savedKeyOnVehicle: true,
                                       tftVersionRaw: NinebotVersion.tft215Raw,
                                       disVersionRaw: 0x0105,
                                       rssi: -52,
                                       encryptionHeadroom: 60000,
                                       sample: sample,
                                       sampleAgeSeconds: 0,
                                       verifiedFields: TelemetryRegisterCandidate.Field.allCases,
                                       missingFields: [],
                                       activeSlot: 0,
                                       activeSlotTitle: "EVA 战术蜂窝",
                                       wifiSSID: "Ninebot-TFT-2A7C",
                                       wifiIP: "192.168.1.1",
                                       wifiPort: 16868,
                                       wifiStatus: "Wi-Fi 通道已就绪",
                                       sourceLabel: "本次只读探测")
        let snapshot = VehicleStatusBuilder.build(input)

        XCTAssertEqual(snapshot.headline, "MzMIX 2025")
        XCTAssertTrue(snapshot.subheadline.contains("电量 89%"))
        XCTAssertFalse(snapshot.isStale)
        XCTAssertEqual(snapshot.verifiedFieldCount, TelemetryRegisterCandidate.Field.allCases.count)
        XCTAssertEqual(snapshot.missingFieldCount, 0)
        XCTAssertEqual(try row(snapshot, "battery").value, "89%")
        XCTAssertEqual(try row(snapshot, "gear").value, "P/H")
        XCTAssertEqual(try row(snapshot, "speed").value, "12.5 km/h")
        XCTAssertEqual(try row(snapshot, "tftVersion").value, "2.5.15")
        XCTAssertEqual(try row(snapshot, "tftVersion").tone, .good)
        XCTAssertEqual(try row(snapshot, "disVersion").value, "1.0.5")
        XCTAssertEqual(try row(snapshot, "rssi").detail, "信号良好")
        XCTAssertEqual(try row(snapshot, "activeTheme").value, "#0 · EVA 战术蜂窝")
        XCTAssertEqual(try row(snapshot, "serial").value, "2PDE******7890")
    }

    func testInvalidReadingsBecomeUnreadAndStaleIsMarked() throws {
        let sample = TelemetrySample(t: 0,
                                     speedKmh: 999,
                                     gear: nil,
                                     gearCode: 9,
                                     batteryPercent: 255,
                                     charging: true,
                                     voltageV: 72.0)
        let input = VehicleStatusInput(authenticated: true,
                                       hasIdentity: true,
                                       bluetoothReady: true,
                                       serial: "23DG0000000001",
                                       tftVersionRaw: 0x0250,
                                       rssi: -95,
                                       encryptionHeadroom: 100,
                                       sample: sample,
                                       sampleAgeSeconds: 9,
                                       sourceLabel: "实时副仪表采样")
        let snapshot = VehicleStatusBuilder.build(input)

        XCTAssertEqual(snapshot.headline, "M3")
        XCTAssertTrue(snapshot.isStale)
        XCTAssertEqual(try row(snapshot, "battery").value, "未读取")
        XCTAssertEqual(try row(snapshot, "speed").value, "未读取")
        XCTAssertEqual(try row(snapshot, "gear").value, "未读取")
        XCTAssertEqual(try row(snapshot, "tftVersion").tone, .bad)
        XCTAssertEqual(try row(snapshot, "rssi").tone, .bad)
        XCTAssertEqual(try row(snapshot, "headroom").tone, .warning)
        XCTAssertEqual(try row(snapshot, "freshness").tone, .warning)
        let missing = try row(snapshot, "missingRegisters")
        XCTAssertTrue(missing.detail?.contains("电量") == true)
        XCTAssertTrue(missing.detail?.contains("速度") == true)
        XCTAssertTrue(missing.detail?.contains("档位") == true)
    }

    func testNotConnectedSnapshotDoesNotInventReadings() throws {
        let snapshot = VehicleStatusBuilder.build(VehicleStatusInput(bluetoothReady: true))

        XCTAssertEqual(snapshot.headline, "未连接车辆")
        XCTAssertEqual(try row(snapshot, "connection").value, "未连接")
        XCTAssertEqual(try row(snapshot, "battery").value, "未读取")
        XCTAssertEqual(try row(snapshot, "activeTheme").value, "未读取")
        XCTAssertEqual(snapshot.verifiedFieldCount, 0)
        XCTAssertEqual(snapshot.missingFieldCount, TelemetryRegisterCandidate.Field.allCases.count)
    }

    func testBuiltinActiveThemeAndWifiTarget() throws {
        let input = VehicleStatusInput(authenticated: true,
                                       hasIdentity: true,
                                       bluetoothReady: true,
                                       serial: "2PDE1234567890",
                                       activeSlot: MthClient.builtinSlot,
                                       wifiIP: "192.168.1.1",
                                       wifiPort: 16868,
                                       wifiStatus: "Wi-Fi 通道状态: 待建立")
        let snapshot = VehicleStatusBuilder.build(input)

        XCTAssertEqual(try row(snapshot, "activeTheme").value, "内置主题")
        XCTAssertEqual(try row(snapshot, "wifi").value, "192.168.1.1:16868")
    }
}

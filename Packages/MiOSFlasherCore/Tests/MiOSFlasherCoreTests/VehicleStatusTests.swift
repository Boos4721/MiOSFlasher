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

    // MARK: - 乐干面只读寄存器解码

    func testCapacityDecodeU16AndU32() {
        // 20000 mAh (u16) -> 20.0 Ah
        XCTAssertEqual(VehicleInfoRegisterDecoder.capacityAh(bytes: [0x20, 0x4E]), 20.0)
        // 100000 mAh (u32) -> 100.0 Ah
        XCTAssertEqual(VehicleInfoRegisterDecoder.capacityAh(bytes: [0xA0, 0x86, 0x01, 0x00]), 100.0)
        XCTAssertNil(VehicleInfoRegisterDecoder.capacityAh(bytes: [0x00, 0x00]))
        XCTAssertNil(VehicleInfoRegisterDecoder.capacityAh(bytes: [0x01]))
        XCTAssertNil(VehicleInfoRegisterDecoder.capacityAh(bytes: []))
    }

    func testBatteryVoltageAndDashBatteryGuards() {
        // 5420 * 0.01 = 54.2 V
        XCTAssertEqual(VehicleInfoRegisterDecoder.batteryVoltageV(bytes: [0x2C, 0x15]), 54.2)
        XCTAssertNil(VehicleInfoRegisterDecoder.batteryVoltageV(bytes: [0x00, 0x00]))
        // 25000 * 0.01 = 250 V > 200 -> 不合理
        XCTAssertNil(VehicleInfoRegisterDecoder.batteryVoltageV(bytes: [0xA8, 0x61]))
        XCTAssertEqual(VehicleInfoRegisterDecoder.dashBatteryPercent(bytes: [86, 0]), 86)
        XCTAssertNil(VehicleInfoRegisterDecoder.dashBatteryPercent(bytes: [101, 0]))
    }

    func testVersionAndProfileDecode() {
        XCTAssertEqual(VehicleInfoRegisterDecoder.versionRaw(bytes: [0x46, 0x02]), 0x0246)
        XCTAssertNil(VehicleInfoRegisterDecoder.versionRaw(bytes: [0, 0]))
        XCTAssertEqual(VehicleInfoRegisterDecoder.profileRaw(bytes: [2]), 2)
        XCTAssertNil(VehicleInfoRegisterDecoder.profileRaw(bytes: []))
        // DIS 2.4.6 的 nibble 打包形态
        XCTAssertEqual(NinebotVersion.format(0x0246), "2.4.6")
    }

    func testAssembleRemainingCapacityCrossGuard() {
        // 总容量 20.0 Ah，剩余 17.8 Ah -> 有效，剩余百分比 89%
        let ok = VehicleInfoRegisterDecoder.assemble(responses: [
            .totalCapacity: [0x20, 0x4E],
            .remainingCapacity: [0x88, 0x45],
            .batteryVoltage: [0x2C, 0x15],
            .dashBattery: [89, 0],
            .profile: [2],
            .dashVersion: [0x05, 0x01],
            .colorScreenVersion: [0x01, 0x02],
            .centralVersion: [0x02, 0x03],
        ])
        XCTAssertEqual(ok.totalCapacityAh, 20.0)
        XCTAssertEqual(ok.remainingCapacityAh, 17.8)
        XCTAssertEqual(ok.remainingPercent ?? 0, 89.0, accuracy: 0.001)
        XCTAssertEqual(ok.batteryVoltageV, 54.2)
        XCTAssertEqual(ok.dashBatteryPercent, 89)
        XCTAssertEqual(ok.profileRaw, 2)
        XCTAssertEqual(ok.dashVersionRaw, 0x0105)
        XCTAssertEqual(ok.answeredFields.count, VehicleInfoField.allCases.count)

        // 剩余 25.0 Ah > 总容量 20.0 * 1.05 -> 语义不符，作废
        let bad = VehicleInfoRegisterDecoder.assemble(responses: [
            .totalCapacity: [0x20, 0x4E],
            .remainingCapacity: [0xA8, 0x61],
        ])
        XCTAssertNil(bad.remainingCapacityAh)
        XCTAssertFalse(bad.answeredFields.contains(.remainingCapacity))
        XCTAssertNil(bad.remainingPercent)
    }

    func testBuilderInfoRows() throws {
        let readings = VehicleInfoReadings(totalCapacityAh: 20.0,
                                           remainingCapacityAh: 17.8,
                                           batteryVoltageV: 54.2,
                                           dashBatteryPercent: 89,
                                           profileRaw: 2,
                                           dashVersionRaw: 0x0105,
                                           colorScreenVersionRaw: 0x0201,
                                           centralVersionRaw: 0x0302,
                                           answeredFields: VehicleInfoField.allCases)
        let input = VehicleStatusInput(authenticated: true,
                                       hasIdentity: true,
                                       bluetoothReady: true,
                                       serial: "23DG0000000001",
                                       infoReadings: readings)
        let snapshot = VehicleStatusBuilder.build(input)
        XCTAssertEqual(try row(snapshot, "totalCapacity").value, "20.00 Ah")
        XCTAssertEqual(try row(snapshot, "remainingCapacity").value, "17.80 Ah")
        XCTAssertTrue(try row(snapshot, "remainingCapacity").detail?.contains("89%") == true)
        XCTAssertEqual(try row(snapshot, "voltage").value, "54.2 V")
        XCTAssertEqual(try row(snapshot, "dashBattery").value, "89%")
        XCTAssertEqual(try row(snapshot, "profile").value, "模式 2")
        XCTAssertEqual(try row(snapshot, "dashVersion").value, "1.0.5")
        XCTAssertEqual(try row(snapshot, "colorScreenVersion").value, "2.0.1")
        XCTAssertEqual(try row(snapshot, "centralVersion").value, "3.0.2")
        XCTAssertTrue(try row(snapshot, "centralVersion").detail?.contains("0x0302") == true)
    }

    func testHistoryAppendTrimAndSeries() {
        var entries: [VehicleInfoHistoryEntry] = []
        for i in 0..<5 {
            entries = VehicleInfoHistory.appending(
                VehicleInfoHistoryEntry(at: Date(timeIntervalSince1970: Double(i)),
                                        vehicleKey: "23DG******0001",
                                        socPercent: Double(90 - i),
                                        voltageV: i == 2 ? nil : 54.0,
                                        remainingCapacityAh: nil),
                to: entries, limit: 3)
        }
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.first?.socPercent, 88)
        XCTAssertEqual(VehicleInfoHistory.series(entries) { $0.socPercent }, [88, 87, 86])
        XCTAssertEqual(VehicleInfoHistory.series(entries) { $0.voltageV }, [54.0, 54.0])
        // 按车过滤
        let other = VehicleInfoHistoryEntry(at: Date(timeIntervalSince1970: 99),
                                            vehicleKey: "2PDE******7890",
                                            socPercent: 50, voltageV: 60, remainingCapacityAh: nil)
        let mixed = entries + [other]
        XCTAssertEqual(VehicleInfoHistory.entries(for: "23DG0000000001", in: mixed).count, 3)
        // Codable 往返
        let data = try? JSONEncoder().encode(entries)
        let decoded = data.flatMap { try? JSONDecoder().decode([VehicleInfoHistoryEntry].self, from: $0) }
        XCTAssertEqual(decoded, entries)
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

    func testSnapshotCodableRoundTripAndCachedLastConnected() throws {
        let captured = Date(timeIntervalSince1970: 1_700_000_000)
        let input = VehicleStatusInput(capturedAt: captured,
                                       authenticated: true,
                                       hasIdentity: true,
                                       bluetoothReady: true,
                                       serial: "2PDE0000000001",
                                       tftVersionRaw: NinebotVersion.tft215Raw,
                                       disVersionRaw: 0x0105,
                                       sourceLabel: "本次只读探测")
        let snapshot = VehicleStatusBuilder.build(input)
        XCTAssertFalse(snapshot.isCachedLastConnected)

        // 落盘缓存往返：解码后与原快照完全一致（SN 只存脱敏值）。
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(VehicleStatusSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("2PDE0000000001"))

        // 缓存展示态：来源标注缓存、标记过期，捕获时间与读数不变。
        let cached = decoded.asCachedLastConnected()
        XCTAssertTrue(cached.isCachedLastConnected)
        XCTAssertTrue(cached.isStale)
        XCTAssertEqual(cached.capturedAt, captured)
        XCTAssertEqual(cached.headline, snapshot.headline)
        XCTAssertEqual(cached.sections, snapshot.sections)
        XCTAssertEqual(cached.verifiedFieldCount, snapshot.verifiedFieldCount)
    }
}

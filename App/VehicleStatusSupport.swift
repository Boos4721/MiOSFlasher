import Foundation
import MiOSFlasherCore

/// 只读车况页（build47）：汇总连接、版本、链路与只读遥测采样。
/// 全程只读：版本/RSSI/候选寄存器/主题目录均只读取，绝不写入车辆。
@MainActor
extension AppModel {

    func openVehicleStatus() {
        loadVehicleInfoHistoryIfNeeded()
        restoreCachedVehicleStatusIfNeeded()
        showVehicleStatus = true
        refreshVehicleStatus()
    }

    // MARK: - 上次连接车辆信息缓存（build55）

    private static var vehicleStatusCacheURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("vehicle-status-last.json")
    }

    /// 未连接且当前无实时快照时，恢复上次连接车辆的落盘快照（标注缓存与捕获时间）。
    /// 已有实时快照不覆盖；无缓存保持原空状态。
    func restoreCachedVehicleStatusIfNeeded() {
        guard vehicleStatusSnapshot == nil, !authenticated,
              let url = AppModel.vehicleStatusCacheURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(VehicleStatusSnapshot.self, from: data) else {
            return
        }
        vehicleStatusSnapshot = decoded.asCachedLastConnected()
    }

    /// 认证只读刷新成功后落盘快照，供下次未连接时展示。快照内 SN 已脱敏。
    private func cacheVehicleStatusSnapshot(_ snapshot: VehicleStatusSnapshot) {
        guard let url = AppModel.vehicleStatusCacheURL,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func refreshVehicleStatus() {
        guard !vehicleStatusRefreshing else { return }
        vehicleStatusRefreshing = true
        vehicleStatusError = nil
        let requestID = UUID()
        vehicleStatusRequestID = requestID
        log("[车况] 开始只读刷新")
        Task {
            let result = await collectVehicleStatusSnapshot()
            guard self.vehicleStatusRequestID == requestID else { return }
            if result.cacheable {
                // 认证探测成功：显示实时快照并落盘为「上次连接」缓存。
                self.vehicleStatusSnapshot = result.snapshot
                self.cacheVehicleStatusSnapshot(result.snapshot)
            } else if !self.authenticated, let cached = self.vehicleStatusSnapshot, cached.isCachedLastConnected {
                // 未连接：保留上次连接缓存，不被空的未连接快照覆盖。
            } else {
                self.vehicleStatusSnapshot = result.snapshot
            }
            self.vehicleStatusRefreshing = false
            let shown = self.vehicleStatusSnapshot ?? result.snapshot
            self.log("[车况] 只读刷新完成：\(shown.headline) · 已验证字段 \(shown.verifiedFieldCount) · 未应答 \(shown.missingFieldCount)")
        }
    }

    /// 下拉刷新用：发起刷新并等待结束，让系统刷新指示器覆盖整个过程。
    func refreshVehicleStatusAndWait() async {
        refreshVehicleStatus()
        while vehicleStatusRefreshing && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func collectVehicleStatusSnapshot() async -> (snapshot: VehicleStatusSnapshot, cacheable: Bool) {
        let capturedAt = Date()
        var tftVersion = tftVersionRaw
        var disVersion = disVersionRaw
        var rssi: Int?
        var headroom: Int?
        var sample: TelemetrySample?
        var sampleAge: Double?
        var verified: [TelemetryRegisterCandidate.Field] = []
        var missing: [TelemetryRegisterCandidate.Field] = []
        var source = "本次只读探测"
        var readings: VehicleInfoReadings?

        // 刷写/主题传输进行中不探测 BLE，避免与正在进行的操作抢占链路。
        let canProbe = authenticated && !flashing && !themeBusy && operation == .idle
        if canProbe {
            let versions = await telemetryVehicleSession.probeVersions()
            if let fresh = versions.tft {
                tftVersion = fresh
                tftVersionRaw = fresh
            }
            if let fresh = versions.dis {
                disVersion = fresh
                disVersionRaw = fresh
            }
            rssi = await telemetryVehicleSession.readRSSI()
            headroom = await telemetryVehicleSession.encryptionCounterHeadroom()

            if telemetryPipeline.mode != .idle {
                // 录制/实时副仪表进行中：直接使用当前采样，不额外发 BLE 请求。
                sample = telemetryPipeline.latestSample
                sampleAge = telemetryPipeline.lastSampleAt.map { capturedAt.timeIntervalSince($0) }
                verified = telemetryPipeline.probeResult?.verifiedFields ?? []
                missing = telemetryPipeline.probeResult?.missing ?? []
                source = telemetryPipeline.mode == .live ? "实时副仪表采样" : "遥测录制采样"
            } else {
                let probe = await AppModel.probeVehicleStatusSample(session: telemetryVehicleSession)
                sample = probe.sample
                verified = probe.result.verifiedFields
                missing = probe.result.missing
                sampleAge = sample == nil ? nil : 0
                source = "本次只读探测"
                // 乐干面只读寄存器（容量/电池电压/仪表电量/版本/骑行模式）：
                // 仅在无录制抢占时顺带读取，全部只读。
                readings = await AppModel.probeVehicleInfoReadings(session: telemetryVehicleSession)
            }
        } else if authenticated {
            sample = telemetryPipeline.latestSample
            sampleAge = telemetryPipeline.lastSampleAt.map { capturedAt.timeIntervalSince($0) }
            verified = telemetryPipeline.probeResult?.verifiedFields ?? []
            missing = telemetryPipeline.probeResult?.missing ?? []
            source = "已知状态（操作进行中，未探测）"
            vehicleStatusError = "刷写/主题传输进行中，车况页只显示已知状态，未发起新的车辆探测。"
        } else {
            source = identity == nil ? "未连接" : "连接信息（未认证）"
            missing = TelemetryRegisterCandidate.Field.allCases
        }

        let slot = await resolveActiveSlotForVehicleStatus()
        let input = VehicleStatusInput(capturedAt: capturedAt,
                                       authenticated: authenticated,
                                       hasIdentity: identity != nil,
                                       scanning: scanning,
                                       bluetoothReady: bluetoothReady,
                                       statusText: statusText,
                                       serial: identity?.serial,
                                       modelName: identity?.modelName,
                                       savedKeyOnVehicle: identity?.savedKeyOnVehicle,
                                       tftVersionRaw: tftVersion,
                                       disVersionRaw: disVersion,
                                       rssi: rssi,
                                       encryptionHeadroom: headroom,
                                       sample: sample,
                                       sampleAgeSeconds: sampleAge,
                                       verifiedFields: verified,
                                       missingFields: missing,
                                       activeSlot: slot.slot,
                                       activeSlotTitle: slot.title,
                                       wifiSSID: wifiInfo?.ssid,
                                       wifiIP: wifiInfo?.ip ?? (tftIP.trimmingCharacters(in: .whitespaces).isEmpty ? nil : tftIP),
                                       wifiPort: wifiInfo?.otaPort ?? Int(tftPort),
                                       wifiStatus: wifiStatus,
                                       sourceLabel: source,
                                       infoReadings: readings,
                                       history: vehicleInfoHistory)
        let snapshot = VehicleStatusBuilder.build(input)
        recordVehicleInfoHistory(snapshot: snapshot, sample: sample, readings: readings, at: capturedAt)
        // 只有认证后真实探测的快照才可落盘为「上次连接」缓存；
        // 操作进行中的已知状态、未连接空快照都不覆盖缓存。
        return (snapshot, canProbe)
    }

    /// 一次性只读探测：与遥测流水线同一候选表/分组读/解码规则，
    /// BMS 板给足 3 秒，其余 0.8 秒，失败重试一次。只读，不写入。
    private nonisolated static func probeVehicleStatusSample(session: VehicleSession)
        async -> (sample: TelemetrySample?, result: TelemetryProbeResult) {
        var responses: [String: [UInt8]?] = [:]
        for candidate in TelemetryRegisterTable.candidates {
            responses[candidate.key] = nil
        }
        var values: [TelemetryRegisterCandidate.Field: Double] = [:]
        for group in TelemetryRegisterProbe.readGroups() {
            let timeout: TimeInterval = group.boardAddress == 0x10 ? 3.0 : 0.8
            let bytes = await readVehicleStatusGroup(session: session, group: group, timeout: timeout)
            for candidate in group.candidates {
                responses[candidate.key] = bytes
            }
            if let bytes {
                for (field, value) in TelemetryRegisterProbe.values(fromGroupBytes: bytes, group: group) {
                    values[field] = value
                }
            }
        }
        let result = TelemetryRegisterProbe.filter(responses: responses)
        let sample = values.isEmpty ? nil : TelemetryRegisterProbe.sample(t: 0, values: values)
        return (sample, result)
    }

    private nonisolated static func readVehicleStatusGroup(session: VehicleSession,
                                                           group: TelemetryRegisterReadGroup,
                                                           timeout: TimeInterval) async -> [UInt8]? {
        for attempt in 0..<2 {
            do {
                let bytes = try await session.readRegister(board: group.boardAddress,
                                                           register: group.register,
                                                           length: max(1, group.length),
                                                           timeout: timeout)
                if !bytes.isEmpty { return bytes }
            } catch {
                // 落到重试间隔后重试一次。
            }
            if attempt == 0 {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        return nil
    }

    /// 乐干面只读寄存器探测：逐个只读（BMS 3 秒、其余 1.2 秒，失败重试一次），
    /// 解码与合理性守卫在 Core（VehicleInfoRegisterDecoder）。
    private nonisolated static func probeVehicleInfoReadings(session: VehicleSession) async -> VehicleInfoReadings {
        var responses: [VehicleInfoField: [UInt8]?] = [:]
        for field in VehicleInfoField.allCases {
            let d = field.descriptor
            var bytes: [UInt8]?
            for attempt in 0..<2 {
                do {
                    let raw = try await session.readRegister(board: d.board,
                                                             register: d.register,
                                                             length: d.length,
                                                             timeout: d.timeout)
                    if !raw.isEmpty {
                        bytes = raw
                        break
                    }
                } catch {
                    // 落到重试间隔后重试一次。
                }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
            }
            responses[field] = bytes
        }
        return VehicleInfoRegisterDecoder.assemble(responses: responses)
    }

    // MARK: - 车况历史（电量/电压小曲线）

    private static var vehicleInfoHistoryURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("vehicle-info-history.json")
    }

    func loadVehicleInfoHistoryIfNeeded() {
        guard !vehicleInfoHistoryLoaded else { return }
        vehicleInfoHistoryLoaded = true
        guard let url = AppModel.vehicleInfoHistoryURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([VehicleInfoHistoryEntry].self, from: data) else {
            return
        }
        vehicleInfoHistory = decoded
    }

    /// 本次刷新有真实读数（SOC/电压/剩余容量任一）时追加一条历史并落盘。
    private func recordVehicleInfoHistory(snapshot: VehicleStatusSnapshot,
                                          sample: TelemetrySample?,
                                          readings: VehicleInfoReadings?,
                                          at: Date) {
        let soc = sample?.batteryPercent.flatMap { (0...100).contains($0) ? $0 : nil }
        let voltage = readings?.batteryVoltageV ?? sample?.voltageV
        let remaining = readings?.remainingCapacityAh
        guard soc != nil || voltage != nil || remaining != nil else { return }
        let key = VehicleStatusBuilder.maskedSerial(identity?.serial) ?? "unknown"
        let entry = VehicleInfoHistoryEntry(at: at,
                                            vehicleKey: key,
                                            socPercent: soc,
                                            voltageV: voltage,
                                            remainingCapacityAh: remaining)
        vehicleInfoHistory = VehicleInfoHistory.appending(entry, to: vehicleInfoHistory)
        guard let url = AppModel.vehicleInfoHistoryURL,
              let data = try? JSONEncoder().encode(vehicleInfoHistory) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// 当前激活主题：只读主题目录（缓存优先；Wi-Fi 已就绪时读取一次）。
    private func resolveActiveSlotForVehicleStatus() async -> (slot: Int?, title: String?) {
        if let catalog {
            return AppModel.vehicleStatusSlotInfo(from: catalog)
        }
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        let wifiReady = wifiStatus.contains("已就绪") || wifiStatus.contains("可刷机/可传主题")
        guard !host.isEmpty, wifiReady else { return (nil, nil) }
        let fetched: MthClient.Catalog? = await Task.detached(priority: .utility) { [weak self] in
            guard let self else { return nil }
            do {
                let client = try self.makeThemeClient(host: host)
                defer { client.close() }
                return try client.catalog()
            } catch {
                return nil
            }
        }.value
        if let fetched {
            catalog = fetched
            return AppModel.vehicleStatusSlotInfo(from: fetched)
        }
        return (nil, nil)
    }

    private nonisolated static func vehicleStatusSlotInfo(from catalog: MthClient.Catalog) -> (slot: Int?, title: String?) {
        let slot = catalog.activeSlot
        guard slot != MthClient.builtinSlot else { return (slot, nil) }
        let title = catalog.slots.first(where: { $0.used && $0.slot == slot })?.title
        return (slot, title)
    }
}

#if DEBUG
@MainActor
extension AppModel {
    /// 截图/预览用：注入只读车况页演示数据（假 SN，与既有演示一致）。
    func applyDemoVehicleStatus() {
        let slot = catalog?.activeSlot ?? 0
        let title = catalog?.slots.first(where: { $0.used && $0.slot == slot })?.title ?? "EVA 战术蜂窝"
        let sample = TelemetrySample(t: 0,
                                     speedKmh: 0,
                                     gear: "P",
                                     gearCode: 0,
                                     batteryPercent: 89,
                                     turnLeft: false,
                                     turnRight: false,
                                     hazard: false,
                                     beamOn: true,
                                     charging: false,
                                     voltageV: 72.4,
                                     motorTempC: 31,
                                     odometerKm: 1234.5,
                                     tripKm: 12.34)
        let input = VehicleStatusInput(authenticated: true,
                                       hasIdentity: true,
                                       bluetoothReady: true,
                                       statusText: statusText,
                                       serial: identity?.serial ?? "2PDE1234567890",
                                       modelName: identity?.modelName,
                                       savedKeyOnVehicle: identity?.savedKeyOnVehicle ?? true,
                                       tftVersionRaw: tftVersionRaw ?? NinebotVersion.tft215Raw,
                                       disVersionRaw: disVersionRaw ?? 0x0105,
                                       rssi: -52,
                                       encryptionHeadroom: 60000,
                                       sample: sample,
                                       sampleAgeSeconds: 0,
                                       verifiedFields: TelemetryRegisterCandidate.Field.allCases,
                                       missingFields: [],
                                       activeSlot: slot,
                                       activeSlotTitle: title,
                                       wifiSSID: wifiInfo?.ssid,
                                       wifiIP: wifiInfo?.ip ?? tftIP,
                                       wifiPort: wifiInfo?.otaPort ?? Int(tftPort),
                                       wifiStatus: wifiStatus,
                                       sourceLabel: "演示数据（DEBUG）",
                                       infoReadings: VehicleInfoReadings(totalCapacityAh: 20.0,
                                                                         remainingCapacityAh: 17.8,
                                                                         batteryVoltageV: 72.4,
                                                                         dashBatteryPercent: 89,
                                                                         profileRaw: 2,
                                                                         dashVersionRaw: 0x0105,
                                                                         colorScreenVersionRaw: 0x0201,
                                                                         centralVersionRaw: 0x0302,
                                                                         answeredFields: VehicleInfoField.allCases),
                                       history: (0..<8).map { i in
                                           VehicleInfoHistoryEntry(at: Date().addingTimeInterval(Double(i - 7) * 3600),
                                                                   vehicleKey: VehicleStatusBuilder.maskedSerial(identity?.serial ?? "2PDE1234567890") ?? "demo",
                                                                   socPercent: 96 - Double(i),
                                                                   voltageV: 74.0 - Double(i) * 0.2,
                                                                   remainingCapacityAh: 19.2 - Double(i) * 0.2)
                                       })
        vehicleStatusSnapshot = VehicleStatusBuilder.build(input)
        vehicleStatusRefreshing = false
        vehicleStatusError = nil
        showVehicleStatus = true
    }
}
#endif

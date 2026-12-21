import Foundation

/// 路测数据看板（build47）：纯统计层。
///
/// 所有指标只来自录制里真实存在的采样 / GPS 点。字段缺失时返回 nil，
/// UI 与视频数据页据此明确显示「无数据」，不推算、不补假值。
/// 电量沿用 build46 的 BMS-only 解析结果（`TelemetrySample.batteryPercent`
/// 已由 BMS/BFG 实证寄存器解码，>100 哨兵在解码层已判为无读数）。

public enum RoadTestDistanceSource: String, Equatable, Sendable {
    case odometer
    case trip
    case gps
    case speedIntegration

    public var label: String {
        switch self {
        case .odometer: return "总里程表增量"
        case .trip: return "单次里程增量"
        case .gps: return "GPS 轨迹"
        case .speedIntegration: return "速度积分"
        }
    }
}

public struct RoadTestSeriesPoint: Equatable, Sendable {
    public let t: Double
    public let value: Double

    public init(t: Double, value: Double) {
        self.t = t
        self.value = value
    }
}

public struct RoadTestGearShare: Equatable, Sendable {
    public let gear: String
    public let seconds: Double
    public let fraction: Double

    public init(gear: String, seconds: Double, fraction: Double) {
        self.gear = gear
        self.seconds = seconds
        self.fraction = fraction
    }
}

public struct RoadTestSummary: Equatable, Sendable {
    public let recordingID: UUID
    public let name: String
    public let createdAt: Date
    public let isSynthetic: Bool
    public let durationSeconds: Double
    public let sampleCount: Int

    public let distanceKm: Double?
    public let distanceSource: RoadTestDistanceSource?
    public let maxSpeedKmh: Double?
    public let averageSpeedKmh: Double?
    public let movingSeconds: Double?
    public let stoppedSeconds: Double?

    public let batteryStartPercent: Double?
    public let batteryEndPercent: Double?
    /// 末值 - 初值（充电录制为正）。
    public let batteryNetChangePercent: Double?
    /// 相邻有效电量采样中所有下降量之和（百分点）。
    public let batteryConsumedPercent: Double?
    /// 相邻有效电量采样中所有上升量之和（百分点）。
    public let batteryChargedPercent: Double?
    /// 消耗百分点 / 公里。仅由电量百分比变化估算，不换算 Wh。
    public let consumptionPercentPerKm: Double?

    public let speedSeries: [RoadTestSeriesPoint]
    public let batterySeries: [RoadTestSeriesPoint]
    public let gearShares: [RoadTestGearShare]
    public let speedSampleCount: Int
    public let batterySampleCount: Int
    public let gpsPointCount: Int

    public var hasSpeedData: Bool { speedSampleCount > 0 }
    public var hasBatteryData: Bool { batterySampleCount > 0 }
    public var hasDistance: Bool { distanceKm != nil }

    /// 电量曲线是否包含充电上升段（用于标注「含充电」）。
    public var batteryIncludesCharging: Bool {
        (batteryChargedPercent ?? 0) > 0.05
    }
}

/// 一条录制与「上一条（更早）录制」的对比。差值 = 本条 - 上一条；
/// 任一侧无数据时差值为 nil，UI 显示「无数据」而不是 0。
public struct RoadTestComparison: Equatable, Sendable {
    public let summary: RoadTestSummary
    public let previous: RoadTestSummary?

    public init(summary: RoadTestSummary, previous: RoadTestSummary?) {
        self.summary = summary
        self.previous = previous
    }

    public var distanceDeltaKm: Double? { delta(summary.distanceKm, previous?.distanceKm) }
    public var durationDeltaSeconds: Double? {
        guard let previous else { return nil }
        return summary.durationSeconds - previous.durationSeconds
    }
    public var maxSpeedDeltaKmh: Double? { delta(summary.maxSpeedKmh, previous?.maxSpeedKmh) }
    public var averageSpeedDeltaKmh: Double? { delta(summary.averageSpeedKmh, previous?.averageSpeedKmh) }
    public var consumptionDeltaPercentPerKm: Double? {
        delta(summary.consumptionPercentPerKm, previous?.consumptionPercentPerKm)
    }

    private func delta(_ current: Double?, _ previous: Double?) -> Double? {
        guard let current, let previous else { return nil }
        return current - previous
    }
}

public enum RoadTestAnalytics {
    /// 图表序列默认上限点数（足够密又不卡 UI）。
    public static let defaultMaxSeriesPoints = 240
    /// 速度有效上限（km/h）：超出视为解码异常，不纳入统计。
    public static let maxPlausibleSpeedKmh = 300.0

    public static func summary(for recording: TelemetryRecording,
                               maxSeriesPoints: Int = defaultMaxSeriesPoints) -> RoadTestSummary {
        let samples = recording.sortedSamples
        let duration = resolvedDuration(recording: recording, samples: samples)
        let gapThreshold = max(2.0, 5 * recording.sampleIntervalSeconds)

        let speedPoints = validSeries(samples) { sample in
            guard let speed = sample.speedKmh, speed.isFinite,
                  speed >= 0, speed <= maxPlausibleSpeedKmh else { return nil }
            return speed
        }
        let batteryPoints = validSeries(samples) { sample in
            guard let battery = sample.batteryPercent, battery.isFinite,
                  battery >= 0, battery <= 100 else { return nil }
            return battery
        }

        let distance = resolvedDistance(recording: recording,
                                        samples: samples,
                                        speedPoints: speedPoints,
                                        gapThreshold: gapThreshold)
        let maxSpeed = speedPoints.map(\.value).max()
        let averageSpeed = resolvedAverageSpeed(distanceKm: distance?.km,
                                                durationSeconds: duration,
                                                speedPoints: speedPoints,
                                                gapThreshold: gapThreshold)
        let movement = movementSplit(speedPoints: speedPoints, gapThreshold: gapThreshold)
        let battery = batteryStats(points: batteryPoints,
                                   gapThreshold: max(10.0, 50 * recording.sampleIntervalSeconds))
        let consumption = consumptionPerKm(consumed: battery.consumed, distanceKm: distance?.km)

        return RoadTestSummary(
            recordingID: recording.id,
            name: recording.name,
            createdAt: recording.createdAt,
            isSynthetic: recording.isSynthetic,
            durationSeconds: duration,
            sampleCount: samples.count,
            distanceKm: distance?.km,
            distanceSource: distance?.source,
            maxSpeedKmh: maxSpeed,
            averageSpeedKmh: averageSpeed,
            movingSeconds: movement?.moving,
            stoppedSeconds: movement?.stopped,
            batteryStartPercent: battery.start,
            batteryEndPercent: battery.end,
            batteryNetChangePercent: battery.netChange,
            batteryConsumedPercent: battery.consumed,
            batteryChargedPercent: battery.charged,
            consumptionPercentPerKm: consumption,
            speedSeries: downsample(speedPoints, maxPoints: maxSeriesPoints, mode: .peak),
            batterySeries: downsample(batteryPoints, maxPoints: maxSeriesPoints, mode: .last),
            gearShares: gearShares(samples: samples, duration: duration, gapThreshold: gapThreshold),
            speedSampleCount: speedPoints.count,
            batterySampleCount: batteryPoints.count,
            gpsPointCount: recording.gpsTrack?.points.count ?? 0
        )
    }

    /// 历史对比：按创建时间倒序（最新在前），每条与紧邻的更早一条对比。
    public static func comparisons(for recordings: [TelemetryRecording],
                                   maxSeriesPoints: Int = defaultMaxSeriesPoints) -> [RoadTestComparison] {
        let summaries = recordings
            .map { summary(for: $0, maxSeriesPoints: maxSeriesPoints) }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
                return lhs.recordingID.uuidString > rhs.recordingID.uuidString
            }
        return summaries.enumerated().map { index, summary in
            RoadTestComparison(summary: summary,
                               previous: index + 1 < summaries.count ? summaries[index + 1] : nil)
        }
    }

    // MARK: - Duration / series extraction

    private static func resolvedDuration(recording: TelemetryRecording,
                                         samples: [TelemetrySample]) -> Double {
        if recording.durationSeconds.isFinite, recording.durationSeconds > 0 {
            return recording.durationSeconds
        }
        return max(0, samples.last?.t ?? 0)
    }

    private static func validSeries(_ samples: [TelemetrySample],
                                    value: (TelemetrySample) -> Double?) -> [RoadTestSeriesPoint] {
        samples.compactMap { sample in
            guard sample.t.isFinite, sample.t >= 0, let v = value(sample) else { return nil }
            return RoadTestSeriesPoint(t: sample.t, value: v)
        }
    }

    private enum DownsampleMode { case peak, last }

    private static func downsample(_ points: [RoadTestSeriesPoint],
                                   maxPoints: Int,
                                   mode: DownsampleMode) -> [RoadTestSeriesPoint] {
        let limit = max(2, maxPoints)
        guard points.count > limit else { return points }
        var result: [RoadTestSeriesPoint] = []
        result.reserveCapacity(limit)
        for bucket in 0..<limit {
            let start = bucket * points.count / limit
            let end = max(start + 1, (bucket + 1) * points.count / limit)
            let slice = points[start..<min(end, points.count)]
            switch mode {
            case .peak:
                if let peak = slice.max(by: { $0.value < $1.value }) { result.append(peak) }
            case .last:
                if let last = slice.last { result.append(last) }
            }
        }
        // 首尾点必须保留（曲线起止与汇总初末值一致）。
        if let first = points.first, result.first?.t != first.t { result.insert(first, at: 0) }
        if let last = points.last, result.last?.t != last.t { result.append(last) }
        return result
    }

    // MARK: - Distance

    private static func resolvedDistance(recording: TelemetryRecording,
                                         samples: [TelemetrySample],
                                         speedPoints: [RoadTestSeriesPoint],
                                         gapThreshold: Double) -> (km: Double, source: RoadTestDistanceSource)? {
        if let km = counterDistance(samples: samples, keyPath: \.odometerKm), km > 0 {
            return (km, .odometer)
        }
        if let km = counterDistance(samples: samples, keyPath: \.tripKm), km > 0 {
            return (km, .trip)
        }
        if let track = recording.gpsTrack, let km = gpsDistance(track), km > 0 {
            return (km, .gps)
        }
        if let km = speedIntegratedDistance(points: speedPoints, gapThreshold: gapThreshold), km > 0 {
            return (km, .speedIntegration)
        }
        return nil
    }

    /// 里程计数器正增量之和：忽略回退（清零/回绕）与不合常理的跳变。
    private static func counterDistance(samples: [TelemetrySample],
                                        keyPath: KeyPath<TelemetrySample, Double?>) -> Double? {
        let values = samples.compactMap { sample -> (t: Double, value: Double)? in
            guard let v = sample[keyPath: keyPath], v.isFinite, v >= 0 else { return nil }
            return (sample.t, v)
        }
        guard values.count >= 2 else { return nil }
        var total = 0.0
        var counted = false
        for index in 1..<values.count {
            let dt = values[index].t - values[index - 1].t
            let delta = values[index].value - values[index - 1].value
            guard dt > 0, delta > 0 else { continue }
            // 80 m/s ≈ 288 km/h 上限，过滤计数器跳变误读。
            guard delta <= dt * 0.08 + 0.05 else { continue }
            total += delta
            counted = true
        }
        return counted ? total : nil
    }

    private static func gpsDistance(_ track: TelemetryGPSTrack) -> Double? {
        let points = track.routePolyline
        guard points.count >= 2 else { return nil }
        var total = 0.0
        var counted = false
        for index in 1..<points.count {
            let a = points[index - 1], b = points[index]
            let dt = b.t - a.t
            guard dt > 0 else { continue }
            let segment = haversineKm(lat1: a.latitude, lon1: a.longitude,
                                      lat2: b.latitude, lon2: b.longitude)
            // 长时间缺口或隐含速度异常的段不计，避免把漂移算成里程。
            guard dt <= 30, segment <= dt * 0.08 + 0.02 else { continue }
            total += segment
            counted = true
        }
        return counted ? total : nil
    }

    private static func haversineKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let earthRadiusKm = 6371.0088
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusKm * asin(min(1, sqrt(a)))
    }

    private static func speedIntegratedDistance(points: [RoadTestSeriesPoint],
                                                gapThreshold: Double) -> Double? {
        guard points.count >= 2 else { return nil }
        var total = 0.0
        var counted = false
        for index in 1..<points.count {
            let dt = points[index].t - points[index - 1].t
            guard dt > 0, dt <= gapThreshold else { continue }
            total += (points[index - 1].value + points[index].value) / 2 * dt / 3600
            counted = true
        }
        return counted ? total : nil
    }

    // MARK: - Speed / movement

    private static func resolvedAverageSpeed(distanceKm: Double?,
                                             durationSeconds: Double,
                                             speedPoints: [RoadTestSeriesPoint],
                                             gapThreshold: Double) -> Double? {
        // 速度采样覆盖充分时用时间加权平均速：与最高速同源、不会出现
        // 「平均速 > 最高速」的自相矛盾（里程表刻度异常时距离÷时长会越界）。
        // 覆盖不足时才退到里程÷时长。
        if speedPoints.count >= 2 {
            var integral = 0.0
            var covered = 0.0
            for index in 1..<speedPoints.count {
                let dt = speedPoints[index].t - speedPoints[index - 1].t
                guard dt > 0, dt <= gapThreshold else { continue }
                integral += (speedPoints[index - 1].value + speedPoints[index].value) / 2 * dt
                covered += dt
            }
            if covered > 0, durationSeconds <= 0 || covered >= durationSeconds * 0.5 {
                return integral / covered
            }
            if let distanceKm, durationSeconds > 0 {
                return distanceKm / durationSeconds * 3600
            }
            return covered > 0 ? integral / covered : speedPoints.first?.value
        }
        if let distanceKm, durationSeconds > 0 {
            return distanceKm / durationSeconds * 3600
        }
        return speedPoints.first?.value
    }

    private static func movementSplit(speedPoints: [RoadTestSeriesPoint],
                                      gapThreshold: Double) -> (moving: Double, stopped: Double)? {
        guard speedPoints.count >= 2 else { return nil }
        var moving = 0.0
        var stopped = 0.0
        var counted = false
        for index in 1..<speedPoints.count {
            let dt = speedPoints[index].t - speedPoints[index - 1].t
            guard dt > 0, dt <= gapThreshold else { continue }
            let average = (speedPoints[index - 1].value + speedPoints[index].value) / 2
            if average >= 1 { moving += dt } else { stopped += dt }
            counted = true
        }
        return counted ? (moving, stopped) : nil
    }

    // MARK: - Battery

    private struct BatteryStats {
        var start: Double?
        var end: Double?
        var netChange: Double?
        var consumed: Double?
        var charged: Double?
    }

    private static func batteryStats(points: [RoadTestSeriesPoint],
                                     gapThreshold: Double) -> BatteryStats {
        guard let first = points.first, let last = points.last else { return BatteryStats() }
        var consumed = 0.0
        var charged = 0.0
        var counted = false
        if points.count >= 2 {
            for index in 1..<points.count {
                let dt = points[index].t - points[index - 1].t
                guard dt > 0, dt <= gapThreshold else { continue }
                let delta = points[index].value - points[index - 1].value
                if delta < 0 { consumed += -delta } else { charged += delta }
                counted = true
            }
        }
        return BatteryStats(start: first.value,
                            end: last.value,
                            netChange: last.value - first.value,
                            consumed: counted ? consumed : nil,
                            charged: counted ? charged : nil)
    }

    private static func consumptionPerKm(consumed: Double?, distanceKm: Double?) -> Double? {
        guard let consumed, consumed > 0, let distanceKm, distanceKm > 0 else { return nil }
        return consumed / distanceKm
    }

    // MARK: - Gear distribution

    private static func gearShares(samples: [TelemetrySample],
                                   duration: Double,
                                   gapThreshold: Double) -> [RoadTestGearShare] {
        guard !samples.isEmpty, duration > 0 else { return [] }
        var secondsByGear: [String: Double] = [:]
        if let first = samples.first, first.t > 0 {
            secondsByGear["未知", default: 0] += min(first.t, duration)
        }
        for index in 1..<samples.count {
            let a = samples[index - 1], b = samples[index]
            let dt = b.t - a.t
            guard dt > 0 else { continue }
            let gear = dt <= gapThreshold ? gearLabel(for: a) : "未知"
            secondsByGear[gear, default: 0] += dt
        }
        if let last = samples.last, last.t < duration {
            secondsByGear[gearLabel(for: last), default: 0] += duration - last.t
        }
        let order = ["P", "H", "R", "A", "E", "C", "D", "F", "S", "X1", "X2", "未知"]
        return secondsByGear
            .filter { $0.value > 0 }
            .map { RoadTestGearShare(gear: $0.key, seconds: $0.value, fraction: $0.value / duration) }
            .sorted { lhs, rhs in
                let li = order.firstIndex(of: lhs.gear) ?? order.count
                let ri = order.firstIndex(of: rhs.gear) ?? order.count
                if li != ri { return li < ri }
                return lhs.seconds > rhs.seconds
            }
    }

    private static func gearLabel(for sample: TelemetrySample) -> String {
        if let code = sample.gearCode, let name = TelemetryRegisterProbe.gearName(code: Double(code)) {
            return name
        }
        if let raw = sample.gear?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw.uppercased()
        }
        return "未知"
    }
}

// MARK: - Chart geometry (pure, shared by SwiftUI charts and the video data page)

public struct RoadTestChartPoint: Equatable, Sendable {
    /// 0...1，左→右。
    public let x: Double
    /// 0...1，上→下（0 为图顶，1 为图底），与屏幕坐标一致。
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum RoadTestChartGeometry {
    /// 把序列归一化到单位矩形。`valueRange` 为 nil 时用序列自身范围并留边距；
    /// 电量图应传 0...100 固定量程，速度图传 0...max。
    public static func normalizedPoints(series: [RoadTestSeriesPoint],
                                        duration: Double,
                                        valueRange: ClosedRange<Double>? = nil) -> [RoadTestChartPoint] {
        guard !series.isEmpty, duration > 0 else { return [] }
        let range = valueRange ?? paddedRange(of: series)
        let span = max(1e-9, range.upperBound - range.lowerBound)
        return series.map { point in
            RoadTestChartPoint(
                x: min(1, max(0, point.t / duration)),
                y: min(1, max(0, 1 - (point.value - range.lowerBound) / span))
            )
        }
    }

    public static func paddedRange(of series: [RoadTestSeriesPoint]) -> ClosedRange<Double> {
        guard let minValue = series.map(\.value).min(),
              let maxValue = series.map(\.value).max() else { return 0...1 }
        if maxValue - minValue < 1e-9 {
            return (minValue - 0.5)...(maxValue + 0.5)
        }
        let pad = (maxValue - minValue) * 0.08
        return (minValue - pad)...(maxValue + pad)
    }
}

// MARK: - Formatting (shared by dashboard UI and video data page)

public enum RoadTestAnalyticsFormatter {
    public static let noData = "无数据"

    public static func durationText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    public static func distanceText(_ km: Double?) -> String {
        guard let km, km.isFinite else { return noData }
        if km < 0.1 { return String(format: "%.0f m", km * 1000) }
        return String(format: "%.2f km", km)
    }

    public static func speedText(_ kmh: Double?) -> String {
        guard let kmh, kmh.isFinite else { return noData }
        return String(format: "%.1f km/h", max(0, kmh))
    }

    public static func percentText(_ percent: Double?) -> String {
        guard let percent, percent.isFinite else { return noData }
        return String(format: "%.0f%%", min(100, max(0, percent)))
    }

    public static func percentPointsText(_ points: Double?) -> String {
        guard let points, points.isFinite else { return noData }
        return String(format: "%.1f%%", max(0, points))
    }

    public static func consumptionText(_ perKm: Double?) -> String {
        guard let perKm, perKm.isFinite else { return noData }
        return String(format: "%.2f %%/km", max(0, perKm))
    }

    /// 带符号差值（与上一条对比）；无数据返回「无数据」。
    public static func deltaText(_ delta: Double?, unit: String, digits: Int = 2) -> String {
        guard let delta, delta.isFinite else { return noData }
        let sign = delta > 0 ? "+" : (delta < 0 ? "−" : "±")
        return "\(sign)\(String(format: "%.\(digits)f", abs(delta))) \(unit)"
    }
}

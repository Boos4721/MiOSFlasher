import XCTest
@testable import MiOSFlasherCore

final class RoadTestAnalyticsTests: XCTestCase {
    private func recording(samples: [TelemetrySample],
                           duration: Double? = nil,
                           interval: Double = 1,
                           gps: TelemetryGPSTrack? = nil,
                           createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
                           name: String = "test") -> TelemetryRecording {
        TelemetryRecording(name: name,
                           createdAt: createdAt,
                           durationSeconds: duration,
                           sampleIntervalSeconds: interval,
                           samples: samples,
                           gpsTrack: gps)
    }

    // MARK: - Summary basics

    func testSummaryComputesDistanceSpeedAndBatteryFromRealSamples() {
        // 10 s, 1 Hz: speed ramps 0 -> 36 km/h, battery 90 -> 88,
        // odometer advances exactly 0.05 km (18 km/h average over 10 s).
        var samples: [TelemetrySample] = []
        for i in 0...10 {
            let t = Double(i)
            samples.append(TelemetrySample(
                t: t,
                speedKmh: 36 * t / 10,
                gear: i < 5 ? "E" : "D",
                gearCode: i < 5 ? 2 : 3,
                batteryPercent: 90 - 0.2 * t,
                odometerKm: 1000 + 0.005 * t
            ))
        }
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 10))
        XCTAssertEqual(summary.durationSeconds, 10, accuracy: 0.001)
        XCTAssertEqual(summary.sampleCount, 11)
        XCTAssertEqual(summary.distanceKm ?? -1, 0.05, accuracy: 0.0001)
        XCTAssertEqual(summary.distanceSource, .odometer)
        XCTAssertEqual(summary.maxSpeedKmh ?? -1, 36, accuracy: 0.001)
        // Average from distance/duration: 0.05 km / 10 s = 18 km/h.
        XCTAssertEqual(summary.averageSpeedKmh ?? -1, 18, accuracy: 0.001)
        XCTAssertEqual(summary.batteryStartPercent ?? -1, 90, accuracy: 0.001)
        XCTAssertEqual(summary.batteryEndPercent ?? -1, 88, accuracy: 0.001)
        XCTAssertEqual(summary.batteryNetChangePercent ?? 0, -2, accuracy: 0.001)
        XCTAssertEqual(summary.batteryConsumedPercent ?? -1, 2, accuracy: 0.001)
        XCTAssertEqual(summary.batteryChargedPercent ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(summary.consumptionPercentPerKm ?? -1, 40, accuracy: 0.001)
        XCTAssertEqual(summary.speedSampleCount, 11)
        XCTAssertEqual(summary.batterySampleCount, 11)
        XCTAssertTrue(summary.hasSpeedData)
        XCTAssertTrue(summary.hasBatteryData)
        XCTAssertFalse(summary.batteryIncludesCharging)
    }

    func testSummaryReportsNoDataInsteadOfInventingValues() {
        let samples = [TelemetrySample(t: 0), TelemetrySample(t: 5), TelemetrySample(t: 10)]
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 10))
        XCTAssertNil(summary.distanceKm)
        XCTAssertNil(summary.distanceSource)
        XCTAssertNil(summary.maxSpeedKmh)
        XCTAssertNil(summary.averageSpeedKmh)
        XCTAssertNil(summary.movingSeconds)
        XCTAssertNil(summary.batteryStartPercent)
        XCTAssertNil(summary.batteryEndPercent)
        XCTAssertNil(summary.batteryConsumedPercent)
        XCTAssertNil(summary.consumptionPercentPerKm)
        XCTAssertTrue(summary.speedSeries.isEmpty)
        XCTAssertTrue(summary.batterySeries.isEmpty)
        XCTAssertFalse(summary.hasSpeedData)
        XCTAssertFalse(summary.hasBatteryData)
        XCTAssertFalse(summary.hasDistance)
        // Gear time is honestly "unknown", not assigned to a real gear.
        XCTAssertEqual(summary.gearShares.count, 1)
        XCTAssertEqual(summary.gearShares.first?.gear, "未知")
        XCTAssertEqual(summary.gearShares.first?.fraction ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(RoadTestAnalyticsFormatter.distanceText(summary.distanceKm), "无数据")
        XCTAssertEqual(RoadTestAnalyticsFormatter.speedText(summary.maxSpeedKmh), "无数据")
    }

    func testBatteryChargingSegmentsAreSeparatedFromConsumption() {
        // Discharge 90 -> 88, then charge 88 -> 95: consumed 2, charged 7, net +5.
        let samples = [
            TelemetrySample(t: 0, batteryPercent: 90),
            TelemetrySample(t: 1, batteryPercent: 89),
            TelemetrySample(t: 2, batteryPercent: 88),
            TelemetrySample(t: 3, batteryPercent: 92),
            TelemetrySample(t: 4, batteryPercent: 95)
        ]
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 4))
        XCTAssertEqual(summary.batteryConsumedPercent ?? -1, 2, accuracy: 0.001)
        XCTAssertEqual(summary.batteryChargedPercent ?? -1, 7, accuracy: 0.001)
        XCTAssertEqual(summary.batteryNetChangePercent ?? 0, 5, accuracy: 0.001)
        XCTAssertTrue(summary.batteryIncludesCharging)

    }

    func testInvalidBatteryAndSpeedValuesAreExcluded() {
        let samples = [
            TelemetrySample(t: 0, speedKmh: 20, batteryPercent: 80),
            TelemetrySample(t: 1, speedKmh: .nan, batteryPercent: 255),
            TelemetrySample(t: 2, speedKmh: -5, batteryPercent: -3),
            TelemetrySample(t: 3, speedKmh: 999, batteryPercent: 79)
        ]
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 3))
        XCTAssertEqual(summary.speedSampleCount, 1)
        XCTAssertEqual(summary.maxSpeedKmh ?? -1, 20, accuracy: 0.001)
        XCTAssertEqual(summary.batterySampleCount, 2)
        XCTAssertEqual(summary.batteryStartPercent ?? -1, 80, accuracy: 0.001)
        XCTAssertEqual(summary.batteryEndPercent ?? -1, 79, accuracy: 0.001)
    }

    // MARK: - Distance sources

    func testDistanceFallsBackToGPSThenSpeedIntegration() {
        // GPS: 0.01° latitude over 100 s ≈ 1.112 km, sampled every 10 s.
        let track = TelemetryGPSTrack(points: (0...10).map {
            .init(t: Double($0 * 10), latitude: 22.5 + Double($0) * 0.001, longitude: 114.0)
        })
        let gpsSummary = RoadTestAnalytics.summary(for: recording(
            samples: [TelemetrySample(t: 0), TelemetrySample(t: 100)],
            duration: 100, interval: 100, gps: track))
        XCTAssertEqual(gpsSummary.distanceSource, .gps)
        XCTAssertEqual(gpsSummary.distanceKm ?? -1, 1.112, accuracy: 0.01)

        // Speed integration: constant 36 km/h for 100 s = 1.0 km.
        var samples: [TelemetrySample] = []
        for i in 0...10 { samples.append(TelemetrySample(t: Double(i * 10), speedKmh: 36)) }
        let speedSummary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 100, interval: 10))
        XCTAssertEqual(speedSummary.distanceSource, .speedIntegration)
        XCTAssertEqual(speedSummary.distanceKm ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(speedSummary.averageSpeedKmh ?? -1, 36, accuracy: 0.001)
        XCTAssertEqual(speedSummary.movingSeconds ?? -1, 100, accuracy: 0.001)
        XCTAssertEqual(speedSummary.stoppedSeconds ?? -1, 0, accuracy: 0.001)
    }

    func testOdometerResetAndJumpAreIgnored() {
        let samples = [
            TelemetrySample(t: 0, odometerKm: 1000),
            TelemetrySample(t: 10, odometerKm: 1000.1),
            TelemetrySample(t: 20, odometerKm: 5),       // reset: ignored
            TelemetrySample(t: 30, odometerKm: 9000),    // implausible jump: ignored
            TelemetrySample(t: 40, odometerKm: 9000.2)
        ]
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 40, interval: 10))
        XCTAssertEqual(summary.distanceSource, .odometer)
        XCTAssertEqual(summary.distanceKm ?? -1, 0.3, accuracy: 0.001)
    }

    // MARK: - Gear distribution

    func testGearDistributionUsesSampleIntervalsAndUnknownForGaps() {
        let samples = [
            TelemetrySample(t: 0, gear: "E", gearCode: 2),
            TelemetrySample(t: 2, gear: "E", gearCode: 2),
            TelemetrySample(t: 4, gear: "D", gearCode: 3),
            TelemetrySample(t: 10, gear: "D", gearCode: 3)
        ]
        // interval 1 s -> gap threshold 5 s: the 4->10 segment is a gap -> unknown.
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 10))
        let byGear = Dictionary(uniqueKeysWithValues: summary.gearShares.map { ($0.gear, $0) })
        XCTAssertEqual(byGear["E"]?.seconds ?? -1, 4, accuracy: 0.001)
        XCTAssertEqual(byGear["未知"]?.seconds ?? -1, 6, accuracy: 0.001)
        XCTAssertNil(byGear["D"], "the D sample starts a gap segment, counted as unknown")
        XCTAssertEqual(summary.gearShares.map(\.fraction).reduce(0, +), 1, accuracy: 0.001)
        // Canonical order: E before unknown.
        XCTAssertEqual(summary.gearShares.map(\.gear), ["E", "未知"])
    }

    // MARK: - Series + chart geometry

    func testSeriesDownsamplingKeepsEndpointsAndSpeedPeaks() {
        var samples: [TelemetrySample] = []
        for i in 0..<1000 {
            samples.append(TelemetrySample(t: Double(i) * 0.1,
                                           speedKmh: i == 500 ? 99 : 10,
                                           batteryPercent: 90 - Double(i) * 0.01))
        }
        let summary = RoadTestAnalytics.summary(for: recording(samples: samples, duration: 99.9, interval: 0.1),
                                                maxSeriesPoints: 50)
        XCTAssertLessThanOrEqual(summary.speedSeries.count, 52)
        XCTAssertEqual(summary.speedSeries.first?.t ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(summary.speedSeries.last?.t ?? -1, 99.9, accuracy: 0.001)
        XCTAssertEqual(summary.speedSeries.map(\.value).max() ?? -1, 99, accuracy: 0.001,
                       "peak-preserving downsample keeps the max speed")
        XCTAssertEqual(summary.batterySeries.last?.value ?? -1, 90 - 9.99, accuracy: 0.01)
    }

    func testChartGeometryNormalization() {
        let series = [RoadTestSeriesPoint(t: 0, value: 0),
                      RoadTestSeriesPoint(t: 5, value: 50),
                      RoadTestSeriesPoint(t: 10, value: 100)]
        let points = RoadTestChartGeometry.normalizedPoints(series: series, duration: 10, valueRange: 0...100)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].x, 0, accuracy: 0.001)
        XCTAssertEqual(points[0].y, 1, accuracy: 0.001, "value 0 sits at chart bottom")
        XCTAssertEqual(points[1].x, 0.5, accuracy: 0.001)
        XCTAssertEqual(points[1].y, 0.5, accuracy: 0.001)
        XCTAssertEqual(points[2].y, 0, accuracy: 0.001, "value 100 sits at chart top")
        XCTAssertTrue(RoadTestChartGeometry.normalizedPoints(series: [], duration: 10).isEmpty)
        XCTAssertTrue(RoadTestChartGeometry.normalizedPoints(series: series, duration: 0).isEmpty)
        // Flat series does not divide by zero.
        let flat = RoadTestChartGeometry.normalizedPoints(
            series: [RoadTestSeriesPoint(t: 0, value: 42), RoadTestSeriesPoint(t: 1, value: 42)],
            duration: 1)
        XCTAssertEqual(flat.count, 2)
        XCTAssertEqual(flat[0].y, 0.5, accuracy: 0.001)
    }

    // MARK: - History comparison

    func testComparisonsSortNewestFirstAndDeltaAgainstPrevious() {
        let older = recording(samples: [
            TelemetrySample(t: 0, speedKmh: 30, batteryPercent: 90, odometerKm: 100),
            TelemetrySample(t: 10, speedKmh: 30, batteryPercent: 89, odometerKm: 100.1)
        ], duration: 10, interval: 10, createdAt: Date(timeIntervalSince1970: 1000), name: "older")
        let newer = recording(samples: [
            TelemetrySample(t: 0, speedKmh: 50, batteryPercent: 90, odometerKm: 200),
            TelemetrySample(t: 10, speedKmh: 50, batteryPercent: 88, odometerKm: 200.2)
        ], duration: 10, interval: 10, createdAt: Date(timeIntervalSince1970: 2000), name: "newer")

        let comparisons = RoadTestAnalytics.comparisons(for: [older, newer])
        XCTAssertEqual(comparisons.count, 2)
        XCTAssertEqual(comparisons[0].summary.name, "newer")
        XCTAssertEqual(comparisons[0].previous?.name, "older")
        XCTAssertNil(comparisons[1].previous)
        XCTAssertEqual(comparisons[0].distanceDeltaKm ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(comparisons[0].maxSpeedDeltaKmh ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(comparisons[0].averageSpeedDeltaKmh ?? 0, 20, accuracy: 0.001, "平均速按速度采样时间加权（50-30）")
        // newer: 2% / 0.2 km = 10 %/km; older: 1% / 0.1 km = 10 %/km -> delta 0.
        XCTAssertEqual(comparisons[0].consumptionDeltaPercentPerKm ?? -1, 0, accuracy: 0.001)
        XCTAssertNil(comparisons[1].distanceDeltaKm)
    }

    func testComparisonDeltaIsNilWhenEitherSideHasNoData() {
        let withData = recording(samples: [
            TelemetrySample(t: 0, speedKmh: 40, odometerKm: 100),
            TelemetrySample(t: 10, speedKmh: 40, odometerKm: 100.1)
        ], duration: 10, createdAt: Date(timeIntervalSince1970: 2000), name: "with")
        let without = recording(samples: [TelemetrySample(t: 0), TelemetrySample(t: 10)],
                                duration: 10, createdAt: Date(timeIntervalSince1970: 1000), name: "without")
        let comparisons = RoadTestAnalytics.comparisons(for: [withData, without])
        XCTAssertNil(comparisons[0].distanceDeltaKm)
        XCTAssertNil(comparisons[0].maxSpeedDeltaKmh)
        XCTAssertEqual(RoadTestAnalyticsFormatter.deltaText(comparisons[0].distanceDeltaKm, unit: "km"), "无数据")
    }

    // MARK: - Synthetic recording summary (bundled sample stays honest)

    func testSyntheticRecordingSummaryMatchesKnownSegments() {
        let summary = RoadTestAnalytics.summary(for: SyntheticTelemetryRecording.make())
        XCTAssertTrue(summary.isSynthetic)
        XCTAssertEqual(summary.durationSeconds, 24, accuracy: 0.001)
        XCTAssertEqual(summary.maxSpeedKmh ?? -1, 42, accuracy: 0.001)
        XCTAssertEqual(summary.batteryStartPercent ?? -1, 86, accuracy: 0.01)
        XCTAssertEqual(summary.batteryEndPercent ?? -1, 87.5, accuracy: 0.01)
        XCTAssertTrue(summary.batteryIncludesCharging)
        XCTAssertLessThanOrEqual(summary.averageSpeedKmh ?? .infinity,
                                 summary.maxSpeedKmh ?? 0,
                                 "平均速不得超过最高速")
        XCTAssertNotNil(summary.distanceKm)
        XCTAssertGreaterThan(summary.distanceKm ?? 0, 0)
        let gears = Set(summary.gearShares.map(\.gear))
        XCTAssertTrue(gears.contains("D"))
        XCTAssertTrue(gears.contains("X1"))
        XCTAssertTrue(gears.contains("P"))
    }

    // MARK: - Formatting

    func testFormatterOutputs() {
        XCTAssertEqual(RoadTestAnalyticsFormatter.durationText(0), "0:00")
        XCTAssertEqual(RoadTestAnalyticsFormatter.durationText(65), "1:05")
        XCTAssertEqual(RoadTestAnalyticsFormatter.durationText(3661), "1:01:01")
        XCTAssertEqual(RoadTestAnalyticsFormatter.distanceText(0.05), "50 m")
        XCTAssertEqual(RoadTestAnalyticsFormatter.distanceText(1.234), "1.23 km")
        XCTAssertEqual(RoadTestAnalyticsFormatter.speedText(42.26), "42.3 km/h")
        XCTAssertEqual(RoadTestAnalyticsFormatter.percentText(86.4), "86%")
        XCTAssertEqual(RoadTestAnalyticsFormatter.consumptionText(1.234), "1.23 %/km")
        XCTAssertEqual(RoadTestAnalyticsFormatter.deltaText(0.5, unit: "km"), "+0.50 km")
        XCTAssertEqual(RoadTestAnalyticsFormatter.deltaText(-0.5, unit: "km"), "−0.50 km")
        XCTAssertEqual(RoadTestAnalyticsFormatter.deltaText(nil, unit: "km"), "无数据")
    }
}

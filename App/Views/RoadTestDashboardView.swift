import SwiftUI
import MiOSFlasherCore

/// 路测数据看板（build47）：单次汇总、速度/电量曲线、档位分布、历史对比。
/// 所有数字来自 `RoadTestAnalytics` 对真实录制的统计；无数据时明确显示「无数据」。

// MARK: - Overview aggregate

struct RoadTestDashboardOverview: View {
    let comparisons: [RoadTestComparison]

    private var summaries: [RoadTestSummary] { comparisons.map(\.summary) }

    private var totalDistanceKm: Double? {
        let known = summaries.compactMap(\.distanceKm)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    private var totalDuration: Double { summaries.map(\.durationSeconds).reduce(0, +) }

    private var bestMaxSpeed: Double? { summaries.compactMap(\.maxSpeedKmh).max() }

    /// 按里程加权的平均能耗（只统计同时有电量消耗与里程的录制）。
    private var weightedConsumption: Double? {
        var consumed = 0.0
        var distance = 0.0
        for summary in summaries {
            guard let c = summary.batteryConsumedPercent, c > 0,
                  let d = summary.distanceKm, d > 0 else { continue }
            consumed += c
            distance += d
        }
        return distance > 0 ? consumed / distance : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .foregroundStyle(Palette.toneA)
                Text("路测数据看板")
                    .font(.headline)
                    .foregroundStyle(Palette.text)
                Spacer()
                StatusBadge(text: "\(summaries.count) 次录制", color: Palette.toneB)
            }
            HStack(spacing: 10) {
                overviewTile(title: "累计里程",
                             value: RoadTestAnalyticsFormatter.distanceText(totalDistanceKm))
                overviewTile(title: "累计时长",
                             value: RoadTestAnalyticsFormatter.durationText(totalDuration))
                overviewTile(title: "最高速度",
                             value: RoadTestAnalyticsFormatter.speedText(bestMaxSpeed))
                overviewTile(title: "平均能耗",
                             value: RoadTestAnalyticsFormatter.consumptionText(weightedConsumption))
            }
            Text("只统计真实录制值；电量为 BMS 百分比变化估算（%/km），不换算 Wh。无数据项不参与累计。")
                .font(.caption)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("roadtest-dashboard-overview")
    }

    private func overviewTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Palette.textSecondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Palette.surfaceInset)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - History comparison row

struct RoadTestHistoryRow: View {
    let comparison: RoadTestComparison
    let onOpen: () -> Void

    private var summary: RoadTestSummary { comparison.summary }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(summary.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    if summary.isSynthetic {
                        StatusBadge(text: "合成示例", color: Palette.amber)
                    }
                    Spacer()
                    Text(roadTestDateText(summary.createdAt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
                Text(metricsLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
                if let previous = comparison.previous {
                    Text("对比上一条（\(previous.name)）：里程 \(RoadTestAnalyticsFormatter.deltaText(comparison.distanceDeltaKm, unit: "km")) · 平均速 \(RoadTestAnalyticsFormatter.deltaText(comparison.averageSpeedDeltaKmh, unit: "km/h", digits: 1)) · 能耗 \(RoadTestAnalyticsFormatter.deltaText(comparison.consumptionDeltaPercentPerKm, unit: "%/km"))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                } else {
                    Text("最早一条录制，无上一条可对比")
                        .font(.caption2)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(10)
            .background(Palette.surfaceInset)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("roadtest-history-row-\(summary.recordingID.uuidString)")
    }

    private var metricsLine: String {
        [
            "里程 \(RoadTestAnalyticsFormatter.distanceText(summary.distanceKm))",
            "时长 \(RoadTestAnalyticsFormatter.durationText(summary.durationSeconds))",
            "平均 \(RoadTestAnalyticsFormatter.speedText(summary.averageSpeedKmh))",
            "最高 \(RoadTestAnalyticsFormatter.speedText(summary.maxSpeedKmh))",
            "能耗 \(RoadTestAnalyticsFormatter.consumptionText(summary.consumptionPercentPerKm))"
        ].joined(separator: " · ")
    }
}

// MARK: - Detail

struct RoadTestDashboardDetailView: View {
    let recording: TelemetryRecording
    let comparison: RoadTestComparison
    @Environment(\.presentationMode) private var presentationMode

    private var summary: RoadTestSummary { comparison.summary }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerCard
                    metricsGrid
                    chartCard(title: "速度曲线", icon: "gauge") {
                        RoadTestLineChart(
                            series: summary.speedSeries,
                            duration: summary.durationSeconds,
                            color: Palette.toneA,
                            valueRange: speedRange,
                            topLabel: RoadTestAnalyticsFormatter.speedText(speedRange.upperBound),
                            bottomLabel: "0",
                            emptyText: "录制未包含速度采样"
                        )
                        .accessibilityIdentifier("roadtest-speed-chart")
                    }
                    chartCard(title: "电量曲线（BMS）", icon: "battery.75percent") {
                        RoadTestLineChart(
                            series: summary.batterySeries,
                            duration: summary.durationSeconds,
                            color: Palette.green,
                            valueRange: 0...100,
                            topLabel: "100%",
                            bottomLabel: "0%",
                            emptyText: "录制未包含电量采样（BMS 无应答时为无数据）"
                        )
                        .accessibilityIdentifier("roadtest-battery-chart")
                    }
                    gearCard
                    comparisonCard
                    Text("数据说明：里程来源为「\(summary.distanceSource?.label ?? RoadTestAnalyticsFormatter.noData)」；能耗由 BMS 电量百分比下降量 ÷ 里程估算，不换算 Wh；速度/电量/档位只用录制采样，无数据处不推算。")
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .background(Palette.background)
            .navigationTitle("路测数据看板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .accessibilityIdentifier("roadtest-dashboard-detail")
    }

    private var speedRange: ClosedRange<Double> {
        let maxSpeed = summary.maxSpeedKmh ?? 0
        let top = max(10, (maxSpeed / 10).rounded(.up) * 10)
        return 0...top
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(recording.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(2)
                Spacer()
                StatusBadge(text: recording.isSynthetic ? "合成示例" : "真实录制",
                            color: recording.isSynthetic ? Palette.amber : Palette.green)
            }
            HStack(spacing: 10) {
                Label(roadTestDateText(recording.createdAt), systemImage: "calendar")
                Label("\(summary.sampleCount) 个采样", systemImage: "waveform.path.ecg")
                Label("\(summary.gpsPointCount) 个 GPS 点", systemImage: "location")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Palette.textSecondary)
            if recording.isSynthetic {
                Text("这是内置合成示例数据，仅用于验证看板与导出效果，不代表真实车辆表现。")
                    .font(.caption)
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                  spacing: 10) {
            metricTile(title: "里程",
                       value: RoadTestAnalyticsFormatter.distanceText(summary.distanceKm),
                       note: summary.distanceSource.map { "来源：\($0.label)" } ?? "无里程/速度/GPS 数据")
            metricTile(title: "时长",
                       value: RoadTestAnalyticsFormatter.durationText(summary.durationSeconds),
                       note: movementNote)
            metricTile(title: "最高速度",
                       value: RoadTestAnalyticsFormatter.speedText(summary.maxSpeedKmh),
                       note: summary.hasSpeedData ? "\(summary.speedSampleCount) 个速度采样" : "无速度采样")
            metricTile(title: "平均速度",
                       value: RoadTestAnalyticsFormatter.speedText(summary.averageSpeedKmh),
                       note: summary.hasSpeedData ? "速度采样时间加权" : "里程 ÷ 时长")
            metricTile(title: "电量（起 → 止）",
                       value: batteryRangeText,
                       note: batteryNote)
            metricTile(title: "能耗估算",
                       value: RoadTestAnalyticsFormatter.consumptionText(summary.consumptionPercentPerKm),
                       note: consumptionNote)
        }
    }

    private var movementNote: String {
        guard let moving = summary.movingSeconds, let stopped = summary.stoppedSeconds else {
            return "无速度数据，无法区分行驶/停车"
        }
        return "行驶 \(RoadTestAnalyticsFormatter.durationText(moving)) · 停车 \(RoadTestAnalyticsFormatter.durationText(stopped))"
    }

    private var batteryRangeText: String {
        guard summary.hasBatteryData else { return RoadTestAnalyticsFormatter.noData }
        return "\(RoadTestAnalyticsFormatter.percentText(summary.batteryStartPercent)) → \(RoadTestAnalyticsFormatter.percentText(summary.batteryEndPercent))"
    }

    private var batteryNote: String {
        guard summary.hasBatteryData else { return "BMS 无电量采样" }
        var parts = ["下降 \(RoadTestAnalyticsFormatter.percentPointsText(summary.batteryConsumedPercent))"]
        if summary.batteryIncludesCharging {
            parts.append("含充电上升 \(RoadTestAnalyticsFormatter.percentPointsText(summary.batteryChargedPercent))")
        }
        return parts.joined(separator: " · ")
    }

    private var consumptionNote: String {
        guard summary.consumptionPercentPerKm != nil else {
            if !summary.hasBatteryData { return "无电量数据" }
            if summary.distanceKm == nil { return "无里程数据" }
            return "录制内电量未下降"
        }
        return "下降百分点 ÷ 里程"
    }

    private func metricTile(title: String, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Palette.textSecondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(note)
                .font(.caption2)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
    }

    private func chartCard<Content: View>(title: String, icon: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.text)
            content()
            HStack {
                Text("0:00")
                Spacer()
                Text(RoadTestAnalyticsFormatter.durationText(summary.durationSeconds))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Palette.textSecondary)
        }
        .padding(12)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
    }

    private var gearCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("档位分布（按时长）", systemImage: "gearshape")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.text)
            if summary.gearShares.isEmpty {
                Text(RoadTestAnalyticsFormatter.noData)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                RoadTestGearDistributionView(shares: summary.gearShares)
                    .accessibilityIdentifier("roadtest-gear-distribution")
            }
        }
        .padding(12)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
    }

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("与上一条录制对比", systemImage: "arrow.left.arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.text)
            if let previous = comparison.previous {
                Text("上一条：\(previous.name)（\(roadTestDateText(previous.createdAt))）")
                    .font(.caption)
                    .foregroundStyle(Palette.textSecondary)
                comparisonRow(label: "里程",
                              current: RoadTestAnalyticsFormatter.distanceText(summary.distanceKm),
                              previous: RoadTestAnalyticsFormatter.distanceText(previous.distanceKm),
                              delta: RoadTestAnalyticsFormatter.deltaText(comparison.distanceDeltaKm, unit: "km"))
                comparisonRow(label: "平均速度",
                              current: RoadTestAnalyticsFormatter.speedText(summary.averageSpeedKmh),
                              previous: RoadTestAnalyticsFormatter.speedText(previous.averageSpeedKmh),
                              delta: RoadTestAnalyticsFormatter.deltaText(comparison.averageSpeedDeltaKmh, unit: "km/h", digits: 1))
                comparisonRow(label: "最高速度",
                              current: RoadTestAnalyticsFormatter.speedText(summary.maxSpeedKmh),
                              previous: RoadTestAnalyticsFormatter.speedText(previous.maxSpeedKmh),
                              delta: RoadTestAnalyticsFormatter.deltaText(comparison.maxSpeedDeltaKmh, unit: "km/h", digits: 1))
                comparisonRow(label: "能耗估算",
                              current: RoadTestAnalyticsFormatter.consumptionText(summary.consumptionPercentPerKm),
                              previous: RoadTestAnalyticsFormatter.consumptionText(previous.consumptionPercentPerKm),
                              delta: RoadTestAnalyticsFormatter.deltaText(comparison.consumptionDeltaPercentPerKm, unit: "%/km"))
            } else {
                Text("这是最早一条录制，没有上一条可对比。")
                    .font(.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(12)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("roadtest-comparison")
    }

    private func comparisonRow(label: String, current: String, previous: String, delta: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 64, alignment: .leading)
            Text(current)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(previous)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(delta)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.toneA)
                .frame(width: 92, alignment: .trailing)
        }
    }
}

// MARK: - Charts

struct RoadTestLineChart: View {
    let series: [RoadTestSeriesPoint]
    let duration: Double
    let color: Color
    let valueRange: ClosedRange<Double>
    let topLabel: String
    let bottomLabel: String
    let emptyText: String

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                let size = proxy.size
                let points = RoadTestChartGeometry.normalizedPoints(
                    series: series, duration: duration, valueRange: valueRange)
                ZStack {
                    gridLines(size: size)
                    if points.count >= 2 {
                        areaPath(points: points, size: size)
                            .fill(color.opacity(0.14))
                        linePath(points: points, size: size)
                            .stroke(color, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    } else if let point = points.first {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                            .position(x: point.x * size.width, y: point.y * size.height)
                    }
                }
            }
            if series.isEmpty {
                VStack(spacing: 4) {
                    Text(RoadTestAnalyticsFormatter.noData)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.textSecondary)
                    Text(emptyText)
                        .font(.caption2)
                        .foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(height: 150)
        .overlay(alignment: .topLeading) {
            Text(topLabel)
                .padding(.leading, 3)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Palette.textSecondary)
        }
        .overlay(alignment: .bottomLeading) {
            Text(bottomLabel)
                .padding(.leading, 3)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private func gridLines(size: CGSize) -> some View {
        Path { path in
            for i in 0...4 {
                let y = size.height * CGFloat(i) / 4
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            for i in 0...4 {
                let x = size.width * CGFloat(i) / 4
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
        }
        .stroke(Palette.border.opacity(0.55), lineWidth: 0.5)
    }

    private func linePath(points: [RoadTestChartPoint], size: CGSize) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
            for point in points.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            }
        }
    }

    private func areaPath(points: [RoadTestChartPoint], size: CGSize) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: first.x * size.width, y: size.height))
            path.addLine(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
            for point in points.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            }
            path.addLine(to: CGPoint(x: last.x * size.width, y: size.height))
            path.closeSubpath()
        }
    }
}

struct RoadTestGearDistributionView: View {
    let shares: [RoadTestGearShare]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(shares, id: \.gear) { share in
                        Rectangle()
                            .fill(roadTestGearColor(share.gear))
                            .frame(width: max(2, proxy.size.width * CGFloat(share.fraction)))
                    }
                }
            }
            .frame(height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            ForEach(shares, id: \.gear) { share in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(roadTestGearColor(share.gear))
                        .frame(width: 10, height: 10)
                    Text(share.gear)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Palette.text)
                        .frame(width: 36, alignment: .leading)
                    Text(RoadTestAnalyticsFormatter.durationText(share.seconds))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                    Spacer()
                    Text(String(format: "%.1f%%", share.fraction * 100))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Palette.text)
                }
            }
        }
    }
}

// MARK: - Shared helpers

func roadTestGearColor(_ gear: String) -> Color {
    switch gear {
    case "P", "H": return Color.gray
    case "R": return Palette.red
    case "A": return Color.teal
    case "E": return Palette.green
    case "C": return Color.cyan
    case "D": return Palette.toneA
    case "F": return Color.orange
    case "S": return Color.purple
    case "X1": return Color.indigo
    case "X2": return Color.pink
    default: return Color.secondary.opacity(0.6)
    }
}

func roadTestDateText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "M月d日 HH:mm"
    return formatter.string(from: date)
}

import UIKit
import MiOSFlasherCore

/// 路测合成视频片尾数据图表页（build47）：1280×720 静态图。
/// 内容全部来自 `RoadTestAnalytics` 对真实录制的统计；无数据项画「无数据」，
/// 不推算。电量为 BMS 百分比变化估算（%/km），不换算 Wh。
enum RoadTestDataPageRenderer {
    private static let bg = UIColor(red: 0.043, green: 0.055, blue: 0.078, alpha: 1)
    private static let panel = UIColor(red: 0.078, green: 0.094, blue: 0.129, alpha: 1)
    private static let panelStroke = UIColor(red: 0.15, green: 0.19, blue: 0.25, alpha: 1)
    private static let textPrimary = UIColor.white
    private static let textSecondary = UIColor(white: 0.68, alpha: 1)
    private static let accent = UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1)
    private static let batteryColor = UIColor(red: 0.30, green: 0.85, blue: 0.55, alpha: 1)
    private static let amber = UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1)

    static func render(summary: RoadTestSummary, themeTitle: String) -> UIImage {
        let size = CGSize(width: RoadTestCompositeLayout.canvasWidth,
                          height: RoadTestCompositeLayout.canvasHeight)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            bg.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            drawHeader(summary: summary, themeTitle: themeTitle)
            drawMetricTiles(summary: summary)
            drawSpeedChart(summary: summary)
            drawBatteryChart(summary: summary)
            drawGearDistribution(summary: summary)
            drawFooter(summary: summary)
        }
    }

    // MARK: - Sections

    private static func drawHeader(summary: RoadTestSummary, themeTitle: String) {
        accent.setFill()
        UIBezierPath(roundedRect: CGRect(x: 40, y: 34, width: 6, height: 44), cornerRadius: 3).fill()
        drawText("路测数据汇总", at: CGPoint(x: 60, y: 30),
                 font: .systemFont(ofSize: 40, weight: .bold), color: textPrimary)
        let date = roadTestDateText(summary.createdAt)
        drawText("\(summary.name) · \(date) · 主题 \(themeTitle)",
                 at: CGPoint(x: 60, y: 76),
                 font: .systemFont(ofSize: 19, weight: .regular), color: textSecondary)
        let badge = summary.isSynthetic ? "合成示例 · 非真实车辆数据" : "真实录制数据"
        let badgeColor = summary.isSynthetic ? amber : batteryColor
        let badgeFont = UIFont.systemFont(ofSize: 20, weight: .semibold)
        let badgeWidth = (badge as NSString).size(withAttributes: [.font: badgeFont]).width + 28
        let badgeRect = CGRect(x: 1240 - badgeWidth, y: 36, width: badgeWidth, height: 38)
        badgeColor.withAlphaComponent(0.16).setFill()
        UIBezierPath(roundedRect: badgeRect, cornerRadius: 19).fill()
        badgeColor.withAlphaComponent(0.5).setStroke()
        UIBezierPath(roundedRect: badgeRect, cornerRadius: 19).stroke()
        drawText(badge, at: CGPoint(x: badgeRect.minX + 14, y: badgeRect.minY + 7),
                 font: badgeFont, color: badgeColor)
    }

    private static func drawMetricTiles(summary: RoadTestSummary) {
        let tiles: [(label: String, value: String, note: String)] = [
            ("里程", RoadTestAnalyticsFormatter.distanceText(summary.distanceKm),
             summary.distanceSource.map { "来源：\($0.label)" } ?? "无里程/速度/GPS 数据"),
            ("时长", RoadTestAnalyticsFormatter.durationText(summary.durationSeconds),
             movementNote(summary)),
            ("最高速度", RoadTestAnalyticsFormatter.speedText(summary.maxSpeedKmh),
             summary.hasSpeedData ? "\(summary.speedSampleCount) 个速度采样" : "无速度采样"),
            ("平均速度", RoadTestAnalyticsFormatter.speedText(summary.averageSpeedKmh),
             summary.hasSpeedData ? "速度采样时间加权" : "里程 ÷ 时长"),
            ("电量（起 → 止）", batteryRangeText(summary), batteryNote(summary)),
            ("能耗估算", RoadTestAnalyticsFormatter.consumptionText(summary.consumptionPercentPerKm),
             consumptionNote(summary))
        ]
        let origin = CGPoint(x: 40, y: 118)
        let tileSize = CGSize(width: 176, height: 128)
        let gap: CGFloat = 12
        for (index, tile) in tiles.enumerated() {
            let col = index % 2
            let row = index / 2
            let rect = CGRect(x: origin.x + CGFloat(col) * (tileSize.width + gap),
                              y: origin.y + CGFloat(row) * (tileSize.height + gap),
                              width: tileSize.width, height: tileSize.height)
            panel.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 12).fill()
            panelStroke.setStroke()
            UIBezierPath(roundedRect: rect, cornerRadius: 12).stroke()
            drawText(tile.label, at: CGPoint(x: rect.minX + 14, y: rect.minY + 12),
                     font: .systemFont(ofSize: 17, weight: .medium), color: textSecondary)
            drawFittedText(tile.value, in: CGRect(x: rect.minX + 14, y: rect.minY + 40,
                                                  width: rect.width - 28, height: 44),
                           font: .monospacedDigitSystemFont(ofSize: 32, weight: .bold),
                           color: textPrimary)
            drawText(tile.note, at: CGPoint(x: rect.minX + 14, y: rect.minY + 92),
                     font: .systemFont(ofSize: 14, weight: .regular), color: textSecondary)
        }
    }

    private static func drawSpeedChart(summary: RoadTestSummary) {
        let rect = CGRect(x: 436, y: 118, width: 804, height: 208)
        let top = max(10, ((summary.maxSpeedKmh ?? 0) / 10).rounded(.up) * 10)
        drawChart(in: rect, title: "速度曲线",
                  series: summary.speedSeries, duration: summary.durationSeconds,
                  range: 0...top, color: accent,
                  topLabel: RoadTestAnalyticsFormatter.speedText(top), bottomLabel: "0",
                  emptyText: "录制未包含速度采样")
    }

    private static func drawBatteryChart(summary: RoadTestSummary) {
        let rect = CGRect(x: 436, y: 342, width: 804, height: 208)
        drawChart(in: rect, title: "电量曲线（BMS）",
                  series: summary.batterySeries, duration: summary.durationSeconds,
                  range: 0...100, color: batteryColor,
                  topLabel: "100%", bottomLabel: "0%",
                  emptyText: "录制未包含电量采样")
    }

    private static func drawGearDistribution(summary: RoadTestSummary) {
        let rect = CGRect(x: 40, y: 566, width: 1200, height: 100)
        panel.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 12).fill()
        panelStroke.setStroke()
        UIBezierPath(roundedRect: rect, cornerRadius: 12).stroke()
        drawText("档位分布（按时长）", at: CGPoint(x: rect.minX + 16, y: rect.minY + 10),
                 font: .systemFont(ofSize: 18, weight: .semibold), color: textPrimary)
        guard !summary.gearShares.isEmpty else {
            drawText(RoadTestAnalyticsFormatter.noData,
                     at: CGPoint(x: rect.minX + 16, y: rect.minY + 44),
                     font: .systemFont(ofSize: 18, weight: .regular), color: textSecondary)
            return
        }
        let barRect = CGRect(x: rect.minX + 16, y: rect.minY + 42, width: rect.width - 32, height: 24)
        var cursorX = barRect.minX
        for share in summary.gearShares {
            let width = max(3, barRect.width * CGFloat(share.fraction))
            gearUIColor(share.gear).setFill()
            UIBezierPath(rect: CGRect(x: cursorX, y: barRect.minY, width: width, height: barRect.height)).fill()
            cursorX += width
        }
        // Legend chips on one line; wrap to a second row if needed.
        var legendX = rect.minX + 16
        var legendY = rect.minY + 74
        let legendFont = UIFont.systemFont(ofSize: 15, weight: .medium)
        for share in summary.gearShares {
            let label = "\(share.gear) \(String(format: "%.1f%%", share.fraction * 100))"
            let labelWidth = (label as NSString).size(withAttributes: [.font: legendFont]).width
            if legendX + 16 + labelWidth > rect.maxX - 16 {
                legendX = rect.minX + 16
                legendY += 20
            }
            gearUIColor(share.gear).setFill()
            UIBezierPath(roundedRect: CGRect(x: legendX, y: legendY + 3, width: 11, height: 11),
                         cornerRadius: 2).fill()
            drawText(label, at: CGPoint(x: legendX + 16, y: legendY),
                     font: legendFont, color: textSecondary)
            legendX += 16 + labelWidth + 18
        }
    }

    private static func drawFooter(summary: RoadTestSummary) {
        let source = summary.distanceSource?.label ?? RoadTestAnalyticsFormatter.noData
        drawText("里程来源：\(source) · 电量为 BMS 百分比变化估算（%/km，不换算 Wh）· 无数据项不推算 · MiOSFlasher",
                 at: CGPoint(x: 40, y: 684),
                 font: .systemFont(ofSize: 15, weight: .regular), color: textSecondary)
    }

    // MARK: - Chart drawing

    private static func drawChart(in rect: CGRect, title: String,
                                  series: [RoadTestSeriesPoint], duration: Double,
                                  range: ClosedRange<Double>, color: UIColor,
                                  topLabel: String, bottomLabel: String, emptyText: String) {
        panel.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 12).fill()
        panelStroke.setStroke()
        UIBezierPath(roundedRect: rect, cornerRadius: 12).stroke()
        drawText(title, at: CGPoint(x: rect.minX + 16, y: rect.minY + 10),
                 font: .systemFont(ofSize: 18, weight: .semibold), color: textPrimary)

        let plot = CGRect(x: rect.minX + 64, y: rect.minY + 44,
                          width: rect.width - 84, height: rect.height - 76)
        // Grid
        panelStroke.withAlphaComponent(0.55).setStroke()
        for i in 0...4 {
            let y = plot.minY + plot.height * CGFloat(i) / 4
            let line = UIBezierPath()
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            line.lineWidth = 1
            line.stroke()
        }
        drawText(topLabel, at: CGPoint(x: rect.minX + 12, y: plot.minY - 4),
                 font: .monospacedDigitSystemFont(ofSize: 14, weight: .regular), color: textSecondary)
        drawText(bottomLabel, at: CGPoint(x: rect.minX + 12, y: plot.maxY - 14),
                 font: .monospacedDigitSystemFont(ofSize: 14, weight: .regular), color: textSecondary)
        drawText("0:00", at: CGPoint(x: plot.minX, y: plot.maxY + 6),
                 font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular), color: textSecondary)
        let endText = RoadTestAnalyticsFormatter.durationText(duration)
        let endWidth = (endText as NSString).size(
            withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)]).width
        drawText(endText, at: CGPoint(x: plot.maxX - endWidth, y: plot.maxY + 6),
                 font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular), color: textSecondary)

        let points = RoadTestChartGeometry.normalizedPoints(series: series, duration: duration,
                                                            valueRange: range)
        guard !points.isEmpty else {
            drawCenteredText(RoadTestAnalyticsFormatter.noData, in: plot,
                             font: .systemFont(ofSize: 22, weight: .semibold), color: textSecondary)
            drawCenteredText(emptyText, in: plot.offsetBy(dx: 0, dy: 30),
                             font: .systemFont(ofSize: 15, weight: .regular), color: textSecondary)
            return
        }
        let cgPoints = points.map {
            CGPoint(x: plot.minX + $0.x * plot.width, y: plot.minY + $0.y * plot.height)
        }
        if cgPoints.count >= 2 {
            // Area fill
            let area = UIBezierPath()
            area.move(to: CGPoint(x: cgPoints[0].x, y: plot.maxY))
            for point in cgPoints { area.addLine(to: point) }
            area.addLine(to: CGPoint(x: cgPoints[cgPoints.count - 1].x, y: plot.maxY))
            area.close()
            color.withAlphaComponent(0.16).setFill()
            area.fill()
            // Line
            let line = UIBezierPath()
            line.move(to: cgPoints[0])
            for point in cgPoints.dropFirst() { line.addLine(to: point) }
            line.lineWidth = 3
            line.lineJoinStyle = .round
            color.setStroke()
            line.stroke()
        }
        // Endpoint dots
        color.setFill()
        for point in [cgPoints.first, cgPoints.last].compactMap({ $0 }) {
            UIBezierPath(ovalIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)).fill()
        }
    }

    // MARK: - Notes

    private static func movementNote(_ summary: RoadTestSummary) -> String {
        guard let moving = summary.movingSeconds, let stopped = summary.stoppedSeconds else {
            return "行驶/停车无数据"
        }
        return "行驶 \(RoadTestAnalyticsFormatter.durationText(moving)) · 停车 \(RoadTestAnalyticsFormatter.durationText(stopped))"
    }

    private static func batteryRangeText(_ summary: RoadTestSummary) -> String {
        guard summary.hasBatteryData else { return RoadTestAnalyticsFormatter.noData }
        return "\(RoadTestAnalyticsFormatter.percentText(summary.batteryStartPercent)) → \(RoadTestAnalyticsFormatter.percentText(summary.batteryEndPercent))"
    }

    private static func batteryNote(_ summary: RoadTestSummary) -> String {
        guard summary.hasBatteryData else { return "BMS 无电量采样" }
        var note = "下降 \(RoadTestAnalyticsFormatter.percentPointsText(summary.batteryConsumedPercent))"
        if summary.batteryIncludesCharging {
            note += " · 含充电"
        }
        return note
    }

    private static func consumptionNote(_ summary: RoadTestSummary) -> String {
        guard summary.consumptionPercentPerKm != nil else {
            if !summary.hasBatteryData { return "无电量数据" }
            if summary.distanceKm == nil { return "无里程数据" }
            return "录制内电量未下降"
        }
        return "下降百分点 ÷ 里程"
    }

    private static func gearUIColor(_ gear: String) -> UIColor {
        switch gear {
        case "P", "H": return UIColor(white: 0.55, alpha: 1)
        case "R": return UIColor(red: 1.0, green: 0.36, blue: 0.36, alpha: 1)
        case "A": return UIColor(red: 0.20, green: 0.75, blue: 0.72, alpha: 1)
        case "E": return batteryColor
        case "C": return UIColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1)
        case "D": return accent
        case "F": return UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 1)
        case "S": return UIColor(red: 0.66, green: 0.46, blue: 1.0, alpha: 1)
        case "X1": return UIColor(red: 0.45, green: 0.50, blue: 1.0, alpha: 1)
        case "X2": return UIColor(red: 1.0, green: 0.45, blue: 0.70, alpha: 1)
        default: return UIColor(white: 0.40, alpha: 1)
        }
    }

    // MARK: - Text helpers

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: font,
            .foregroundColor: color
        ])
    }

    private static func drawFittedText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        var fitted = font
        while fitted.pointSize > 14,
              (text as NSString).size(withAttributes: [.font: fitted]).width > rect.width {
            fitted = fitted.withSize(fitted.pointSize - 2)
        }
        drawText(text, at: CGPoint(x: rect.minX, y: rect.minY), font: fitted, color: color)
    }

    private static func drawCenteredText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        let size = (text as NSString).size(withAttributes: [.font: font])
        drawText(text, at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                 font: font, color: color)
    }
}

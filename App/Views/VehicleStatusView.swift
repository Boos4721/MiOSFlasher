import SwiftUI
import MiOSFlasherCore

/// 只读车况页（build47）：连接、版本、电量、里程、档位与当前主题汇总。
struct VehicleStatusView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onGoConnect: () -> Void = {}

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if let error = model.vehicleStatusError {
                        MessageBanner(tone: .warning, message: error)
                            .operationExpand(active: model.vehicleStatusError != nil)
                    }
                    if model.vehicleStatusRefreshing && model.vehicleStatusSnapshot == nil {
                        LoadingStateCard(title: "正在只读刷新车况…",
                                         message: "读取版本、BLE 信号与已验证寄存器（不写入任何寄存器）。")
                    } else if let snapshot = model.vehicleStatusSnapshot {
                        summaryCard(snapshot)
                            .cardEntrance(index: 0)
                        ForEach(Array(snapshot.sections.enumerated()), id: \.element.id) { index, section in
                            sectionCard(section).id(section.id)
                                .cardEntrance(index: index + 1)
                        }
                        if snapshot.history.count >= 2 {
                            historyCard(snapshot).id("history")
                        }
                        footerNote
                    } else if !model.authenticated {
                        EmptyStateCard(icon: "car.fill",
                                       title: "尚未连接车辆",
                                       message: "只读车况页需要先连接并认证车辆，才能读取版本、电量、里程与当前主题。连接后回到这里点刷新即可。",
                                       tint: Palette.toneB,
                                       actionTitle: "去连接车辆",
                                       actionIcon: "dot.radiowaves.left.and.right") {
                            dismiss()
                            onGoConnect()
                        }
                    } else {
                        EmptyStateCard(icon: "gauge",
                                       title: "车况尚未刷新",
                                       message: "点右上角刷新，只读探测车辆状态；不会写入任何寄存器。",
                                       tint: Palette.toneB,
                                       actionTitle: "刷新车况",
                                       actionIcon: "arrow.clockwise",
                                       actionDisabled: model.vehicleStatusRefreshing) {
                            model.refreshVehicleStatus()
                        }
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 16)
            }
            .appScrollDismissKeyboard()
            .refreshable {
                Haptics.light()
                await model.refreshVehicleStatusAndWait()
            }
            .onAppear {
                #if DEBUG
                if let anchor = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_VEHICLE_ANCHOR"], !anchor.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        withAnimation(.none) { proxy.scrollTo(anchor, anchor: .top) }
                    }
                }
                #endif
            }
            }
        }
        .onAppear {
            if model.vehicleStatusSnapshot == nil {
                model.refreshVehicleStatus()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("只读车况")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("连接、版本、电量、里程、档位与当前主题 · 只读取，不写入")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                model.refreshVehicleStatus()
            } label: {
                if model.vehicleStatusRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.title3)
                        .foregroundColor(Palette.toneB)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(model.vehicleStatusRefreshing)
            .accessibilityLabel("刷新车况")
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("关闭车况页")
        }
    }

    private func summaryCard(_ snapshot: VehicleStatusSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(Palette.toneA.opacity(0.16))
                    Image(systemName: "car.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Palette.toneA)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.headline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text(snapshot.subheadline)
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                StatusBadge(text: snapshot.sourceLabel, icon: "clock", color: snapshot.isStale ? Palette.amber : Palette.green)
                StatusBadge(text: "更新 \(timeText(snapshot.capturedAt))", icon: "arrow.clockwise", color: Palette.toneB)
                StatusBadge(text: "已验证 \(snapshot.verifiedFieldCount)", icon: "checkmark.circle.fill", color: Palette.green)
                if snapshot.missingFieldCount > 0 {
                    StatusBadge(text: "未应答 \(snapshot.missingFieldCount)", icon: "questionmark.circle.fill", color: Palette.amber)
                }
            }
            if model.vehicleStatusRefreshing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在刷新，当前显示上次读数…")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                    Spacer()
                }
            }
            if snapshot.isCachedLastConnected {
                MessageBanner(tone: .warning,
                              message: "上次连接车辆信息（缓存）：捕获于 \(fullTimeText(snapshot.capturedAt))，非实时数据。连接并认证后点刷新读取实时车况。")
            } else if !model.authenticated {
                MessageBanner(tone: .warning,
                              message: "尚未完成车辆认证：当前只显示已知连接信息。连接并认证后点刷新读取完整车况。")
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("vehicle-status-summary")
    }

    private func sectionCard(_ section: VehicleStatusSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: section.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text(section.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            if let subtitle = section.subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(section.rows) { row in
                statusRow(row)
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("vehicle-status-section-\(section.id)")
    }

    private func statusRow(_ row: VehicleStatusRow) -> some View {
        let color = toneColor(row.tone)
        return HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous)
                    .fill(color.opacity(0.12))
                Image(systemName: row.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(color)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                if let detail = row.detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(row.value)
                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                .foregroundColor(row.value == "未读取" ? Palette.muted : color)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                // 数值刷新平滑过渡：等宽数字不跳宽，iOS 16+ 数字滚动，
                // 减弱动态效果时只淡入。未读取/缓存标注逻辑不变。
                .monospacedDigit()
                .modifier(NumericValueTransition(reduceMotion: reduceMotion))
                .animation(reduceMotion ? Motion.fade : Motion.standard, value: row.value)
        }
        .padding(Layout.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(color.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(color.opacity(0.26), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle-status-row-\(row.id)")
        .accessibilityLabel("\(row.title)：\(row.value)\(row.detail.map { "，\($0)" } ?? "")")
    }

    private func historyCard(_ snapshot: VehicleStatusSnapshot) -> some View {
        let soc = VehicleInfoHistory.series(snapshot.history) { $0.socPercent }
        let voltage = VehicleInfoHistory.series(snapshot.history) { $0.voltageV }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("历史读数")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Text("最近 \(snapshot.history.count) 次刷新")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
            }
            if soc.count >= 2 {
                sparkline(title: "电量", values: soc, unit: "%", color: Palette.toneA)
            }
            if voltage.count >= 2 {
                sparkline(title: "电池电压", values: voltage, unit: "V", color: Palette.toneB)
            }
            Text("每次只读刷新追加一条（最多保留 200 条）；曲线只连接真实读数，缺测不补点。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("vehicle-status-history")
    }

    private func sparkline(title: String, values: [Double], unit: String, color: Color) -> some View {
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? 0
        let span = max(maxValue - minValue, 0.0001)
        // 上下留边距，避免峰值贴边被裁；曲线只连接真实读数，缺测不补点。
        let paddedMin = minValue - span * 0.12
        let paddedSpan = span * 1.24
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Text(String(format: "%.1f–%.1f %@", minValue, maxValue, unit))
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .monospacedDigit()
                    .animation(reduceMotion ? Motion.fade : Motion.standard,
                               value: "\(minValue)-\(maxValue)-\(values.count)")
                if let last = values.last {
                    Text(String(format: "最新 %.1f %@", last, unit))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(color)
                        .monospacedDigit()
                        .modifier(NumericValueTransition(reduceMotion: reduceMotion))
                        .animation(reduceMotion ? Motion.fade : Motion.standard, value: last)
                }
            }
            GeometryReader { geo in
                let points = values.enumerated().map { index, value in
                    CGPoint(x: geo.size.width * CGFloat(index) / CGFloat(max(values.count - 1, 1)),
                            y: geo.size.height * (1 - CGFloat((value - paddedMin) / paddedSpan)))
                }
                ZStack {
                    // 面积填充淡色，帮助读趋势；不改变读数本身。
                    SmoothSparklinePath(points: points, closedToBottom: geo.size.height)
                        .fill(color.opacity(0.12))
                    SmoothSparklinePath(points: points, closedToBottom: nil)
                        .stroke(color, style: StrokeStyle(lineWidth: 2,
                                                           lineCap: .round, lineJoin: .round))
                    if let lastPoint = points.last {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().stroke(Palette.surface, lineWidth: 1.5))
                            .position(lastPoint)
                    }
                }
                .animation(reduceMotion ? Motion.fade : Motion.expand,
                           value: values)
            }
            .frame(height: 44)
            .accessibilityLabel("\(title)历史曲线，\(values.count) 个读数，最新 \(values.last.map { String(format: "%.1f %@", $0, unit) } ?? "无")")
        }
    }

    private var footerNote: some View {
        Text("说明：电量只用 BMS/BFG 只读寄存器（哨兵值显示未读取）；总容量/剩余容量/电池电压/仪表电量/表盘·彩屏·中控版本/骑行模式来自乐干面协议只读寄存器，读数不合理时显示未读取。当前主题只读目录，Wi-Fi 未就绪时显示未读取。")
            .font(.caption2)
            .foregroundColor(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func toneColor(_ tone: VehicleStatusTone) -> Color {
        switch tone {
        case .good: return Palette.green
        case .warning: return Palette.amber
        case .bad: return Palette.red
        case .info: return Palette.toneB
        case .neutral: return Palette.muted
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm:ss" : "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func fullTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// 数值变化过渡：iOS 16+ 数字滚动，旧系统/减弱动态效果时淡入。
private struct NumericValueTransition: ViewModifier {
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *), !reduceMotion {
            content.contentTransition(.numericText())
        } else {
            content.contentTransition(.opacity)
        }
    }
}

/// 历史曲线平滑路径：Catmull-Rom 转三次贝塞尔，只平滑连线不补造读数点。
/// points 变化时 Shape 可动画，新读数追加时曲线平滑过渡。
private struct SmoothSparklinePath: Shape {
    var points: [CGPoint]
    var closedToBottom: CGFloat?

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(points.last?.x ?? 0, points.last?.y ?? 0) }
        set { _ = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
        } else if points.count > 2 {
            for index in 0..<(points.count - 1) {
                let p0 = points[max(index - 1, 0)]
                let p1 = points[index]
                let p2 = points[index + 1]
                let p3 = points[min(index + 2, points.count - 1)]
                let control1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6,
                                       y: p1.y + (p2.y - p0.y) / 6)
                let control2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6,
                                       y: p2.y - (p3.y - p1.y) / 6)
                path.addCurve(to: p2, control1: control1, control2: control2)
            }
        }
        if let closedToBottom, let last = points.last {
            path.addLine(to: CGPoint(x: last.x, y: closedToBottom))
            path.addLine(to: CGPoint(x: first.x, y: closedToBottom))
            path.closeSubpath()
        }
        return path
    }
}

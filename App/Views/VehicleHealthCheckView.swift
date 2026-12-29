import SwiftUI
import MiOSFlasherCore

/// N3 刷前 / 一键启用前只读车辆体检结果清单。
struct VehicleHealthCheckView: View {
    @EnvironmentObject private var model: AppModel
    let request: VehicleHealthCheckRequest
    @State private var acknowledgedWarnings = false

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if model.vehicleHealthCheckRunning {
                        runningCard
                    } else if let report = model.vehicleHealthCheckReport {
                        verdictCard(report)
                        checklistCard(report)
                        if report.isBlocked {
                            blockReasonsCard(report)
                        }
                        if acknowledgementRequired(report) {
                            confirmToggleCard(report)
                        }
                        actionButtons(report)
                    } else {
                        MessageBanner(tone: .info, message: "正在准备体检…")
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 16)
            }
        }
        .interactiveDismissDisabled()
        .onDisappear {
            if model.vehicleHealthCheckRequest?.id == request.id {
                model.cancelVehicleHealthCheck()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(request.purpose.title)
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text(request.subject)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("只读 BLE 体检：只读取已验证寄存器；未验证项不会硬阻止，继续前需显式确认。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                model.cancelVehicleHealthCheck()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("取消车辆体检")
        }
    }

    private var runningCard: some View {
        InsetPanel {
            HStack(spacing: 10) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在只读探测车辆…")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text("读取 TFT 版本、F6 充电候选寄存器、BLE RSSI 与激活槽位（不写入任何寄存器；体检不读取车辆电量）。")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier("vehicle-health-running")
    }

    private func verdictCard(_ report: VehicleHealthReport) -> some View {
        let tone = verdictTone(report)
        let title: String
        switch report.verdict {
        case .ok: title = "体检通过：全部项目正常"
        case .warning: title = "需要显式确认：存在警告或未验证项"
        case .blocked: title = "已阻止：检测到硬性异常"
        }
        return VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: tone,
                          message: report.summary,
                          title: title)
            HStack(spacing: 8) {
                countPill("正常", count: count(report, .ok), color: Palette.green)
                countPill("警告", count: count(report, .warning), color: Palette.amber)
                countPill("未验证", count: count(report, .unverified), color: Palette.textSecondary)
                countPill("异常", count: count(report, .abnormal), color: Palette.red)
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(tone.color.opacity(0.4), lineWidth: 1))
        .accessibilityIdentifier("vehicle-health-verdict")
    }

    private func countPill(_ title: String, count: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.system(.footnote, design: .monospaced).weight(.bold))
                .foregroundColor(color)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundColor(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous).stroke(color.opacity(0.35), lineWidth: 1))
    }

    private func checklistCard(_ report: VehicleHealthReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("检查清单（只读已验证寄存器）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            ForEach(report.items, id: \.kind) { item in
                checklistRow(item)
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func checklistRow(_ item: VehicleHealthItem) -> some View {
        let color = statusColor(item.status)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: statusIcon(item.status))
                .font(.footnote.weight(.bold))
                .foregroundColor(color)
                .frame(width: 20)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer(minLength: 4)
                    StatusBadge(text: item.status.label,
                                icon: statusIcon(item.status),
                                color: color)
                }
                Text(item.detail)
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Layout.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(color.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(color.opacity(0.30), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle-health-item-\(item.kind.rawValue)")
        .accessibilityLabel("\(item.title)：\(item.status.label)，\(item.detail)")
    }

    private func blockReasonsCard(_ report: VehicleHealthReport) -> some View {
        MessageBanner(tone: .error,
                      message: report.blockingReasons.joined(separator: "\n"),
                      title: "阻止原因（必须解决后才能继续）",
                      guidance: "请先处理以上硬性异常（例如重新连接目标车辆、确认目标固件包版本）后再试。低版本升级与高版本强制降级走强警告二次确认，不在此阻止。")
            .accessibilityIdentifier("vehicle-health-block-reasons")
    }

    /// build81：已勾选「不保留主题数据」且为刷机场景（手动/一键）。
    private var discardThemeDataActive: Bool {
        model.flashDiscardThemeData && isFirmwareFlashAction
    }

    /// 跨版本等体检警告与删主题强警告合并为同一个勾选确认，不重复弹窗。
    private func acknowledgementRequired(_ report: VehicleHealthReport) -> Bool {
        ThemeDataWipePolicy.acknowledgementRequired(
            reportRequiresExplicitConfirmation: report.requiresExplicitConfirmation,
            discardThemeData: model.flashDiscardThemeData,
            isFirmwareFlash: isFirmwareFlashAction)
    }

    private var isFirmwareFlashAction: Bool {
        switch request.action {
        case .manualFlash, .pipelineFlash: return true
        case .themeOneTapBuiltin, .themeOneTapFile: return false
        }
    }

    private func confirmToggleCard(_ report: VehicleHealthReport) -> some View {
        InsetPanel(tint: discardThemeDataActive ? Palette.red : Palette.amber) {
            VStack(alignment: .leading, spacing: 8) {
                if discardThemeDataActive {
                    Label("不保留主题数据强警告", systemImage: "trash.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.red)
                    Text(ThemeDataWipePolicy.strongWarning)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $acknowledgedWarnings) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(acknowledgementTitle(report))
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text(report.hasUnverifiedItems
                             ? "未验证项不代表异常；体检不读取车辆电量，请自行确认电量充足、TFT 版本与连接状态后再继续。"
                             : "请确认已了解以上警告内容后再继续。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.amber)
                .accessibilityIdentifier("vehicle-health-ack-toggle")
            }
        }
    }

    private func acknowledgementTitle(_ report: VehicleHealthReport) -> String {
        switch (isCrossVersion(report), discardThemeDataActive) {
        case (true, true): return "我已阅读跨版本与删主题强警告，仍要继续（二次确认）"
        case (true, false): return "我已阅读跨版本强警告，仍要继续（二次确认）"
        case (false, true): return "我已阅读删主题强警告，主题删除不可恢复，仍要继续（二次确认）"
        case (false, false): return "我已核对以上警告 / 未验证项，仍要继续"
        }
    }

    private func actionButtons(_ report: VehicleHealthReport) -> some View {
        let enabled = continueEnabled(report)
        return VStack(alignment: .leading, spacing: 8) {
            AdaptiveActionRow {
                AppButton(title: "取消",
                          icon: "xmark",
                          tone: .neutral,
                          accessibilityLabel: "取消并返回") {
                    model.cancelVehicleHealthCheck()
                }
                AppButton(title: continueTitle(report),
                          icon: continueIcon(report),
                          tone: continueTone(report),
                          filled: enabled,
                          disabled: !enabled,
                          accessibilityLabel: continueTitle(report)) {
                    model.confirmVehicleHealthCheck()
                }
            }
            if !enabled && !report.isBlocked {
                Text("请先勾选上方确认项后再继续。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
            }
        }
        .accessibilityIdentifier("vehicle-health-actions")
    }

    private func isCrossVersion(_ report: VehicleHealthReport) -> Bool {
        report.items.contains { $0.kind == .tftVersion && $0.status == .warning }
    }

    private func continueEnabled(_ report: VehicleHealthReport) -> Bool {
        if report.isBlocked { return false }
        if acknowledgementRequired(report) { return acknowledgedWarnings }
        return true
    }

    private func continueTitle(_ report: VehicleHealthReport) -> String {
        if report.isBlocked { return "已阻止" }
        if acknowledgementRequired(report) { return "仍要继续" }
        return "确认继续"
    }

    private func continueIcon(_ report: VehicleHealthReport) -> String {
        if report.isBlocked { return "hand.raised.fill" }
        if acknowledgementRequired(report) { return "exclamationmark.triangle.fill" }
        return "checkmark.shield.fill"
    }

    private func continueTone(_ report: VehicleHealthReport) -> AppButtonTone {
        if report.isBlocked { return .danger }
        if acknowledgementRequired(report) { return .warning }
        return .accent
    }

    private func verdictTone(_ report: VehicleHealthReport) -> BannerTone {
        switch report.verdict {
        case .ok: return .success
        case .warning: return .warning
        case .blocked: return .error
        }
    }

    private func count(_ report: VehicleHealthReport, _ status: VehicleHealthStatus) -> Int {
        report.items.filter { $0.status == status }.count
    }

    private func statusColor(_ status: VehicleHealthStatus) -> Color {
        switch status {
        case .ok: return Palette.green
        case .warning: return Palette.amber
        case .unverified: return Palette.textSecondary
        case .abnormal: return Palette.red
        }
    }

    private func statusIcon(_ status: VehicleHealthStatus) -> String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .unverified: return "questionmark.circle.fill"
        case .abnormal: return "xmark.octagon.fill"
        }
    }
}

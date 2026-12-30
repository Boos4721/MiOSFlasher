import SwiftUI
import UIKit
import MiOSFlasherCore

// MARK: - Home (flash) tab

struct FlashHomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showFirmwarePicker = false
    // 折叠状态上提到页面层：卡片回收/重建时展开状态不丢失（build82/83）。
    @State private var progressExpanded = false
    @State private var pairingHelpExpanded = false
    @State private var myCarExpanded = false
    @State private var myCarExpansionInitialized = false
    @State private var wifiStepsExpanded = false
    @State private var firmwareVersionsExpanded = UIDemo.firmwareVersionsDemoExpanded

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    // iOS 17 以下回 VStack：只有五张卡，LazyVStack 回收+变高估算在
                    // 拖滚动条快速长滑时卡片错位残影（build82 复测）；VStack 无回收，
                    // 配合旧系统阴影降档与 SectionCard 合成隔离。iOS 17+ 保持懒加载。
                    Group {
                        if Motion.isLegacyOS {
                            VStack(spacing: Layout.sectionSpacing) { flashCards }
                        } else {
                            LazyVStack(spacing: Layout.sectionSpacing) { flashCards }
                        }
                    }
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.top, 14)
                    .padding(.bottom, Layout.tabBarClearance)
                }
                .appScrollDismissKeyboard()
                .onAppear {
                    if let anchor = UIDemo.initialFlashScrollAnchor {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            if anchor == "hotspot-fallback" {
                                proxy.scrollTo("wifi", anchor: .top)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    proxy.scrollTo(anchor, anchor: .top)
                                }
                            } else if anchor == "pipeline-confirm" || anchor == "pipeline-failure" {
                                proxy.scrollTo("pipeline", anchor: .top)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    proxy.scrollTo(anchor, anchor: .center)
                                }
                            } else {
                                proxy.scrollTo(anchor, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showFirmwarePicker) {
            DocumentPicker(
                onPick: { url in
                    showFirmwarePicker = false
                    model.pickFirmwareFile(url: url)
                },
                onCancel: {
                    showFirmwarePicker = false
                    model.log("已取消选择固件")
                }
            )
        }
    }

    @ViewBuilder
    private var flashCards: some View {
                    FlashGuardBanner()
                        .id("flash-guard")
                        .operationExpand(active: model.flashGuardBannerText != nil
                                         || model.flashGuardResumeMessage != nil)
                    FlashPipelineCard(progressExpanded: $progressExpanded)
                        .cardEntrance(index: 0)
                        .id("pipeline")
                    ConnectionCard(pairingHelpExpanded: $pairingHelpExpanded,
                               myCarExpanded: $myCarExpanded,
                               myCarExpansionInitialized: $myCarExpansionInitialized)
                        .cardEntrance(index: 1)
                        .id("connection")
                    WifiCard(stepsExpanded: $wifiStepsExpanded)
                        .cardEntrance(index: 2)
                        .id("wifi")
                    OtaCard(showFirmwarePicker: $showFirmwarePicker,
                            firmwareVersionsExpanded: $firmwareVersionsExpanded)
                        .cardEntrance(index: 3)
                        .id("ota")
                    SmartRangeCard()
                        .cardEntrance(index: 4)
                        .id("smart-range")
                    Color.clear
                        .frame(height: 1)
                        .id("flash-end")
    }

}

/// build81「不保留主题数据」勾选：一键刷机确认面板与手动刷机卡共用。
/// 默认不勾（保留）；勾选即显示强警告，确认口径与跨版本强警告合并（体检页同一勾选确认）。
struct DiscardThemeDataToggle: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { model.flashDiscardThemeData },
                                 set: { model.flashDiscardThemeData = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("不保留主题数据", systemImage: "trash.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(model.flashDiscardThemeData ? Palette.red : Palette.text)
                    Text("默认保留。勾选后刷写开始前删除车机 /data/mios 下全部 .ntm 主题文件（只删 .ntm，其他文件/目录不动），逐个复查；没删净会中止刷机并逐个报出。")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Palette.red)
            .disabled(model.flashing || model.pipelineConfirmed)
            .accessibilityLabel("不保留主题数据")
            .accessibilityHint("默认保留；勾选后刷前删除全部主题文件且不可恢复")
            if model.flashDiscardThemeData {
                Text(ThemeDataWipePolicy.strongWarning)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.effectiveFlashTransport == .bluetooth {
                Text(model.flashDiscardThemeData
                     ? "当前为蓝牙刷写：已勾选删主题数据会被阻止，删除需要 Wi-Fi。请切回 Wi-Fi，或取消勾选后蓝牙刷（保留主题数据）。"
                     : "当前为蓝牙刷写：蓝牙无法删除主题数据；如需不保留主题数据，请切回 Wi-Fi 再勾选。")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Card 0: one-tap flash pipeline (Item 3)

struct FlashPipelineCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 实时进度卡折叠状态：待命默认折叠，流水线启动/失败/待确认时自动展开，用户可手动折叠/展开。
    @Binding var progressExpanded: Bool
    @State private var pipelineStartedAt: Date?

    private var primaryDisabled: Bool {
        model.pipelineActive || model.flashing || model.busy || model.flashConflictReason != nil
    }

    private var expandAnimation: Animation {
        reduceMotion ? Motion.fade
            : Motion.expand
    }

    private var statusTone: BannerTone {
        if model.pipelineFailure != nil { return .error }
        if model.pipelineFinished { return .success }
        if model.pipelineAwaitingConfirmation { return .warning }
        return .info
    }

    private var primaryTitle: String {
        if model.pipelineActive { return "流水线进行中..." }
        if model.pipelineFinished || model.pipelineFailure != nil { return "重新一键刷机" }
        return "一键刷机"
    }

    /// build83 传输选择：Wi-Fi 默认；蓝牙跳过热点（预览）。
    /// 流水线/刷写进行中锁定，避免中途切换口径。
    private var transportPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("刷写传输", selection: Binding(
                get: { model.flashTransport },
                set: { model.flashTransport = $0 })) {
                ForEach(TftFlashTransport.allCases, id: \.self) { transport in
                    Text(transport == .wifi ? "Wi-Fi（默认）" : "蓝牙（预览）")
                        .tag(transport)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.pipelineActive || model.flashing)
            .accessibilityLabel("刷写传输方式")
            Text(model.flashTransport.detail)
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.flashTransport == .bluetooth, model.flashDiscardThemeData {
                Text("已勾选「不保留主题数据」：蓝牙路径会被阻止，删除主题数据需要 Wi-Fi。")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var body: some View {
        SectionCard(step: "一键",
                    icon: "bolt.horizontal.fill",
                    title: "一键刷机流水线",
                    subtitle: model.flashTransport == .bluetooth
                        ? "连接 → 配对 → 校验 → 蓝牙刷写 → 重启（跳过热点）"
                        : "连接 → 配对 → 热点 → 校验 → 刷写 → 重启",
                    tint: Palette.toneA) {
            transportPicker
            AdaptiveActionRow {
                AppButton(title: primaryTitle,
                          icon: "play.fill", tone: .accent, filled: true,
                          disabled: primaryDisabled,
                          accessibilityLabel: "一键刷机") {
                    model.startFlashPipeline()
                }
                if model.pipelineActive {
                    AppButton(title: "取消流水线", icon: "stop.circle", tone: .danger,
                              accessibilityLabel: "取消流水线") {
                        model.cancelFlashPipeline()
                    }
                }
            }

            if let reason = model.flashConflictReason, !model.pipelineActive {
                MessageBanner(tone: .warning, message: reason)
                    .operationExpand(active: model.flashConflictReason != nil && !model.pipelineActive)
            }

            realtimeProgressCard

            if model.pipelineAwaitingConfirmation, let target = model.pipelineConfirmationTarget {
                confirmationPanel(target)
                    .operationExpand(active: model.pipelineAwaitingConfirmation)
            }

            if let failure = model.pipelineFailure {
                VStack(alignment: .leading, spacing: 8) {
                    MessageBanner(tone: .error,
                                  message: "\(failure.reason)（安全重试阶段：\(failure.retryStage.title)）",
                                  title: "流水线在「\(failure.stage.title)」阶段停止",
                                  guidance: "修复原因后从安全阶段重试；不会跳过刷前确认或 TFT 2.5.15 硬门槛。")
                    AppButton(title: "从「\(failure.retryStage.title)」重试",
                              icon: "arrow.clockwise", tone: .accent, filled: true,
                              disabled: model.flashConflictReason != nil,
                              accessibilityLabel: "从 \(failure.retryStage.title) 重试") {
                        model.retryFlashPipeline()
                    }
                }
                .id("pipeline-failure")
                .operationExpand(active: model.pipelineFailure != nil)
            }
        }
        .id("pipeline-card")
        .onAppear {
            if model.pipelineActive || model.pipelineFailure != nil || model.pipelineAwaitingConfirmation {
                progressExpanded = true
                if pipelineStartedAt == nil { pipelineStartedAt = Date() }
            }
        }
        .onChange(of: model.pipelineActive) { active in
            if active {
                pipelineStartedAt = Date()
                withAnimation(expandAnimation) { progressExpanded = true }
            }
        }
        .onChange(of: model.pipelineFailure != nil) { failed in
            if failed { withAnimation(expandAnimation) { progressExpanded = true } }
        }
        .onChange(of: model.pipelineAwaitingConfirmation) { waiting in
            if waiting { withAnimation(expandAnimation) { progressExpanded = true } }
        }
    }

    // MARK: 实时进度卡（可折叠，build52）

    private var statusIcon: String {
        if model.pipelineFailure != nil { return "exclamationmark.triangle.fill" }
        if model.pipelineFinished { return "checkmark.seal.fill" }
        if model.pipelineAwaitingConfirmation { return "hand.raised.fill" }
        return "bolt.horizontal.fill"
    }

    /// 9 个流水线阶段合并为预览图的 6 个节点。
    private var progressNodes: [(title: String, stages: [FlashPipelineStage])] {
        [("连接", [.connect]),
         ("配对", [.authenticate]),
         (model.pipelineTransport == .bluetooth && model.pipelineActive ? "热点·跳过" : "热点",
          [.readWifi, .joinHotspot]),
         ("校验", [.validateFirmware, .confirm]),
         ("刷写", [.flash]),
         ("重启", [.cooldown, .reconnectVerify])]
    }

    private enum NodeState { case done, current, failed, pending, skipped }

    private func nodeState(_ stages: [FlashPipelineStage]) -> NodeState {
        if model.pipelineTransport == .bluetooth, model.pipelineActive,
           stages.contains(.readWifi) {
            return .skipped
        }
        if let failure = model.pipelineFailure, stages.contains(failure.stage) { return .failed }
        if model.pipelineFinished || stages.allSatisfy({ model.pipelineCompleted.contains($0) }) { return .done }
        if model.pipelineActive, let stage = model.pipelineStage, stages.contains(stage) { return .current }
        if stages.contains(where: { model.pipelineCompleted.contains($0) }) { return .current }
        return .pending
    }

    /// 总进度：已完成阶段占比，刷写阶段内叠加实时刷写进度。
    private var overallProgress: Double {
        if model.pipelineFinished { return 1 }
        let total = Double(FlashPipelineStage.allCases.count
                           - (model.pipelineTransport == .bluetooth ? 2 : 0))
        var done = Double(model.pipelineCompleted.count)
        if model.pipelineStage == .flash, model.pipelineConfirmed {
            done += max(0, min(1, model.flashProgress))
        } else if model.pipelineActive {
            done += 0.5
        }
        return max(0, min(1, done / total))
    }

    private var progressBadgeText: String {
        if model.pipelineFailure != nil { return "已停止" }
        if model.pipelineFinished { return "已完成" }
        if model.pipelineAwaitingConfirmation { return "待确认" }
        if model.pipelineActive { return model.pipelineStage == .flash ? "刷写中" : "进行中" }
        return "待命"
    }

    private var progressBadgeColor: Color {
        if model.pipelineFailure != nil { return Palette.red }
        if model.pipelineFinished { return Palette.green }
        if model.pipelineAwaitingConfirmation { return Palette.amber }
        if model.pipelineActive { return Palette.toneA }
        return Palette.muted
    }

    private var realtimeProgressCard: some View {
        InsetPanel(tint: model.pipelineActive || model.pipelineFinished || model.pipelineFailure != nil ? statusTone.color : nil) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(expandAnimation) { progressExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: statusIcon)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(progressBadgeColor)
                        Text("实时进度")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        StatusBadge(text: progressBadgeText, color: progressBadgeColor)
                        Spacer(minLength: 0)
                        if model.pipelineActive || model.pipelineFinished {
                            Text("\(Int((overallProgress * 100).rounded()))%")
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundColor(progressBadgeColor)
                        }
                        Text(progressExpanded ? "收起" : "展开")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.toneB)
                        DisclosureChevron(expanded: progressExpanded)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(progressExpanded ? "折叠实时进度" : "展开实时进度")

                if progressExpanded {
                    VStack(alignment: .leading, spacing: 10) {
                        nodeTrack
                        ProgressView(value: overallProgress)
                            .animation(Motion.standard, value: overallProgress)
                            .tint(model.pipelineFinished ? Palette.green : (model.pipelineFailure != nil ? Palette.red : Palette.toneA))
                            .animation(.easeInOut(duration: 0.3), value: overallProgress)
                        realtimeDetail
                    }
                    .operationExpand(active: progressExpanded)
                } else {
                    Text(collapsedSummary)
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("一键刷机阶段：\(model.pipelineStage?.title ?? (model.pipelineFinished ? "已完成" : "待命"))")
    }

    private var collapsedSummary: String {
        if model.pipelineActive || model.pipelineFinished || model.pipelineFailure != nil {
            return model.pipelineStatus
        }
        return progressNodes.map(\.title).joined(separator: " → ")
    }

    private var nodeTrack: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(progressNodes.enumerated()), id: \.offset) { index, node in
                VStack(spacing: 4) {
                    ZStack {
                        Circle()
                            .fill(nodeColor(nodeState(node.stages)))
                            .frame(width: 26, height: 26)
                        nodeGlyph(nodeState(node.stages), index: index)
                    }
                    Text(node.title)
                        .font(.caption2.weight(nodeState(node.stages) == .current ? .bold : .regular))
                        .foregroundColor(nodeState(node.stages) == .pending ? Palette.muted : Palette.text)
                }
                .frame(maxWidth: .infinity)
                if index < progressNodes.count - 1 {
                    Rectangle()
                        .fill(nodeState(progressNodes[index + 1].stages) == .pending && nodeState(node.stages) != .done
                              ? Palette.border : Palette.toneA)
                        .frame(height: 3)
                        .padding(.top, 12)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.pipelineStage)
        .animation(.easeInOut(duration: 0.25), value: model.pipelineFinished)
    }

    private func nodeColor(_ state: NodeState) -> Color {
        switch state {
        case .done, .current: return Palette.toneA
        case .failed: return Palette.red
        case .pending, .skipped: return Palette.surfaceInset
        }
    }

    @ViewBuilder
    private func nodeGlyph(_ state: NodeState, index: Int) -> some View {
        switch state {
        case .done:
            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundColor(.white)
        case .failed:
            Image(systemName: "exclamationmark").font(.caption.weight(.bold)).foregroundColor(.white)
        case .skipped:
            Image(systemName: "minus").font(.caption.weight(.bold)).foregroundColor(Palette.muted)
        case .current, .pending:
            Text("\(index + 1)")
                .font(.caption.weight(.bold))
                .foregroundColor(state == .current ? .white : Palette.muted)
        }
    }

    @ViewBuilder
    private var realtimeDetail: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.pipelineActive || model.pipelineFinished || model.pipelineFailure != nil
                     ? model.pipelineStatus : "待命：点「一键刷机」开始")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if model.pipelineStage == .cooldown, model.cooldownRemaining > 0 {
                    StatusBadge(text: "冷却 \(model.cooldownRemaining)s", icon: "hourglass", color: Palette.amber)
                }
            }
            if model.pipelineActive, let startedAt = pipelineStartedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text("已用 \(Self.elapsedText(from: startedAt, to: context.date))\(flashStatsSuffix)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                }
            } else if model.pipelineFinished, let startedAt = pipelineStartedAt {
                Text("总耗时 \(Self.elapsedText(from: startedAt, to: Date())) · 仪表已重启校验")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
            }
            if model.pipelineStage == .flash, model.pipelineConfirmed {
                Text(model.flashStage)
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 刷写中把速率/剩余拼到已用时间后（flashStats 已含进度/速率/剩余）。
    private var flashStatsSuffix: String {
        guard model.pipelineStage == .flash, model.pipelineConfirmed else { return "" }
        return " · \(model.flashStats)"
    }

    private static func elapsedText(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func confirmationPanel(_ target: FlashPipelineTarget) -> some View {
        InsetPanel(tint: Palette.amber) {
            VStack(alignment: .leading, spacing: 9) {
                Label("刷前确认（必须核对）", systemImage: "checkmark.shield.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.amber)
                KeyValueRow(key: "目标 SN", value: target.serial, copyable: true)
                KeyValueRow(key: "传输", value: target.transport == .bluetooth
                            ? "蓝牙 IAP · TFT 板 0x23（跳过热点，预览）"
                            : "Wi-Fi OTA")
                if target.transport == .wifi {
                    KeyValueRow(key: "车机 IP", value: "\(target.ip):\(target.port)")
                }
                KeyValueRow(key: "固件", value: "\(target.firmwareLabel) · 版本 \(target.firmwareVersion)")
                KeyValueRow(key: "TFT 版本", value: "\(NinebotVersion.format(target.tftVersionRaw)) (0x\(AppModel.hex4(target.tftVersionRaw)))")
                KeyValueRow(key: "分区", value: TftPartitionPolicy.displayLine(active: nil))
                if let warning = target.crossVersionWarning {
                    Label("跨版本强警告", systemImage: "exclamationmark.octagon.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.red)
                    Text(warning)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let warning = target.nonstandardFirmwareWarning {
                    Label("非标准固件头强警告", systemImage: "exclamationmark.octagon.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.red)
                    Text(warning)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DiscardThemeDataToggle()
                Text(target.transport == .bluetooth
                     ? "确认后将通过蓝牙刷写 \(target.serial) 的 TFT 固件（\(target.firmwareVersion)），跳过热点；蓝牙明显慢于 Wi-Fi，刷写期间请保持供电、靠近车辆、不锁屏。断连不会假报成功，重新连接后以断点续传。"
                     : "确认后将通过 Wi-Fi OTA 刷写 \(target.serial) 的 TFT 固件（\(target.firmwareVersion)）；刷写期间请保持供电。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AppButton(title: (target.nonstandardFirmwareWarning != nil || target.crossVersionWarning != nil || model.flashDiscardThemeData) ? "我了解风险，确认开始刷机" : "确认开始刷机",
                          icon: "checkmark.shield.fill", tone: .warning, filled: true,
                          disabled: model.pipelineConfirmed || model.flashConflictReason != nil,
                          accessibilityLabel: "确认开始刷机") {
                    model.confirmFlashPipelineTarget()
                }
            }
        }
        .accessibilityElement(children: .contain)
        .id("pipeline-confirm")
    }

}

// MARK: - Card 1: BLE connection

struct ConnectionCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmClearKeys = false
    @State private var confirmForgetMyCar = false
    @Binding var pairingHelpExpanded: Bool
    /// 「我的车」折叠选择：-1 未选过（按状态给默认），0 折叠，1 展开；手动切换后记住。
    @AppStorage("mios.myCarPanelExpanded") private var myCarExpandedChoice = -1
    @Binding var myCarExpanded: Bool
    @Binding var myCarExpansionInitialized: Bool

    private var expandAnimation: Animation {
        reduceMotion ? Motion.fade
            : Motion.expand
    }

    private var filtered: [DiscoveredDevice] {
        model.showAllDevices ? model.devices : model.devices.filter { $0.looksLikeNinebot }
    }

    private var statusTone: Color {
        if !model.bluetoothReady && model.identity == nil && !model.scanning && !model.busy {
            return Palette.amber
        }
        return model.statusColor
    }

    /// 已连接（含识别中/认证后）才出现断开入口，未连接不占位。
    private var showsDisconnect: Bool {
        model.identity != nil || model.busy
    }

    var body: some View {
        SectionCard(step: "1",
                    icon: "dot.radiowaves.left.and.right",
                    title: "连接车机",
                    subtitle: "BLE + Encryption2 · 读取 SN、版本与车机 Wi-Fi 参数",
                    tint: Palette.toneA) {
            AdaptiveActionRow {
                AppButton(title: model.scanning ? "停止扫描" : "扫描车辆",
                          icon: model.scanning ? "stop.circle" : "dot.radiowaves.left.and.right",
                          tone: .accent, filled: true) {
                    model.toggleScan()
                }
                AppButton(title: model.showAllDevices ? "仅显示九号" : "显示全部",
                          icon: "line.3.horizontal.decrease.circle",
                          tone: .neutral) {
                    model.showAllDevices.toggle()
                }
            }

            statusZone

            if !filtered.isEmpty {
                VStack(spacing: 8) {
                    // 设备出现/消失时平滑增减，不整卡跳变。
                    ForEach(filtered.prefix(14)) { device in
                        DeviceRow(device: device,
                                  isMine: VehicleMemory.matches(advertisedName: device.name,
                                                                rememberedSerial: model.rememberedVehicleSerial),
                                  disabled: model.busy || model.operation != .idle,
                                  onConnect: { model.connect(device) },
                                  onForget: { model.forgetRememberedVehicle() })
                        .transition(reduceMotion ? .opacity
                                    : .opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(reduceMotion ? Motion.fade
                           : Motion.standard,
                           value: filtered.map(\.id))
            } else if model.scanning {
                HStack(spacing: 10) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                        .scaleEffect(0.8)
                    Text("搜索中... 请确认仪表已上电并在手机蓝牙范围内")
                        .font(.footnote)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(Layout.panelPadding)
                .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
                .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                .operationExpand(active: model.scanning)
            }

            pairingPanel

            vehicleStatusRow

            // build60：连接自查弱化为卡片底部小字链接，不再占按钮位；自查页本身（逐项原因 + 一键修复）不变。
            Button {
                Haptics.light()
                model.openConnectionSelfCheck()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "checklist")
                        .font(.caption2)
                    Text("连不上？连接自查")
                        .font(.caption)
                        .underline()
                }
                .foregroundColor(Palette.textSecondary)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("连接自查")
            .accessibilityHint("检查蓝牙、定位、本地网络权限、热点与 16869 可达性")
        }
        .confirmationDialog("清除本机保存的全部配对密钥？清除后需要重新临时配对（按车把键）。",
                            isPresented: $confirmClearKeys, titleVisibility: .visible) {
            Button("清除 \(model.savedKeyCount) 把密钥", role: .destructive) { model.clearSavedKeys() }
            Button("取消", role: .cancel) {}
        }
        .alert("非标准固件头强警告", isPresented: Binding(
            get: { model.nonstandardFirmwareWarning != nil },
            set: { if !$0 { model.cancelNonstandardFirmwareFlash() } })) {
            Button("我了解风险，继续刷机", role: .destructive) { model.confirmNonstandardFirmwareFlash() }
            Button("取消", role: .cancel) { model.cancelNonstandardFirmwareFlash() }
        } message: {
            Text(model.nonstandardFirmwareWarning ?? "")
        }
        .confirmationDialog("忘记我的车？之后扫描时不再置顶或自动连接，配对密钥不受影响。",
                            isPresented: $confirmForgetMyCar, titleVisibility: .visible) {
            Button("忘记我的车", role: .destructive) { model.forgetRememberedVehicle() }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - 状态区（连接状态 + 我的车 + 密钥保存状态合并一处，不重复「未连接」）

    private var statusZone: some View {
        InsetPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Circle()
                        .fill(statusTone)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(model.statusText)
                        .font(.footnote.weight(.medium))
                        .foregroundColor(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if showsDisconnect {
                        AppButton(title: "断开", icon: "xmark.circle", tone: .neutral,
                                  compact: true, expand: false,
                                  disabled: model.disconnectBlockReason != nil) {
                            model.disconnect()
                        }
                        .transition(reduceMotion ? .opacity
                                    : .opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .animation(expandAnimation, value: showsDisconnect)

                if let reason = model.disconnectBlockReason {
                    MessageBanner(tone: .warning, message: reason)
                        .operationExpand(active: model.disconnectBlockReason != nil)
                }

                Divider()

                myCarSection

                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(model.savedKeyCount == 0 ? Palette.muted : Palette.green)
                    Text(model.savedKeyCount == 0
                         ? "本机密钥 · 钥匙串暂无车辆密钥"
                         : "本机密钥 · 钥匙串已保存 \(model.savedKeyCount) 把车辆密钥")
                        .font(.caption)
                        .foregroundColor(model.savedKeyCount == 0 ? Palette.textSecondary : Palette.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }

                if let identity = model.identity {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        KeyValueRow(key: "车辆 SN", value: identity.serial, copyable: true)
                        KeyValueRow(key: "车型", value: identity.modelName ?? "九号车型")
                        KeyValueRow(key: "车辆密钥",
                                    value: vehicleKeyValueText(identity),
                                    valueColor: identity.savedKeyOnVehicle && model.hasLocalKeyForCurrentVehicle
                                        ? Palette.green : Palette.amber)
                        if model.authenticated {
                            if let tft = model.tftVersionRaw {
                                KeyValueRow(key: "TFT 版本", value: "\(NinebotVersion.format(tft)) (0x\(AppModel.hex4(tft)))")
                            }
                            if let dis = model.disVersionRaw {
                                KeyValueRow(key: "DIS 版本", value: NinebotVersion.format(dis))
                            }
                            versionBanner
                        }
                    }
                    .operationExpand(active: model.identity != nil)
                }
            }
        }
    }

    private func vehicleKeyValueText(_ identity: VehicleIdentity) -> String {
        if !identity.savedKeyOnVehicle { return "未保存 (需临时配对)" }
        return model.hasLocalKeyForCurrentVehicle
            ? "已保存 (可用本机密钥登录)"
            : "车辆已保存，本机无密钥 (需临时配对)"
    }

    // MARK: - 配对（只保留一处选择：分段选方式 + 一个随选择变文案的主按钮）

    private var pairingMainTitle: String {
        switch model.pairingMethodPreference {
        case .savedKeyLogin:
            return model.pairingActionInProgress == .savedKeyLogin ? "登录中..." : "使用本机密钥登录"
        case .temporaryPairing:
            return model.pairingActionInProgress == .temporaryPairing ? "配对中..." : "临时配对"
        }
    }

    private var pairingMainDisabled: Bool {
        if model.busy || model.operation != .idle { return true }
        switch model.pairingMethodPreference {
        case .savedKeyLogin:
            return !model.canLoginWithSavedKey
        case .temporaryPairing:
            return model.identity == nil || model.authenticated
        }
    }

    /// 主按钮下方一行提示：未连接先扫描；已识别但本机密钥登录不可用时就地说明原因。
    private var pairingHint: String? {
        if model.authenticated { return nil }
        if model.identity == nil {
            return "先扫描并连接车辆，识别到 SN 后可用"
        }
        if model.pairingMethodPreference == .savedKeyLogin {
            return model.savedKeyLoginUnavailableReason
        }
        return nil
    }

    private var pairingPanel: some View {
        InsetPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("配对方式")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer(minLength: 4)
                    if model.identity != nil, !model.authenticated {
                        Text("推荐：\(recommendedPairingMethod.title)")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.toneB)
                    }
                }

                if model.authenticated {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.green)
                        Text("已认证连接 · Encryption2 就绪")
                            .font(.footnote.weight(.medium))
                            .foregroundColor(Palette.green)
                        Spacer(minLength: 0)
                    }
                    .operationExpand(active: model.authenticated)
                } else {
                    Picker("配对方式", selection: $model.pairingMethodPreference) {
                        ForEach(PairingMethod.allCases, id: \.self) { method in
                            Text(method.shortTitle).tag(method)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("pairing-method-picker")

                    Text(model.pairingMethodPreference == .savedKeyLogin
                         ? "连接后自动登录 · 不按车把键 · 不换密钥"
                         : "连接后手动配对 · 60 秒内按车把键确认 · 换新密钥")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .animation(Motion.fade, value: model.pairingMethodPreference)

                    AppButton(title: pairingMainTitle,
                              icon: model.pairingMethodPreference == .savedKeyLogin ? "key.fill" : "hand.tap",
                              tone: model.pairingMethodPreference == .savedKeyLogin ? .secondary : .warning,
                              filled: true,
                              disabled: pairingMainDisabled,
                              showsProgress: model.pairingActionInProgress != nil) {
                        switch model.pairingMethodPreference {
                        case .savedKeyLogin: model.loginWithSavedKey()
                        case .temporaryPairing: model.pair()
                        }
                    }

                    if let hint = pairingHint {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.caption2.weight(.semibold))
                                .padding(.top, 1)
                            Text(hint)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(Palette.amber)
                        .operationExpand(active: pairingHint != nil)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        Haptics.light()
                        withAnimation(expandAnimation) { pairingHelpExpanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text("配对说明")
                                .font(.caption)
                            DisclosureChevron(expanded: pairingHelpExpanded)
                        }
                        .foregroundColor(Palette.textSecondary)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel(pairingHelpExpanded ? "收起配对说明" : "展开配对说明")

                    Spacer(minLength: 4)

                    // 清除密钥降级为次要危险小字入口，二次确认不变。
                    if model.savedKeyCount > 0 {
                        Button {
                            Haptics.warning()
                            confirmClearKeys = true
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                Text("清除本机配对密钥")
                                    .font(.caption)
                            }
                            .foregroundColor(Palette.red)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("清除本机配对密钥")
                        .accessibilityHint("清除后需要重新临时配对")
                    }
                }

                if pairingHelpExpanded {
                    Text("「使用本机密钥登录」用钥匙串已存密钥直接认证，不按车把键、不换密钥，自动登录失败可手动重试；「临时配对」生成新密钥，需在 60 秒内按一下车把按键确认，成功后新密钥写入本机钥匙串，下次连接自动登录。两种方式都需先扫描并连接车辆，握手读到车辆 SN 后才可用。")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .operationExpand(active: pairingHelpExpanded)
                }
            }
        }
    }

    private var recommendedPairingMethod: PairingMethod {
        PairingMethodPolicy.recommendedMethod(
            identityRecognized: model.identity != nil,
            vehicleSavedKey: model.identity?.savedKeyOnVehicle ?? false,
            hasLocalKey: model.hasLocalKeyForCurrentVehicle,
            authenticated: model.authenticated)
    }

    // MARK: - 只读车况次级行入口

    private var vehicleStatusRow: some View {
        Button {
            Haptics.light()
            model.openVehicleStatus()
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous)
                        .fill(Palette.toneB.opacity(0.14))
                    Image(systemName: "gauge")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.toneB)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("查看只读车况")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text("连接、版本、电量、里程、档位与主题 · 只读不写入")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.muted)
            }
            .padding(.horizontal, Layout.panelPadding)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("查看只读车况")
        .accessibilityHint("汇总连接、版本、电量、里程、档位与当前主题，只读取不写入")
    }

    // MARK: - 我的车（状态区内一段，摘要不再重复连接状态）

    private var myCarSummary: String {
        guard let serial = model.rememberedVehicleSerial else {
            return "未记住 · 连接并识别车辆后自动记住"
        }
        let isCurrent = VehicleMemory.matches(advertisedName: model.identity?.serial,
                                              rememberedSerial: serial)
        var parts = ["SN …\(serial.suffix(4))",
                     model.autoConnectRememberedVehicle ? "自动连接已开" : "自动连接已关"]
        if isCurrent, model.authenticated, let tft = model.tftVersionRaw {
            parts.append("TFT \(NinebotVersion.format(tft))")
        }
        return parts.joined(separator: " · ")
    }

    private func toggleMyCarExpanded() {
        Haptics.light()
        withAnimation(expandAnimation) { myCarExpanded.toggle() }
        myCarExpandedChoice = myCarExpanded ? 1 : 0
    }

    private var myCarSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: toggleMyCarExpanded) {
                HStack(spacing: 6) {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.toneA)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("我的车")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Palette.text)
                            if model.rememberedVehicleSerial != nil {
                                StatusBadge(text: "已记住", icon: "checkmark.circle.fill", color: Palette.toneA)
                            } else {
                                StatusBadge(text: "未记住", color: Palette.muted)
                            }
                        }
                        Text(myCarSummary)
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 4)
                    Text(myCarExpanded ? "收起" : "展开")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                    DisclosureChevron(expanded: myCarExpanded)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(myCarExpanded ? "折叠我的车" : "展开我的车")
            .accessibilityValue(myCarSummary)
            .accessibilityHint("展开后可查看完整 SN、自动连接开关与忘记我的车")

            if myCarExpanded {
                VStack(alignment: .leading, spacing: 9) {
                    Divider()
                    if let serial = model.rememberedVehicleSerial {
                        KeyValueRow(key: "车辆 SN", value: serial, copyable: true)
                    } else {
                        Text("连接并识别车辆后会自动记住车架号（仅保存 SN，不保存密钥）；再次扫描时置顶并显示「我的车」。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle(isOn: Binding(get: { model.autoConnectRememberedVehicle },
                                         set: { model.setAutoConnectRememberedVehicle($0) })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("自动连接我的车")
                                .font(.footnote.weight(.medium))
                                .foregroundColor(Palette.text)
                            Text(model.rememberedVehicleSerial == nil
                                 ? "记住车辆后可用：扫描到已记住的 SN 时自动连接、自动登录，随后自动读取 Wi-Fi 参数并连接热点；其他操作进行中时不会抢占。"
                                 : "扫描到已记住的 SN 时自动连接、自动登录，随后自动读取 Wi-Fi 参数并连接热点；其他操作进行中时不会抢占。")
                                .font(.caption2)
                                .foregroundColor(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Palette.toneA)
                    .disabled(model.rememberedVehicleSerial == nil)
                    .accessibilityLabel("自动连接我的车")
                    .accessibilityHint(model.rememberedVehicleSerial == nil ? "记住车辆后可用" : "")

                    if model.rememberedVehicleSerial != nil {
                        AppButton(title: "忘记我的车", icon: "pin.slash", tone: .danger, compact: true, expand: false) {
                            confirmForgetMyCar = true
                        }
                    }
                }
                .operationExpand(active: myCarExpanded)
            }
        }
        .onAppear {
            guard !myCarExpansionInitialized else { return }
            myCarExpansionInitialized = true
            // 默认：已记住车辆时折叠（摘要含 SN 尾号/自动连接/TFT，设置类内容不占屏）；
            // 未记住时展开引导说明。手动选过则按记住的选择，状态变化不自动展开打扰。
            myCarExpanded = myCarExpandedChoice >= 0
                ? myCarExpandedChoice == 1
                : model.rememberedVehicleSerial == nil
        }
    }

    private var versionBanner: some View {
        let banner = model.versionBanner
        let tone: BannerTone
        if let raw = model.tftVersionRaw {
            tone = raw == NinebotVersion.tft215Raw ? .success : .error
        } else {
            tone = .warning
        }
        return MessageBanner(tone: tone, message: banner.text)
    }
}

private struct DeviceRow: View {
    let device: DiscoveredDevice
    var isMine: Bool = false
    let disabled: Bool
    let onConnect: () -> Void
    var onForget: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                    .fill((isMine ? Palette.toneA : Palette.toneB).opacity(0.14))
                Image(systemName: isMine ? "pin.fill" : "bluetooth")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isMine ? Palette.toneA : Palette.toneB)
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name.isEmpty ? "(无名称)" : device.name)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)
                        .truncationMode(.middle)
                    if isMine {
                        StatusBadge(text: "我的车", icon: "pin.fill", color: Palette.toneA, filled: true)
                            .layoutPriority(1)
                    }
                }
                Text(device.modelName ?? (device.looksLikeNinebot ? "九号设备（连接后读取 SN）" : "非九号设备"))
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Text("\(device.rssi) dBm")
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(device.rssi > -70 ? Palette.green : Palette.textSecondary)
                .lineLimit(1)
                .layoutPriority(1)
            AppButton(title: "连接", tone: .accent, filled: true, compact: true, expand: false,
                      disabled: disabled,
                      accessibilityLabel: "连接 \(device.name.isEmpty ? "无名称设备" : device.name)") {
                onConnect()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .stroke(isMine ? Palette.toneA.opacity(0.5) : Palette.border, lineWidth: isMine ? 1.4 : 1))
        .contextMenu {
            if isMine, let onForget = onForget {
                Button(role: .destructive, action: onForget) {
                    Label("忘记我的车", systemImage: "pin.slash")
                }
            }
        }
    }
}

// MARK: - Card 2: Wi-Fi channel

private struct HotspotStageProgressView: View {
    let stage: HotspotAutoJoinStage

    private let steps = ["已读取参数", "正在连接热点", "已连接 / 验证中", "可刷机 / 可传主题"]

    private var currentIndex: Int {
        switch stage {
        case .idle: return -1
        case .parametersRead: return 0
        case .connecting: return 1
        case .verifying: return 2
        case .ready: return 3
        case .fallback, .failed: return 1
        }
    }

    private var isFallback: Bool { stage == .fallback || stage == .failed }

    private var stageTitle: String {
        switch stage {
        case .idle: return "待命"
        case .parametersRead: return "已读取参数"
        case .connecting: return "正在连接热点"
        case .verifying: return "已连接 / 验证中"
        case .ready: return "可刷机 / 可传主题"
        case .fallback: return "等待手动连接"
        case .failed: return "手动连接超时"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("热点自动连接进度")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Text(stageTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(isFallback ? (stage == .failed ? Palette.red : Palette.amber) : Palette.toneB)
            }
            ForEach(0..<steps.count, id: \.self) { index in
                let state = rowState(index)
                HStack(spacing: 8) {
                    Image(systemName: state.icon)
                        .font(.caption.weight(.bold))
                        .foregroundColor(state.color)
                        .frame(width: 18)
                    Text(steps[index])
                        .font(.caption.weight(state.active ? .semibold : .regular))
                        .foregroundColor(state.active ? Palette.text : Palette.textSecondary)
                    Spacer(minLength: 0)
                    if let trailing = state.trailing {
                        Text(trailing)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(state.color)
                    }
                }
            }
        }
        .padding(Layout.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("热点自动连接进度：\(stageTitle)")
    }

    private func rowState(_ index: Int) -> (icon: String, color: Color, active: Bool, trailing: String?) {
        if isFallback && index == 1 {
            return ("exclamationmark.triangle.fill",
                    stage == .failed ? Palette.red : Palette.amber,
                    true,
                    stage == .failed ? "已超时" : "等待手动连接")
        }
        if stage == .ready {
            return ("checkmark.circle.fill", Palette.green, index == 3, index == 3 ? "当前" : nil)
        }
        if index < currentIndex {
            return ("checkmark.circle.fill", Palette.green, false, nil)
        }
        if index == currentIndex {
            return ("circle.inset.filled", Palette.toneB, true, "当前")
        }
        return ("circle", Palette.muted, false, nil)
    }
}

struct WifiCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var stepsExpanded: Bool

    var body: some View {
        SectionCard(step: "2",
                    icon: "wifi",
                    title: "车机 Wi-Fi 通道",
                    subtitle: model.flashTransport == .bluetooth
                        ? "蓝牙刷写跳过热点；主题/删主题数据仍需 Wi-Fi"
                        : "TCP 16868 / 16869 · 读取参数、加入热点、测试连通",
                    tint: Palette.toneA) {
            if model.flashTransport == .bluetooth {
                MessageBanner(tone: .info,
                              message: "当前选择蓝牙刷 TFT：跳过热点，不需要加入车机 Wi-Fi。主题上传与「不保留主题数据」仍只能走 Wi-Fi。")
            }
            AppButton(title: model.wifiBusy ? (model.hotspotManualPollingActive ? "等待手动连接..." : "读取中...") : "通过蓝牙读取车机 Wi-Fi 参数",
                      icon: "wifi", tone: .accent, filled: true,
                      disabled: !model.authenticated || model.wifiBusy || model.wifiConflictReason != nil) {
                model.readWifiInfo()
            }

            InsetPanel {
                Toggle(isOn: autoJoinBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("读取后自动连接热点")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text(model.autoJoinHotspotAfterRead
                             ? "默认开启：配对/认证成功后自动读取 Wi-Fi 参数并加入车机热点验证连通，无需手动点读取。"
                             : "已关闭：读取参数后需手动点「加入热点」或到系统 Wi-Fi 设置连接。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.toneA)
                .accessibilityLabel("读取后自动连接热点")
            }

            if let reason = model.wifiConflictReason {
                MessageBanner(tone: .warning, message: reason)
                    .operationExpand(active: model.wifiConflictReason != nil)
            }

            if model.hotspotStage != .idle {
                HotspotStageProgressView(stage: model.hotspotStage)
                    .operationExpand(active: model.hotspotStage != .idle)
            }

            if let info = model.wifiInfo {
                InsetPanel(tint: Palette.toneB) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("车机热点参数", systemImage: "wifi.router.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.toneB)
                        KeyValueRow(key: "车机 SSID", value: info.ssid.isEmpty ? "(空)" : info.ssid, copyable: true)
                        KeyValueRow(key: "Wi-Fi 密码", value: info.password.isEmpty ? "(空)" : info.password, copyable: true)
                        KeyValueRow(key: "IP / 端口", value: "\(info.ip):\(info.otaPort)", copyable: true)
                    }
                }
                AppButton(title: model.wifiBusy ? "热点处理中..." : "加入热点", icon: "wifi.router.fill",
                          tone: .accent, filled: true,
                          disabled: model.wifiBusy || model.wifiConflictReason != nil) {
                    model.joinHotspot()
                }
                hotspotFallbackPanel(info)
            }

            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("目标 IP")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                    TextField("192.168.1.1", text: $model.tftIP)
                        .font(.system(.footnote, design: .monospaced))
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .foregroundColor(Palette.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
                        .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                        .accessibilityLabel("目标 IP")
                        .disabled(model.wifiBusy || model.wifiConflictReason != nil)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("端口")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                    TextField("16868", text: $model.tftPort)
                        .font(.system(.footnote, design: .monospaced))
                        .keyboardType(.numberPad)
                        .foregroundColor(Palette.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
                        .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                        .frame(width: 88)
                        .accessibilityLabel("端口")
                        .disabled(model.wifiBusy || model.wifiConflictReason != nil)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                QuickActionTile(title: "测试连通", icon: "antenna.radiowaves.left.and.right",
                                disabled: model.wifiBusy || model.wifiConflictReason != nil) {
                    model.testWifiChannel()
                }
                QuickActionTile(title: "打开 Wi-Fi 设置", icon: "wifi", disabled: false) {
                    model.openWifiSettings()
                }
                QuickActionTile(title: "复制 SSID", icon: "doc.on.doc", disabled: model.wifiInfo == nil) {
                    if let info = model.wifiInfo { UIPasteboard.general.string = info.ssid }
                }
                QuickActionTile(title: "复制密码", icon: "key.fill", disabled: model.wifiInfo == nil) {
                    if let info = model.wifiInfo { UIPasteboard.general.string = info.password }
                }
                QuickActionTile(title: "权限设置", icon: "gearshape", disabled: false) {
                    model.openAppSettings()
                }
            }

            wifiStatusView

            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? Motion.fade
                                      : Motion.expand) {
                            stepsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Label("操作步骤（6 步）", systemImage: "list.number")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Palette.toneB)
                            Spacer(minLength: 4)
                            Text(stepsExpanded ? "收起" : "展开")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(Palette.toneB)
                            DisclosureChevron(expanded: stepsExpanded)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(stepsExpanded ? "折叠操作步骤" : "展开操作步骤")
                    if stepsExpanded {
                        VStack(alignment: .leading, spacing: 6) {
                            stepRow(1, "上电仪表，等待热点出现（约 20 秒）")
                            stepRow(2, "点「通过蓝牙读取车机 Wi-Fi 参数」拿到 SSID / 密码")
                            stepRow(3, "默认读取参数后自动加入热点，系统弹窗请点「加入」；App 会等待 Wi-Fi 关联并实测端口")
                            stepRow(4, "自动加入失败时：密码自动复制，按面板提示点「打开 Wi-Fi 设置」手动连接；App 会在最多 45 秒内持续检测并继续验证")
                            stepRow(5, "若已连接但端口不通：车机可能没开 OTA 服务，或「设置 → 本 App → 本地网络」被关（点「权限设置」检查）")
                            stepRow(6, "点「测试连通」确认可达，之后即可刷固件或管理主题")
                        }
                        .operationExpand(active: stepsExpanded)
                    } else {
                        Text("上电仪表 → 蓝牙读 Wi-Fi 参数 → 加入热点 → 测试连通")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private var autoJoinBinding: Binding<Bool> {
        Binding(get: { model.autoJoinHotspotAfterRead },
                set: { model.setAutoJoinHotspotAfterRead($0) })
    }

    @ViewBuilder
    private func hotspotFallbackPanel(_ info: TftWifiInfo) -> some View {
        if model.hotspotStage == .fallback || model.hotspotStage == .failed {
            InsetPanel(tint: model.hotspotStage == .failed ? Palette.red : Palette.amber) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(model.hotspotStage == .failed ? "自动连接失败 · 等待手动连接超时" : "自动连接热点未成功 · 请手动连接",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(model.hotspotStage == .failed ? Palette.red : Palette.amber)
                    if let reason = model.hotspotFallbackReason, !reason.isEmpty {
                        Text(reason)
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    KeyValueRow(key: "车机 SSID", value: info.ssid.isEmpty ? "(空)" : info.ssid, copyable: true)
                    KeyValueRow(key: "Wi-Fi 密码", value: info.password.isEmpty ? "(空)" : info.password, copyable: true)
                    if model.hotspotFallbackPasswordCopied && model.hotspotStage == .fallback {
                        Label("密码已自动复制到剪贴板，可直接粘贴。", systemImage: "doc.on.clipboard.fill")
                            .font(.caption)
                            .foregroundColor(Palette.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.hotspotManualPollingActive {
                        HStack(alignment: .top, spacing: 8) {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                                .scaleEffect(0.75)
                            Text("正在等待手动连接：检测到车机 Wi-Fi 地址后会自动验证 TCP，并继续刷新主题目录。")
                                .font(.caption)
                                .foregroundColor(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if model.hotspotFallbackTimedOut {
                        Text("等待手动连接超时。请点「打开 Wi-Fi 设置」手动连接后，再点「测试连通」或重新加入热点。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    AppButton(title: "打开 Wi-Fi 设置", icon: "wifi", tone: .accent, filled: true,
                              accessibilityLabel: "打开 Wi-Fi 设置") {
                        model.openWifiSettings()
                    }
                    AppButton(title: "重新加入热点", icon: "arrow.clockwise", tone: .secondary,
                              disabled: model.wifiBusy || model.wifiConflictReason != nil,
                              accessibilityLabel: "重新加入热点") {
                        model.joinHotspot()
                    }
                }
            }
            .id("hotspot-fallback")
        }
    }

    @ViewBuilder
    private var wifiStatusView: some View {
        let status = model.wifiStatus
        if status.contains("已就绪") || status.contains("可刷机/可传主题") {
            MessageBanner(tone: .success, message: status)
                .operationExpand(active: true)
        } else if status.contains("自动连接未成功") {
            MessageBanner(tone: .warning, message: status)
                .operationExpand(active: true)
        } else if status.contains("失败") || status.contains("未连通") || status.contains("没有 Wi-Fi 地址") || status.contains("不可用") || status.contains("超时") || status.contains("跳过") {
            MessageBanner(tone: .error, message: status,
                          guidance: "下一步：确认仪表已上电并广播热点；自动加入失败时可点「打开 Wi-Fi 设置」手动连接，或复制密码后在系统 Wi-Fi 中连接。")
        } else {
            StatusRow(text: status, color: Palette.toneB, icon: "wifi")
        }
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number)")
                .font(.system(.caption2, design: .monospaced).weight(.bold))
                .foregroundColor(Palette.toneB)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Palette.toneB.opacity(0.16)))
            Text(text)
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Card 3: firmware OTA

struct OtaCard: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showFirmwarePicker: Bool
    /// 待确认下载的固件版本（点下载先弹确认，防误触直接下 4 MB 并覆盖已载入包）。
    @State private var pendingFirmwareDownload: FirmwareCatalogEntry?
    /// 固件版本（降级回退）列表默认折叠，点标题行展开；下载进行中自动展开显示进度。
    @Binding var firmwareVersionsExpanded: Bool

    private var choiceTitle: String {
        switch model.firmwareChoice {
        case .mios: return AppModel.miosAsset.resourceName
        case .stock: return AppModel.stockAsset.resourceName
        case .custom: return model.importedFirmwareName ?? "未选择文件"
        }
    }

    var body: some View {
        SectionCard(step: "3",
                    icon: "arrow.down.circle.fill",
                    title: "刷写 TFT 固件",
                    subtitle: model.flashTransport == .bluetooth
                        ? "蓝牙 IAP（板 0x23，预览）· D2X5 包校验 + BEGIN/WRITE/CRC/RESET · 128 B 分块 · 断点续传"
                        : "Wi-Fi OTA · D2X5 包校验 + IAP BEGIN/WRITE/CRC/RESET · 128 B 分块 · 支持断点续传",
                    tint: Palette.toneA) {
            VStack(spacing: 8) {
                ForEach(model.availableFirmwareChoices) { choice in
                    FirmwareChoiceRow(choice: choice,
                                      title: choice.title,
                                      hint: sizeHint(choice),
                                      selected: model.firmwareChoice == choice,
                                      disabled: model.flashing || model.operation != .idle) {
                        model.firmwareChoice = choice
                    }
                }
            }

            AdaptiveActionRow {
                AppButton(title: "导入本地固件", icon: "folder", tone: .neutral,
                          disabled: model.flashing || model.themeBusy || model.wifiBusy) {
                    model.log("正在打开系统文件选择器…")
                    showFirmwarePicker = true
                }
                AppButton(title: "校验固件包", icon: "checkmark.shield", tone: .secondary,
                          disabled: model.operation != .idle) {
                    model.inspectFirmware()
                }
            }

            LocalFileList(ext: "bin", asTheme: false)

            // build62 强制刷入：仅本地自定义 bin，不检查包头；刷前免责倒计时。
            InsetPanel(tint: model.forceFlashEnabled ? Palette.red : nil) {
                Toggle(isOn: Binding(get: { model.forceFlashEnabled },
                                     set: { model.setForceFlashEnabled($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("强制刷入（不检查包头）", systemImage: "exclamationmark.octagon.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(model.forceFlashEnabled ? Palette.red : Palette.text)
                        Text(model.canForceFlash
                             ? "跳过 D2X5 包头、结构、分区与内部 MD5 校验，直接传输当前本地 bin。刷前弹出免责声明并等待 10 秒，风险自担。"
                             : "先导入/选择本地自定义 bin 后可开启；内置与回滚包不走强制模式。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.red)
                .disabled(model.flashing || model.operation != .idle)
                .accessibilityLabel("强制刷入，不检查包头")
            }
            .sheet(isPresented: Binding(get: { model.forceFlashWarning != nil },
                                        set: { if !$0 { model.cancelForceFlashDisclaimer() } })) {
                ForceFlashDisclaimerView()
                    .environmentObject(model)
                    .interactiveDismissDisabled(true)
            }

            InsetPanel {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        withAnimation(Motion.expand) {
                            firmwareVersionsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Label("固件版本（降级回退）", systemImage: "clock.arrow.circlepath")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Palette.toneA)
                            Spacer()
                            if case .done(let loadedTag) = model.firmwareDownloadState {
                                firmwareBadge("当前已载入 \(loadedTag)", color: Palette.green)
                            }
                            Text(firmwareVersionsExpanded ? "收起" : "展开")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(Palette.toneA)
                            DisclosureChevron(expanded: firmwareVersionsExpanded,
                                              tint: Palette.toneA)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(firmwareVersionsExpanded ? "收起固件版本列表" : "展开固件版本列表")

                    if firmwareVersionsExpanded || model.firmwareDownloadState?.isBusy == true {
                        Text("经代理线路加速下载上游固件包（失败自动切换线路），校验大小与 D2X5 结构后载入。v\(FirmwareCatalog.bundledVersion) 新增智能续航 v2（电池安时锚定、长期稳态电耗与冬夏温降解耦，启用后全局接管续航显示）、「跳过开机动画」开关（掉电记忆）、长按滚轮 1 秒第 3 路快捷键与上电 1600ms 防误触；内置 xiaomi_os/eva_system01 主题已更新。更新主题前先切回内置或删旧槽位，重新上传不会覆盖正在启用的旧槽位。降级到旧版本会缺少新功能与寄存器，新主题部分功能回退；回原厂请选择「原厂 2.5.15 回滚包」。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(FirmwareCatalog.entries) { entry in
                            firmwareVersionRow(entry)
                        }
                    } else {
                        Text("v\(FirmwareCatalog.bundledVersion)（内置）起共 \(FirmwareCatalog.entries.count) 个版本，点「展开」查看并下载降级回退包。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .id("firmware-versions")
            .confirmationDialog(
                pendingFirmwareDownload.map { "下载并载入 mios-tft \($0.tag)？" } ?? "",
                isPresented: Binding(get: { pendingFirmwareDownload != nil },
                                     set: { if !$0 { pendingFirmwareDownload = nil } }),
                titleVisibility: .visible,
                presenting: pendingFirmwareDownload
            ) { entry in
                Button(entry.isDowngrade ? "确认降级下载" : "下载并载入",
                       role: entry.isDowngrade ? .destructive : nil) {
                    pendingFirmwareDownload = nil
                    model.downloadFirmware(entry)
                }
                Button("取消", role: .cancel) { pendingFirmwareDownload = nil }
            } message: { entry in
                Text(firmwareDownloadConfirmMessage(entry))
            }

            InsetPanel {
                KeyValueRow(key: "当前包", value: choiceTitle)
            }

            FlashStatusPanel(stageText: model.flashStage,
                             progress: model.flashProgress,
                             flashing: model.flashing,
                             failed: model.flashFailed,
                             stats: model.flashStats)

            if let reason = model.flashConflictReason {
                MessageBanner(tone: .warning, message: reason)
                    .operationExpand(active: model.flashConflictReason != nil)
            }

            if model.cooldownRemaining > 0 {
                InsetPanel {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("仪表重启校验中", systemImage: "hourglass")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.amber)
                        Text("仪表正在写入 4 个分区并重启校验，请保持车辆通电。冷却倒计时 \(model.cooldownRemaining) 秒，期间禁止再次刷机与主题操作。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .operationExpand(active: model.cooldownRemaining > 0)
            }

            if model.pendingPostFlashVerify || model.postFlashVerifyResult != nil {
                InsetPanel {
                    VStack(alignment: .leading, spacing: 8) {
                        let result = model.postFlashVerifyResult ?? "刷后核对：仪表重启后请重新连接蓝牙，核对 TFT 版本仍为 2.5.15 (0x025F)。重新认证后会自动核对。"
                        MessageBanner(tone: postFlashTone(result), message: result)
                        AppButton(title: "核对 TFT 版本", icon: "checkmark.shield", tone: .secondary,
                                  disabled: model.flashing || model.operation != .idle) {
                            model.verifyPostFlashVersion()
                        }
                    }
                }
                .operationExpand(active: model.pendingPostFlashVerify || model.postFlashVerifyResult != nil)
            }

            InsetPanel(tint: model.flashDiscardThemeData ? Palette.red : nil) {
                DiscardThemeDataToggle()
            }

            AdaptiveActionRow {
                AppButton(title: model.flashing ? "刷机中..." : (model.forceFlashActive ? "强制刷机（免责确认）" : "开始刷机"),
                          icon: "arrow.down.circle",
                          tone: .accent, filled: true,
                          disabled: model.flashing || model.busy || model.flashConflictReason != nil
                              || (model.flashTransport == .wifi && model.tftIP.isEmpty)
                              || (model.flashTransport == .bluetooth && !model.authenticated)) {
                    model.requestPreFlashHealthCheck()
                }
                AppButton(title: "取消", icon: "stop.circle",
                          tone: .danger, filled: model.flashing,
                          disabled: !model.flashing) {
                    model.cancelFlash()
                }
            }

            InsetPanel {
                VStack(alignment: .leading, spacing: 6) {
                    Label("刷机须知", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.amber)
                    warningRow("低版本可升级、高版本可强制降级到目标固件版本，均需强警告二次确认；A/B 分区均可刷，车机自动写非激活分区")
                    warningRow(model.flashTransport == .bluetooth
                               ? "蓝牙刷写中保持仪表供电、靠近车辆、不锁屏；明显慢于 Wi-Fi，断连后重新连接以断点续传，不会假报成功"
                               : "刷写中保持仪表供电，切勿断电或远离热点")
                    warningRow("完成后仪表自动重启并校验 A/B 分区（约 30–60 秒）")
                    warningRow("回滚请选择「原厂 2.5.15 回滚包」，流程完全一致")
                    warningRow("本版支持 mios-tft \(AppModel.firmwareReleaseLabel)：蓝牙音量守卫与 NTM1 音量接口 (EXT 136..139)、独立倒车寄存器 (EXT 198)、原始档位寄存器 (EXT 199，E/C/F/D/S 全档位)、天气预报寄存器 (EXT 280..284)、通话状态寄存器 (EXT 285..286)、动力电池电压/电流寄存器 (EXT 190/191/287..289)，向后兼容旧主题；大主题防碎片原子提交与 /data 残留自动回收，主题页可看 /data 容量并一键清理残留")
                }
            }
        }
    }

    private func firmwareDownloadConfirmMessage(_ entry: FirmwareCatalogEntry) -> String {
        var lines = ["大小 \(entry.sizeText)（\(entry.size) B），经代理线路下载，失败自动切换线路；校验大小与 D2X5 结构后载入为当前包，不会直接刷机。"]
        if entry.isDowngrade {
            lines.append("这是降级回退：内置为 v\(FirmwareCatalog.bundledVersion)，旧固件缺少新寄存器（如 EXT199 原始档位），新主题部分功能会回退。")
        }
        if entry.isBundled {
            lines.append("该版本已随 App 内置，一般无需重新下载。")
        }
        if model.firmwareDownloadState?.tag != entry.tag,
           case .done(let loadedTag) = model.firmwareDownloadState {
            lines.append("当前已载入 \(loadedTag)，下载成功后将替换为 \(entry.tag)。")
        }
        return lines.joined(separator: "\n")
    }

    private func firmwareBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    @ViewBuilder
    private func firmwareVersionRow(_ entry: FirmwareCatalogEntry) -> some View {
        let state = model.firmwareDownloadState
        let isThisRow = state?.tag == entry.tag
        let busyElsewhere = state?.isBusy == true && !isThisRow
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("mios-tft \(entry.tag)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Palette.text)
                        if entry.isBundled {
                            firmwareBadge("内置", color: Palette.toneB)
                        } else if entry.isDowngrade {
                            firmwareBadge("降级", color: Palette.amber)
                        }
                        if isThisRow, case .done = state {
                            firmwareBadge("当前已载入", color: Palette.green)
                        }
                    }
                    Text("\(entry.releasedAt) · \(entry.sizeText)")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }
                Spacer()
                firmwareVersionAction(entry, state: isThisRow ? state : nil, busyElsewhere: busyElsewhere)
            }

            if isThisRow {
                switch state {
                case .downloading(_, let route, let received, let total, let speed):
                    ProgressView(value: FirmwareDownloadFormat.fraction(received: received, total: total) ?? 0)
                        .animation(Motion.standard, value: FirmwareDownloadFormat.fraction(received: received, total: total) ?? 0)
                        .tint(Palette.toneA)
                    Text(firmwareProgressText(route: route, received: received, total: total, speed: speed))
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                case .validating:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("下载完成，正在校验大小与 D2X5 结构…")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                    }
                case .failed(_, let message):
                    MessageBanner(tone: .error, message: "下载失败：\(message)。可重试，或换个网络再试。")
                        .operationExpand(active: true)
                case .done:
                    Text("已载入为当前包。下一步：点上方「校验固件包」，确认无误后再开始刷机。")
                        .font(.caption2)
                        .foregroundColor(Palette.green)
                        .fixedSize(horizontal: false, vertical: true)
                case nil:
                    EmptyView()
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(busyElsewhere ? 0.45 : 1)
    }

    private func firmwareProgressText(route: AppDownloadRoute, received: Int, total: Int, speed: Double) -> String {
        var parts = ["\(FirmwareDownloadFormat.percent(received: received, total: total))",
                     "\(FirmwareDownloadFormat.bytes(received)) / \(FirmwareDownloadFormat.bytes(total))",
                     FirmwareDownloadFormat.speed(bytesPerSecond: speed),
                     "线路 \(route.title)"]
        if let eta = FirmwareDownloadFormat.eta(received: received, total: total, bytesPerSecond: speed) {
            parts.append(eta)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func firmwareVersionAction(_ entry: FirmwareCatalogEntry,
                                       state: FirmwareDownloadState?,
                                       busyElsewhere: Bool) -> some View {
        switch state {
        case .downloading, .validating:
            Button("取消下载", role: .destructive) { model.cancelFirmwareDownload() }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 36)
        case .done:
            Button("校验固件包") { model.inspectFirmware() }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 36)
                .disabled(model.operation != .idle)
        case .failed:
            Button("重试") { pendingFirmwareDownload = entry }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 36)
                .disabled(model.flashing || busyElsewhere)
        case nil:
            Button(entry.isBundled ? "重新下载" : "下载") { pendingFirmwareDownload = entry }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 36)
                .disabled(model.flashing || busyElsewhere)
        }
    }

    private func postFlashTone(_ result: String) -> BannerTone {
        if result.contains("通过") { return .success }
        if result.contains("警告") || result.contains("失败") { return .error }
        return .warning
    }

    private func warningRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("·")
                .font(.caption)
                .foregroundColor(Palette.muted)
            Text(text)
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sizeHint(_ choice: FirmwareChoice) -> String {
        switch choice {
        case .mios:
            return AppModel.hasBundledMios
                ? "\(AppModel.miosAsset.expectedSize) B · 内置资源，校验/刷机时校验 SHA-256"
                : "未内置 · 请选择本地 mios-tft.bin"
        case .stock:
            return AppModel.hasBundledStock
                ? "\(AppModel.stockAsset.expectedSize) B · FullAB 回滚包"
                : "未内置 · 请选择本地原厂回滚包"
        case .custom: return "从「文件」App 选择 mios-tft.bin 类 D2X5 包"
        }
    }
}

private struct FirmwareChoiceRow: View {
    let choice: FirmwareChoice
    let title: String
    let hint: String
    let selected: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.subheadline)
                    .foregroundColor(selected ? Palette.toneA : Palette.muted)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text(hint)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Layout.panelPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
        .accessibilityLabel("\(title)，\(hint)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}


// MARK: - Force flash disclaimer (build62)

/// 强制刷入免责弹窗：倒计时结束前确认按钮禁用，不可下滑关闭。
struct ForceFlashDisclaimerView: View {
    @EnvironmentObject private var model: AppModel
    @State private var appeared = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label("强制刷入免责声明", systemImage: "exclamationmark.octagon.fill")
                        .font(.headline.weight(.bold))
                        .foregroundColor(Palette.red)
                    Text(model.forceFlashWarning ?? "")
                        .font(.subheadline)
                        .foregroundColor(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.forceFlashCountdown > 0 {
                        Label("请阅读以上内容，\(model.forceFlashCountdown) 秒后可确认",
                              systemImage: "hourglass")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.amber)
                            .operationExpand(active: model.forceFlashCountdown > 0)
                    }
                    AppButton(title: model.forceFlashCountdown > 0
                                ? "我已阅读并自担风险（\(model.forceFlashCountdown)）"
                                : "我已阅读并自担风险，强制刷入",
                              icon: "exclamationmark.octagon.fill",
                              tone: .danger, filled: true,
                              disabled: model.forceFlashCountdown > 0) {
                        model.confirmForceFlashDisclaimer()
                    }
                    AppButton(title: "取消", icon: "xmark.circle", tone: .neutral) {
                        model.cancelForceFlashDisclaimer()
                    }
                }
                .padding(Layout.screenPadding)
                .operationPopIn(active: appeared)
                .onAppear { appeared = true }
            }
            .navigationTitle("强制刷入")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }
}


// MARK: - Card 4: 智能续航 v2 (build76, 16869 0x40/0x41)

struct SmartRangeCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmReset = false
    @State private var confirmDisable = false
    @State private var confirmChange = false

    private var busy: Bool { model.smartRangeBusy || model.themeBusy || model.flashing }

    var body: some View {
        SectionCard(step: "4",
                    icon: "battery.100percent",
                    title: "智能续航 v2",
                    subtitle: "电池安时锚定 · 长期稳态电耗与冬夏温降解耦 · 16869",
                    tint: Palette.toneB) {
            Text("填写电池额定容量（10.0 ~ 250.0 Ah，如 57 或 140）保存后，内置 UI 与全部 .ntm 主题自动切换为智能续航；单次骑行内仅随里程平稳递减不乱跳，跨骑行持续学习真实电耗与低温可用安时。")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField("电池容量 Ah", text: $model.smartRangeAhInput)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .disabled(busy)
                    .accessibilityLabel("电池额定容量，安时")
                Text("Ah").font(.footnote.weight(.semibold)).foregroundColor(Palette.muted)
            }

            AdaptiveActionRow {
                AppButton(title: "查询学习状态", icon: "arrow.clockwise", tone: .secondary,
                          disabled: busy || model.tftIP.isEmpty) { model.querySmartRange() }
                AppButton(title: "写入容量并启用", icon: "checkmark.circle", tone: .accent, filled: true,
                          disabled: busy || model.tftIP.isEmpty || model.smartRangeInputDah == nil) {
                    if let cur = model.smartRangeStatus, cur.capacityDah >= 100,
                       let dah = model.smartRangeInputDah, dah != cur.capacityDah {
                        confirmChange = true
                    } else {
                        model.saveSmartRange()
                    }
                }
            }
            AdaptiveActionRow {
                AppButton(title: "重置学习数据", icon: "arrow.counterclockwise", tone: .neutral,
                          disabled: busy || model.tftIP.isEmpty) { confirmReset = true }
                AppButton(title: "恢复原厂续航", icon: "arrow.uturn.backward", tone: .danger,
                          disabled: busy || model.tftIP.isEmpty) { confirmDisable = true }
            }

            InsetPanel {
                Text(model.smartRangeMessage)
                    .font(.caption)
                    .foregroundColor(model.smartRangeUnsupported ? Palette.amber : Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .confirmationDialog("修改电池容量？", isPresented: $confirmChange, titleVisibility: .visible) {
            Button("重置并启用", role: .destructive) { model.saveSmartRange() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("修改容量将自动重置旧学习记录并按新容量重新收敛，确定继续吗？")
        }
        .confirmationDialog("重置智能续航学习数据？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("确定重置", role: .destructive) { model.resetSmartRange() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("重置后将恢复初始先验电耗（460.0 mAh/km）重新学习。")
        }
        .confirmationDialog("恢复车机原厂续航？", isPresented: $confirmDisable, titleVisibility: .visible) {
            Button("恢复原厂", role: .destructive) { model.disableSmartRange() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定关闭智能续航并恢复车机原厂续航显示吗？")
        }
    }
}

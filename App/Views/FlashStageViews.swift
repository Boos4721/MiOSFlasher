import SwiftUI

// MARK: - Flash stage tracker

enum FlashPhase: Int, CaseIterable, Hashable {
    case connect = 0
    case verify = 1
    case transfer = 2
    case write = 3
    case finish = 4

    var title: String {
        switch self {
        case .connect: return "连接"
        case .verify: return "校验"
        case .transfer: return "传输"
        case .write: return "写入"
        case .finish: return "完成"
        }
    }
}

struct FlashStageState {
    let current: FlashPhase?
    let isFailed: Bool
    let isComplete: Bool
    let isActive: Bool

    init(stageText: String, progress: Double, flashing: Bool, failed: Bool) {
        if failed {
            isFailed = true
            isComplete = false
            isActive = true
            current = FlashStageState.phase(for: stageText, progress: progress, flashing: flashing, failed: true)
        } else if !flashing && progress >= 1 {
            isFailed = false
            isComplete = true
            isActive = true
            current = .finish
        } else {
            isFailed = false
            isComplete = false
            isActive = flashing || progress > 0
            current = (flashing || progress > 0)
                ? FlashStageState.phase(for: stageText, progress: progress, flashing: flashing, failed: false)
                : nil
        }
    }

    func isDone(_ phase: FlashPhase) -> Bool {
        if isComplete { return true }
        guard let current = current else { return false }
        return phase.rawValue < current.rawValue
    }

    private static func phase(for text: String, progress: Double, flashing: Bool, failed: Bool) -> FlashPhase {
        if text.contains("刷机指令完成") || text.contains("刷机完成") { return .finish }
        if text.contains("传输完成") || text.contains("MD5 与 CRC") || text.contains("RESET") || text.contains("等待车机校验") { return .write }
        if text.contains("BEGIN 握手成功") || text.contains("开始高速传输") || text.contains("高速传输") { return .transfer }
        if text.contains("正在校验固件包") || text.contains("解析并校验固件包") || text.contains("固件校验通过") || text.contains("包信息") { return .verify }
        if text.contains("正在连接车机") || text.contains("TCP 已连接") || text.contains("发送 BEGIN") { return .connect }
        if failed {
            if text.contains("版本") || text.contains("2.5.15") || text.contains("校验") || text.contains("固件") || text.contains("SHA-256") || text.contains("缺失") || text.contains("过大") { return .verify }
            if text.contains("WRITE") || text.contains("写入") || text.contains("CRC") || text.contains("MD5") { return .write }
            if text.contains("取消") || text.contains("传输") { return .transfer }
            if text.contains("TCP") || text.contains("连接") || text.contains("BEGIN") || text.contains("超时") || text.contains("Wi-Fi") || text.contains("IP") || text.contains("热点") { return .connect }
        }
        if progress > 0 && progress < 1 { return .transfer }
        if flashing { return .transfer }
        return .verify
    }
}

struct FlashStageStepper: View {
    let state: FlashStageState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                verticalLayout
            } else {
                horizontalLayout
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var horizontalLayout: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(FlashPhase.allCases.enumerated()), id: \.element) { index, phase in
                VStack(spacing: 6) {
                    node(for: phase)
                    Text(phase.title)
                        .font(.caption2.weight(phase == state.current ? .semibold : .regular))
                        .foregroundColor(labelColor(for: phase))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    if index < FlashPhase.allCases.count - 1 {
                        GeometryReader { geo in
                            Rectangle()
                                .fill(connectorColor(after: phase))
                                .frame(width: geo.size.width / 2, height: 2)
                                .position(x: geo.size.width * 0.75, y: 12)
                        }
                    }
                }
            }
        }
    }

    private var verticalLayout: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(FlashPhase.allCases, id: \.self) { phase in
                HStack(spacing: 10) {
                    node(for: phase)
                    Text(phase.title)
                        .font(.subheadline.weight(phase == state.current ? .semibold : .regular))
                        .foregroundColor(labelColor(for: phase))
                    if phase == state.current {
                        if state.isFailed {
                            StatusBadge(text: "失败", color: Palette.red)
                        } else if state.isComplete {
                            StatusBadge(text: "完成", icon: "checkmark", color: Palette.toneB)
                        } else {
                            StatusBadge(text: "进行中", color: Palette.toneA)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func node(for phase: FlashPhase) -> some View {
        let done = state.isDone(phase)
        let failedHere = state.isFailed && phase == state.current
        let activeHere = !done && phase == state.current && !state.isComplete
        let fill: Color
        let stroke: Color
        let iconName: String?

        if done {
            fill = Palette.toneB
            stroke = Color.clear
            iconName = "checkmark"
        } else if failedHere {
            fill = Palette.red
            stroke = Color.clear
            iconName = "xmark"
        } else if activeHere {
            fill = Palette.toneA
            stroke = Color.clear
            iconName = "circle.fill"
        } else {
            fill = Palette.surfaceInset
            stroke = Palette.border
            iconName = nil
        }

        return ZStack {
            Circle().fill(fill).frame(width: 24, height: 24)
            Circle().stroke(stroke, lineWidth: 1).frame(width: 24, height: 24)
            if let iconName = iconName {
                Image(systemName: iconName)
                    .font(.system(size: iconName == "circle.fill" ? 6 : 10, weight: .bold))
                    .foregroundColor(Palette.onFill)
            }
        }
    }

    private func labelColor(for phase: FlashPhase) -> Color {
        if state.isFailed && phase == state.current { return Palette.red }
        if state.isDone(phase) { return Palette.textSecondary }
        if phase == state.current { return Palette.text }
        return Palette.muted
    }

    private func connectorColor(after phase: FlashPhase) -> Color {
        if state.isFailed && phase == state.current { return Palette.border }
        if state.isDone(phase) { return Palette.toneB.opacity(0.8) }
        return Palette.border
    }

    private var accessibilityText: String {
        var parts = ["刷机阶段"]
        if state.isFailed, let current = state.current {
            parts.append("在\(current.title)失败")
        } else if state.isComplete {
            parts.append("全部完成")
        } else if let current = state.current {
            parts.append("当前\(current.title)")
        } else {
            parts.append("未开始")
        }
        return parts.joined(separator: "，")
    }
}

struct FlashStatusPanel: View {
    let stageText: String
    let progress: Double
    let flashing: Bool
    let failed: Bool
    let stats: String

    private var state: FlashStageState {
        FlashStageState(stageText: stageText, progress: progress, flashing: flashing, failed: failed)
    }

    var body: some View {
        let state = self.state
        VStack(alignment: .leading, spacing: 12) {
            if state.isActive {
                FlashStageStepper(state: state)
                    .operationExpand(active: state.isActive)
            }
            if failed {
                MessageBanner(tone: .error, message: stageText, title: "刷机未完成", guidance: failureGuidance)
                    .operationExpand(active: failed)
            } else if state.isComplete {
                MessageBanner(tone: .success, message: stageText, title: "刷机指令已下发",
                              guidance: "请保持车辆通电，等待仪表写完 4 个分区并自动重启（约 30–60 秒）；重启后再确认版本与功能。")
                    .operationExpand(active: state.isComplete)
            } else if flashing {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(stageText)
                            .font(.footnote.weight(.medium))
                            .foregroundColor(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text("\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
                            .font(.footnote.weight(.bold))
                            .foregroundColor(Palette.toneA)
                            .smoothPercentText()
                            .animation(Motion.standard, value: progress)
                    }
                    ProgressView(value: min(max(progress, 0), 1))
                        .tint(Palette.toneA)
                        .animation(Motion.standard, value: progress)
                    Text(stats)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .operationExpand(active: flashing)
            } else {
                StatusRow(text: stageText, color: Palette.muted, icon: "circle.dashed")
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(failed ? Palette.red.opacity(0.08) : Palette.surfaceInset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(failed ? Palette.red.opacity(0.35) : Palette.border, lineWidth: 1)
        )
    }

    private var failureGuidance: String {
        if stageText.contains("取消") {
            return "已取消刷机。请检查 Wi-Fi 连接与仪表供电后，可重新点「开始刷机」。"
        }
        if stageText.contains("版本") || stageText.contains("2.5.15") {
            return "下一步：请先在官方 App 将仪表升级到 TFT 2.5.15，再重新连接读取版本寄存器。"
        }
        if stageText.contains("校验") || stageText.contains("SHA-256") || stageText.contains("缺失") || stageText.contains("过大") || stageText.contains("请先选择") {
            return "下一步：请重新选择固件包，再点「校验固件包」确认包完整且版本匹配。"
        }
        return "下一步：确认已加入车机热点且 IP/端口可达（在「Wi-Fi 通道」点「测试连通」），保持仪表供电后重试；详细错误可在「日志」页查看。"
    }
}

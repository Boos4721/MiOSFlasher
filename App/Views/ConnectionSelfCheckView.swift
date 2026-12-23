import SwiftUI
import MiOSFlasherCore

/// 连接自查向导（build59）：逐项 通过/警告/未通过 + 人话原因 + 一键修复。
/// 入口在刷机页连接卡；判定在 Core `ConnectionSelfCheck`。
struct ConnectionSelfCheckView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    summaryCard
                    ForEach(model.connectionSelfCheckItems) { item in
                        itemCard(item)
                    }
                    AppButton(title: model.connectionSelfCheckRunning ? "检测中..." : "重新检测",
                              icon: "arrow.clockwise", tone: .accent, filled: true,
                              disabled: model.connectionSelfCheckRunning,
                              showsProgress: model.connectionSelfCheckRunning) {
                        model.runConnectionSelfCheck()
                    }
                    Text("说明：「本地网络」权限 iOS 不提供直接查询，本页用 16869 实测结果反推；定位权限不挡蓝牙连接与加入热点，只影响 Wi-Fi 名称读取和路测后台 GPS。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Color.clear.frame(height: 8)
                }
                .onAppear {
                    if model.connectionSelfCheckItems.isEmpty {
                        model.runConnectionSelfCheck()
                    }
                }
                .padding(Layout.screenPadding)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    DualToneMark(height: 18)
                    Text("连接自查")
                        .font(.headline)
                        .foregroundColor(Palette.text)
                }
                Text("蓝牙 · 定位 · 本地网络 · 热点 · 16869 · 记住车辆/密钥，逐项排查连不上原因。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let checkedAt = model.connectionSelfCheckCheckedAt {
                    Text("上次检测 \(checkedAt.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }
            }
            Spacer(minLength: 0)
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
            .accessibilityLabel("关闭连接自查")
        }
    }

    private var summaryCard: some View {
        let summary = ConnectionSelfCheck.summary(of: model.connectionSelfCheckItems)
        let tone: BannerTone = summary.failCount > 0 ? .error
            : (summary.warningCount > 0 ? .warning : .success)
        return VStack(alignment: .leading, spacing: 8) {
            MessageBanner(tone: tone, message: summary.headline,
                          title: model.connectionSelfCheckRunning ? "正在检测…" : "自查结论")
            HStack(spacing: 8) {
                countPill("通过", count: summary.passCount, color: Palette.green)
                countPill("警告", count: summary.warningCount, color: Palette.amber)
                countPill("未通过", count: summary.failCount, color: Palette.red)
            }
        }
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
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(color.opacity(0.35), lineWidth: 1))
    }

    private func statusColor(_ status: ConnectionSelfCheck.Status) -> Color {
        switch status {
        case .pass: return Palette.green
        case .warning: return Palette.amber
        case .fail: return Palette.red
        }
    }

    private func statusIcon(_ status: ConnectionSelfCheck.Status) -> String {
        switch status {
        case .pass: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        }
    }

    private func kindIcon(_ kind: ConnectionSelfCheck.Kind) -> String {
        switch kind {
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .location: return "location.fill"
        case .localNetwork: return "network"
        case .hotspotJoin: return "wifi.router.fill"
        case .themePort: return "antenna.radiowaves.left.and.right"
        case .rememberedVehicle: return "key.fill"
        }
    }

    private func itemCard(_ item: ConnectionSelfCheck.Item) -> some View {
        let color = statusColor(item.status)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: kindIcon(item.kind))
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text(item.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 4)
                StatusBadge(text: item.status.label,
                            icon: statusIcon(item.status),
                            color: color,
                            filled: item.status == .fail)
            }
            Text(item.detail)
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if item.fixAction != .none {
                AppButton(title: item.fixTitle,
                          icon: "wrench.and.screwdriver",
                          tone: item.status == .fail ? .accent : .secondary,
                          filled: item.status == .fail,
                          compact: true, expand: false,
                          disabled: model.connectionSelfCheckRunning) {
                    model.performSelfCheckFix(item.fixAction)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .stroke(color.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title)，\(item.status.label)。\(item.detail)")
    }
}

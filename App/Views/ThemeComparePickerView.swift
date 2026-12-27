import SwiftUI
import MiOSFlasherCore

/// 选择 A/B 对比中的主题 B（内置或本机 .ntm，完全离线）。
struct ThemeComparePickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let themeATitle: String
    let excludedKey: String?
    let onPick: (ThemeCompareSource) -> Void

    private var options: [ThemeCompareOption] {
        model.themeCompareOptions(excludingKey: excludedKey)
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if options.isEmpty {
                        EmptyStateCard(icon: "rectangle.split.2x1",
                                       title: "没有可对比的主题",
                                       message: "请先导入另一个本机 .ntm 主题包，或等待内置主题可用。")
                    } else {
                        VStack(spacing: 8) {
                            ForEach(options) { option in
                                optionRow(option)
                            }
                        }
                    }
                    Text("对比模式完全离线运行：两侧主题共享同一模拟状态，拖动中间分隔线查看差异，不会连接车辆或修改主题。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 16)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("选择对比主题 B")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("左侧 A：\(themeATitle) · 右侧 B：点击下方选择")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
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
            .accessibilityLabel("取消选择对比主题")
        }
    }

    private func optionRow(_ option: ThemeCompareOption) -> some View {
        Button {
            onPick(option.source)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(Palette.toneB.opacity(0.14))
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Palette.toneB)
                }
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                    Text(option.subtitle)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
            }
            .padding(Layout.panelPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("选择对比主题 B：\(option.title)")
    }
}

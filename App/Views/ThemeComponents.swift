import SwiftUI
import MiOSFlasherCore

// MARK: - Slot cards

struct ThemeSlotCard: View {
    let slot: MthClient.SlotInfo
    let isActive: Bool
    let busy: Bool
    let onActivate: () -> Void
    let onDelete: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Text("#\(slot.slot)")
                    .font(.system(.footnote, design: .monospaced).weight(.bold))
                    .foregroundColor(isActive ? Palette.toneA : Palette.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isActive ? Palette.toneA.opacity(0.16) : Palette.surfaceInset)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isActive ? Palette.toneA.opacity(0.45) : Palette.border, lineWidth: 1)
                    )
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(slot.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if isActive {
                            StatusBadge(text: "当前", icon: "checkmark.circle.fill", color: Palette.toneA, filled: true)
                                .layoutPriority(1)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(slot.slug)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("·")
                            .font(.caption)
                            .foregroundColor(Palette.muted)
                        Text(FileSizeText.format(slot.size))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }

            actionArea
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                    .fill(Palette.surface)
                if isActive {
                    RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                        .fill(Palette.toneA.opacity(0.075))
                }
            }
            .shadow(color: Palette.cardShadow, radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .stroke(isActive ? Palette.toneA : Palette.border, lineWidth: isActive ? 1.8 : 1)
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actionArea: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                if isActive {
                    activePill
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    activateButton(expand: true)
                }
                deleteButton(expand: true)
            }
        } else {
            HStack(spacing: 8) {
                if isActive {
                    activePill
                } else {
                    activateButton(expand: false)
                }
                Spacer(minLength: 0)
                deleteButton(expand: false)
            }
        }
    }

    private var activePill: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold))
            Text("已启用")
                .font(.footnote.weight(.semibold))
        }
        .foregroundColor(Palette.toneA)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
        .background(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(Palette.toneA.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(Palette.toneA.opacity(0.35), lineWidth: 1)
        )
        .accessibilityLabel("槽位 \(slot.slot) 当前已启用")
    }

    private func activateButton(expand: Bool) -> some View {
        AppButton(title: "启用", icon: "checkmark", tone: .accent, filled: true, compact: true, expand: expand,
                  disabled: busy,
                  accessibilityLabel: "启用槽位 \(slot.slot) \(slot.title)") {
            onActivate()
        }
    }

    private func deleteButton(expand: Bool) -> some View {
        Button(action: onDelete) {
            HStack(spacing: 5) {
                Image(systemName: "trash")
                    .font(.footnote.weight(.semibold))
                Text("删除")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundColor(Palette.red)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: expand ? .infinity : nil, minHeight: 38)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(Palette.red.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(Palette.red.opacity(0.30), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(busy)
        .opacity(busy ? 0.42 : 1)
        .accessibilityLabel("删除槽位 \(slot.slot) \(slot.title)")
    }
}

struct BuiltinSlotCard: View {
    let isActive: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isActive ? Palette.toneA.opacity(0.16) : Palette.surfaceInset)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isActive ? Palette.toneA : Palette.textSecondary)
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("内置默认主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                    if isActive {
                        StatusBadge(text: "当前", icon: "checkmark.circle.fill", color: Palette.toneA, filled: true)
                            .layoutPriority(1)
                    }
                }
                Text("槽位 内置 · 系统自带，可在顶部一键切回")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                    .fill(Palette.surface)
                if isActive {
                    RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                        .fill(Palette.toneA.opacity(0.075))
                }
            }
            .shadow(color: Palette.cardShadow, radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .stroke(isActive ? Palette.toneA : Palette.border, lineWidth: isActive ? 1.8 : 1)
        )
    }
}

// MARK: - Builtin themes

struct BuiltinThemeStyle {
    let color: Color
    let icon: String
    let caption: String
    let fileSize: Int?

    init(theme: BuiltinTheme) {
        switch theme {
        case .xiaomi:
            color = Palette.xiaomi
            icon = "sparkles"
            caption = "小米澎湃 OS · 光域全量版（置顶推荐）"
        case .eva:
            color = Palette.eva
            icon = "bolt.fill"
            caption = "EVA 战术蜂窝 · 橙色高对比仪表"
        case .bmw:
            color = Palette.bmw
            icon = "car.fill"
            caption = "BMW iDrive 8 · 蓝色经典布局"
        case .ktm:
            color = Palette.ktm
            icon = "flag.checkered"
            caption = "KTM 赛道 · 大数字橙红风格"
        }
        if let url = AppModel.effectiveBuiltinThemeURL(for: theme),
           let values = try? url.resourceValues(forKeys: [.fileSizeKey]) {
            fileSize = values.fileSize
        } else {
            fileSize = nil
        }
    }
}

struct BuiltinThemeCard: View {
    @EnvironmentObject private var model: AppModel
    let theme: BuiltinTheme
    var hostReady: Bool = true
    var onCompare: () -> Void = {}

    private var style: BuiltinThemeStyle { BuiltinThemeStyle(theme: theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(style.color.opacity(0.20))
                    Image(systemName: style.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(style.color)
                }
                .frame(width: 42, height: 42)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(theme.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text("内置")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(style.color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(style.color.opacity(0.16)))
                    }
                    Text(fileLine)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(style.caption)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Menu {
                    Button {
                        onCompare()
                    } label: {
                        Label("与…对比", systemImage: "rectangle.split.2x1")
                    }
                    Button {
                        model.openThemeShare(builtinTheme: theme)
                    } label: {
                        Label("分享主题", systemImage: "square.and.arrow.up.on.square")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundColor(Palette.textSecondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(theme.title) 主题操作菜单")
            }
            AppButton(title: "预览演示",
                      icon: "play.fill",
                      tone: .secondary,
                      filled: false,
                      accessibilityLabel: "预览演示 \(theme.title) 内置主题并自动播放场景") {
                model.openSimulator(builtinTheme: theme, autoPlayTour: true)
            }
            AdaptiveActionRow {
                AppButton(title: model.vehicleConnectedForOneTap ? "一键刷入" : "连接后刷入",
                          icon: "bolt.fill",
                          tone: .accent,
                          filled: true,
                          disabled: model.themeBusy || !hostReady || !model.vehicleConnectedForOneTap || model.themeConflictReason != nil,
                          accessibilityLabel: model.vehicleConnectedForOneTap
                              ? "一键刷入 \(theme.title) 内置主题"
                              : "连接车辆后刷入 \(theme.title) 内置主题") {
                    model.enableThemeOneTap(builtinTheme: theme)
                }
                AppButton(title: hostReady ? "手动上传" : "连接后上传",
                          icon: "arrow.up.circle",
                          tone: .secondary,
                          compact: true,
                          expand: false,
                          disabled: model.themeBusy || !hostReady || model.themeConflictReason != nil,
                          accessibilityLabel: "手动上传并启用 \(theme.title) 内置主题") {
                    model.uploadTheme(builtinTheme: theme)
                }
                AppButton(title: "模拟器",
                          icon: "play.rectangle",
                          tone: .neutral,
                          compact: true,
                          expand: false,
                          accessibilityLabel: "在模拟器中打开 \(theme.title) 内置主题") {
                    model.openSimulator(builtinTheme: theme)
                }
            }
            AdaptiveActionRow {
                AppButton(title: "主题体检",
                          icon: "stethoscope",
                          tone: .secondary,
                          compact: true,
                          expand: true,
                          accessibilityLabel: "对 \(theme.title) 运行主题体检矩阵") {
                    model.runHealthCheck(builtinTheme: theme)
                }
                AppButton(title: "导出演示视频",
                          icon: "video.fill",
                          tone: .secondary,
                          compact: true,
                          expand: false,
                          accessibilityLabel: "导出 \(theme.title) 演示视频 MP4") {
                    model.exportTourVideo(builtinTheme: theme)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                    .fill(Palette.surface)
                RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                    .fill(style.color.opacity(0.07))
            }
            .shadow(color: Palette.cardShadow, radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .stroke(Palette.toneB.opacity(0.30), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous))
        .onTapGesture {
            Haptics.light()
            model.openSimulator(builtinTheme: theme, autoPlayTour: true)
        }
        .accessibilityHint("点卡片预览演示，按钮刷入，更多操作在右上角菜单")
    }

    private var fileLine: String {
        if let size = style.fileSize {
            return "\(theme.rawValue).ntm · \(FileSizeText.format(size))"
        }
        return "\(theme.rawValue).ntm"
    }
}

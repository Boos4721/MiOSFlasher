import SwiftUI
import UIKit

// MARK: - Design tokens

private extension Color {
    /// 24-bit RGB hex, e.g. `Color(hex: 0xFF7A1A)`.
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0)
    }
}

extension Palette {
    // MARK: Dual-tone system (双色主题)
    /// 色调 A（主色 · EVA 橙）#FF7A1A — 主操作 / 主卡片 / 主按钮 / 当前与选中态。
    static let toneA = Color(hex: 0xFF7A1A)
    /// 色调 B（辅色 · NERV 青）#22D3EE — 次级操作 / 信息 / 高亮 / 链接 / 进度。
    static let toneB = Color(hex: 0x22D3EE)

    // 三套内置主题识别色（仅用于主题卡片图标，卡片框架仍使用双色系统）
    static let eva = Color(hex: 0xFF991F)
    static let bmw = Color(hex: 0x4DA3FF)
    static let ktm = Color(hex: 0xFF6129)

    static let bg = Color(red: 0.043, green: 0.055, blue: 0.078)
    static let surface = Color(red: 0.078, green: 0.094, blue: 0.129)
    static let surfaceInset = Color(red: 0.055, green: 0.071, blue: 0.102)
    static let border = Color.white.opacity(0.09)
    static let dividerLine = Color.white.opacity(0.07)
    static let textSecondary = Color(white: 0.68)
}

// MARK: - Dual-tone accents

/// 双色渐变分隔线，用于状态头等处的点缀。
struct DualToneRule: View {
    var height: CGFloat = 1
    var opacity: Double = 0.7

    var body: some View {
        LinearGradient(
            colors: [Palette.toneA.opacity(opacity), Palette.toneB.opacity(opacity)],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 双色短竖条：橙色主条 + 青色副条，用于标题旁点缀。
struct DualToneMark: View {
    var height: CGFloat = 16

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            Capsule()
                .fill(Palette.toneA)
                .frame(width: 3, height: height)
            Capsule()
                .fill(Palette.toneB)
                .frame(width: 3, height: height * 0.62)
        }
        .accessibilityHidden(true)
    }
}

enum Layout {
    /// 悬浮 TabBar（iOS 26 胶囊）底部占用高度 + 呼吸间距。
    /// 滚动内容底部必须预留此余量，否则滚到底时最后一行会被 TabBar 压住。
    static let tabBarClearance: CGFloat = 56
    static let screenPadding: CGFloat = 16
    static let cardPadding: CGFloat = 16
    static let cardRadius: CGFloat = 18
    static let slotRadius: CGFloat = 16
    static let innerRadius: CGFloat = 12
    static let sectionSpacing: CGFloat = 16
    static let itemSpacing: CGFloat = 10
    static let controlSpacing: CGFloat = 8
}

enum FileSizeText {
    static func format(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }
}

// MARK: - Button styles

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

enum AppButtonTone: Equatable {
    case accent, secondary, success, warning, danger, neutral

    var color: Color {
        switch self {
        case .accent: return Palette.toneA
        case .secondary: return Palette.toneB
        case .success: return Palette.green
        case .warning: return Palette.amber
        case .danger: return Palette.red
        case .neutral: return Palette.muted
        }
    }
}

struct AppButton: View {
    let title: String
    var icon: String? = nil
    var tone: AppButtonTone = .accent
    var tint: Color? = nil
    var filled: Bool = false
    var compact: Bool = false
    var expand: Bool = true
    var disabled: Bool = false
    var showsProgress: Bool = false
    var accessibilityLabel: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if showsProgress {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: foreground))
                        .scaleEffect(0.72)
                } else if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 12 : 13, weight: .semibold))
                }
                Text(title)
                    .font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(compact ? 1 : 2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
            }
            .foregroundColor(foreground)
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 8 : 12)
            .frame(maxWidth: expand ? .infinity : nil, minHeight: compact ? 38 : 44)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(backgroundFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .accessibilityLabel(accessibilityLabel ?? title)
    }

    private var isNeutral: Bool { tone == .neutral && tint == nil }

    private var baseColor: Color { tint ?? tone.color }

    private var foreground: Color {
        if filled { return Color.black.opacity(0.86) }
        return isNeutral ? Palette.text : baseColor
    }

    private var backgroundFill: Color {
        if filled { return baseColor }
        return isNeutral ? Palette.surfaceInset : baseColor.opacity(0.14)
    }

    private var borderColor: Color {
        if filled { return Color.clear }
        return isNeutral ? Palette.border : baseColor.opacity(0.38)
    }
}

struct QuickActionTile: View {
    let title: String
    let icon: String
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(disabled ? Palette.muted : Palette.toneB)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundColor(disabled ? Palette.muted : Palette.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(Palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .accessibilityLabel(title)
    }
}

/// 普通字号下横排，辅助功能大字号下自动改为竖排，避免按钮文字被挤断行。
struct AdaptiveActionRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var spacing: CGFloat = Layout.controlSpacing
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = Layout.controlSpacing, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: spacing) { content() }
        } else {
            HStack(spacing: spacing) { content() }
        }
    }
}

// MARK: - Badges & rows

struct StatusBadge: View {
    let text: String
    var icon: String? = nil
    var color: Color = Palette.toneB
    var filled: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundColor(filled ? Color.black.opacity(0.86) : color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(filled ? color : color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(filled ? 0 : 0.38), lineWidth: 1))
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var valueColor: Color = Palette.text
    var copyable: Bool = false
    var monospaced: Bool = true
    @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 76
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.footnote)
                .foregroundColor(Palette.textSecondary)
                .frame(width: labelWidth, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(.footnote, design: .monospaced) : .footnote)
                .foregroundColor(valueColor)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if copyable {
                Button {
                    UIPasteboard.general.string = value
                    copied = true
                    UIAccessibility.post(notification: .announcement, argument: "已复制\(key)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(copied ? Palette.green : Palette.toneB)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("复制\(key)")
            }
        }
    }
}

struct StatusRow: View {
    let text: String
    var color: Color = Palette.muted
    var icon: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(color)
                    .padding(.top, 1)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .padding(.top, 5)
            }
            Text(text)
                .font(.footnote)
                .foregroundColor(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }
}

enum BannerTone: Equatable {
    case info, success, warning, error

    var color: Color {
        switch self {
        case .info: return Palette.toneB
        case .success: return Palette.green
        case .warning: return Palette.amber
        case .error: return Palette.red
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

struct MessageBanner: View {
    let tone: BannerTone
    let message: String
    var title: String? = nil
    var guidance: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tone.icon)
                .font(.footnote.weight(.semibold))
                .foregroundColor(tone.color)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                if let title = title {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(tone.color)
                }
                Text(message)
                    .font(.footnote)
                    .foregroundColor(tone == .error ? tone.color : Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let guidance = guidance {
                    Text(guidance)
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(tone.color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(tone.color.opacity(0.32), lineWidth: 1))
    }
}

// MARK: - Containers

struct InsetPanel<Content: View>: View {
    var tint: Color? = nil
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(tint?.opacity(0.10) ?? Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(tint?.opacity(0.32) ?? Palette.border, lineWidth: 1)
            )
    }
}

struct SectionCard<Content: View>: View {
    let step: String?
    let icon: String
    let title: String
    let subtitle: String?
    var tint: Color = Palette.toneA
    @ViewBuilder let content: () -> Content

    init(step: String? = nil,
         icon: String,
         title: String,
         subtitle: String? = nil,
         tint: Color = Palette.toneA,
         @ViewBuilder content: @escaping () -> Content) {
        self.step = step
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(0.16))
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(tint)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let step = step {
                            Text(step)
                                .font(.caption.weight(.bold))
                                .foregroundColor(tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(tint.opacity(0.16)))
                        }
                        Text(title)
                            .font(.headline)
                            .foregroundColor(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let subtitle = subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .fill(Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
    }
}

struct ListSectionTitle: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                }
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
            }
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }
}

struct EmptyStateCard: View {
    let icon: String
    let title: String
    let message: String
    var tint: Color = Palette.toneB
    var actionTitle: String? = nil
    var actionIcon: String? = nil
    var actionDisabled: Bool = false
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 48, height: 48)
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(tint)
            }
            .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Palette.text)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.footnote)
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle = actionTitle, let action = action {
                AppButton(title: actionTitle, icon: actionIcon, tone: .accent, filled: true, expand: false, disabled: actionDisabled, action: action)
                    .padding(.top, 2)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }
}

struct LoadingStateCard: View {
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Palette.text)
                Text(message)
                    .font(.footnote)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }
}

// MARK: - List helpers

private struct CardListRowModifier: ViewModifier {
    var top: CGFloat
    var bottom: CGFloat

    func body(content: Content) -> some View {
        content
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: Layout.screenPadding, bottom: bottom, trailing: Layout.screenPadding))
    }
}

extension View {
    func cardRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        modifier(CardListRowModifier(top: top, bottom: bottom))
    }

    @ViewBuilder
    func transparentListBackground() -> some View {
        if #available(iOS 16.0, *) {
            scrollContentBackground(.hidden)
        } else {
            onAppear { UITableView.appearance().backgroundColor = .clear }
        }
    }
}

// MARK: - Local files

struct LocalFileList: View {
    @EnvironmentObject private var model: AppModel
    let ext: String
    let asTheme: Bool

    private var files: [LocalFile] {
        model.localFiles.filter { $0.ext == ext }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("本机文件 (.\(ext))", systemImage: "folder")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
                Spacer()
                Button {
                    model.refreshLocalFiles()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("刷新本机 .\(ext) 文件列表")
            }

            if files.isEmpty {
                Text("暂无。把 .\(ext) 存到「文件 → 我的 iPhone → MIOS Flasher」后点「刷新」，可直接点列表导入，不走系统选择器。")
                    .font(.caption)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 6) {
                    ForEach(files) { file in
                        Button {
                            model.importLocalFile(file, asTheme: asTheme)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc")
                                    .font(.footnote)
                                    .foregroundColor(Palette.toneB)
                                Text(file.name)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(Palette.text)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(FileSizeText.format(file.size))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(Palette.textSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(Palette.muted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("导入本机文件 \(file.name)，\(FileSizeText.format(file.size))")
                    }
                }
            }
        }
    }
}

/// Two-tone author signature: "Boos" in tone A (orange), "4721" in tone B (cyan).
struct SignatureText: View {
    var body: some View {
        Text("Boos").foregroundColor(Palette.toneA)
        + Text("4721").foregroundColor(Palette.toneB)
    }
}

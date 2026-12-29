import SwiftUI
import UIKit

// MARK: - Adaptive palette (日夜主题)

private extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                  green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(hex & 0xFF) / 255.0,
                  alpha: alpha)
    }
}

struct Palette {
    // MARK: Dual-tone system (双色主题)
    /// 色调 A（主色 · EVA 橙）：深色 #FF7A1A；浅色加深至 #AD430A，保证浅底文字对比度 ≥4.5:1。
    static let toneA = adaptive(light: UIColor(hex: 0xAD430A), dark: UIColor(hex: 0xFF7A1A))
    /// 色调 B（辅色 · NERV 青）：深色 #22D3EE；浅色加深至 #0A6B84，保证浅底文字对比度 ≥4.5:1。
    static let toneB = adaptive(light: UIColor(hex: 0x0A6B84), dark: UIColor(hex: 0x22D3EE))

    static let xiaomi = adaptive(light: UIColor(hex: 0xC2410C), dark: UIColor(hex: 0xFF6900))
    static let eva = adaptive(light: UIColor(hex: 0xB45309), dark: UIColor(hex: 0xFF991F))
    static let bmw = adaptive(light: UIColor(hex: 0x1A5FB4), dark: UIColor(hex: 0x4DA3FF))
    static let ktm = adaptive(light: UIColor(hex: 0xB83A12), dark: UIColor(hex: 0xFF6129))

    static let bg = adaptive(light: UIColor(hex: 0xF3F5FA),
                             dark: UIColor(red: 0.043, green: 0.055, blue: 0.078, alpha: 1))
    static let surface = adaptive(light: UIColor(hex: 0xFFFFFF),
                                  dark: UIColor(red: 0.078, green: 0.094, blue: 0.129, alpha: 1))
    static let surfaceInset = adaptive(light: UIColor(hex: 0xE9EEF6),
                                       dark: UIColor(red: 0.055, green: 0.071, blue: 0.102, alpha: 1))
    static let border = adaptive(light: UIColor(hex: 0x0F172A, alpha: 0.14),
                                 dark: UIColor(white: 1, alpha: 0.09))

    static let text = adaptive(light: UIColor(hex: 0x0F172A), dark: UIColor(white: 0.93, alpha: 1))
    static let textSecondary = adaptive(light: UIColor(hex: 0x475467), dark: UIColor(white: 0.68, alpha: 1))
    static let muted = adaptive(light: UIColor(hex: 0x5A6879), dark: UIColor(white: 0.55, alpha: 1))

    /// 语义色兼容别名：信息/扫描态沿用双色系统的色调 B（NERV 青）。
    static let blue = Palette.toneB
    static let green = adaptive(light: UIColor(hex: 0x0D7138),
                                dark: UIColor(red: 0.30, green: 0.85, blue: 0.55, alpha: 1))
    static let amber = adaptive(light: UIColor(hex: 0x96530A),
                                dark: UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1))
    static let red = adaptive(light: UIColor(hex: 0xC42222),
                              dark: UIColor(red: 1.0, green: 0.36, blue: 0.36, alpha: 1))

    static let onFill = adaptive(light: UIColor(hex: 0xFFFFFF), dark: UIColor(white: 0, alpha: 0.86))
    static let scrim = adaptive(light: UIColor(white: 0, alpha: 0.36), dark: UIColor(white: 0, alpha: 0.58))
    static let cardShadow = adaptive(light: UIColor(white: 0, alpha: 0.10), dark: .clear)

    static let background = adaptive(light: UIColor(hex: 0xF3F5FA),
                                     dark: UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1))
    static let card = adaptive(light: UIColor(hex: 0xFFFFFF),
                               dark: UIColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1))
    static let stroke = adaptive(light: UIColor(hex: 0x0F172A, alpha: 0.18),
                                 dark: UIColor(red: 0.18, green: 0.20, blue: 0.24, alpha: 1))

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

// MARK: - Appearance setting (跟随系统 / 浅色 / 深色)

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appAppearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 状态头里的日/月图标按钮：点按弹出「跟随系统 / 浅色 / 深色」三选一。
struct AppearanceMenuButton: View {
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw = AppAppearance.system.rawValue
    @Environment(\.colorScheme) private var colorScheme

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Menu {
            ForEach(AppAppearance.allCases) { option in
                Button {
                    Haptics.selection()
                    withAnimation(Motion.standard) {
                        appearanceRaw = option.rawValue
                    }
                } label: {
                    if appearance == option {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Label(option.title, systemImage: option.icon)
                    }
                }
            }
        } label: {
            Image(systemName: isDark ? "moon.stars.fill" : "sun.max.fill")
                .font(.system(size: 13, weight: .semibold))
                .id(isDark)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .foregroundColor(isDark ? Palette.toneB : Palette.toneA)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Palette.surfaceInset))
                .overlay(Circle().strokeBorder(Palette.border, lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel("外观设置")
        .accessibilityValue(appearance.title)
        .accessibilityHint("点按选择跟随系统、浅色或深色")
    }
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
    static let tabBarClearance: CGFloat = 56
    static let screenPadding: CGFloat = 16
    static let cardPadding: CGFloat = 16
    /// 内嵌面板 / 横幅内边距；紧凑行内边距。外层卡片统一 cardPadding。
    static let panelPadding: CGFloat = 12
    static let rowPadding: CGFloat = 10
    /// 圆角层级全 App 只用这五档：大卡 18 / 槽位与浮动条 16 / 内嵌面板与按钮 12 /
    /// 紧凑行与缩略图 10 / 小图标容器 8。不要再写裸数字，避免各页各一套。
    static let cardRadius: CGFloat = 18
    static let slotRadius: CGFloat = 16
    static let floatingRadius: CGFloat = 16
    static let innerRadius: CGFloat = 12
    static let compactRadius: CGFloat = 10
    static let microRadius: CGFloat = 8
    static let sectionSpacing: CGFloat = 16
    static let controlSpacing: CGFloat = 8
}

/// 全界面统一动画节奏：展开、常规切换、按压、淡入只用这几档，
/// 新增动效从这里取，不要再写裸 spring 参数，保证各页手感一致。
enum Motion {
    /// iOS 17 以下长展开/长滑动时 spring 位移与大卡阴影合成会叠残影闪动
    /// （build82，iOS 16 实测）：旧系统展开/常规/弹出统一降为淡入，
    /// iOS 17+ 保持原 spring 手感。
    static var isLegacyOS: Bool {
        if #available(iOS 17.0, *) { return false }
        return true
    }
    /// 折叠/展开、长操作进度区展开。
    static var expand: Animation {
        isLegacyOS ? fade : .spring(response: 0.42, dampingFraction: 0.82)
    }
    /// 列表重排、筛选切换、状态切换等常规过渡。
    static var standard: Animation {
        isLegacyOS ? fade : .spring(response: 0.40, dampingFraction: 0.84)
    }
    /// 底部浮动条弹出。
    static var pop: Animation {
        isLegacyOS ? fade : .spring(response: 0.40, dampingFraction: 0.78)
    }
    /// 按压反馈与勾选缩放。
    static let press = Animation.spring(response: 0.28, dampingFraction: 0.72)
    /// 减弱动态效果时的淡入淡出，以及文字/徽标变化。
    static let fade = Animation.easeOut(duration: 0.18)
    static let quickFade = Animation.easeOut(duration: 0.15)

    static func expand(reduceMotion: Bool) -> Animation { reduceMotion ? fade : expand }
    static func standard(reduceMotion: Bool) -> Animation { reduceMotion ? fade : standard }
}

extension View {
    /// 普通卡片统一阴影；浮动条/主入口用 elevated 档，不要各页自定半径。
    /// iOS 17 以下拖滚动条快速长滑时，大卡 radius 10 阴影逐帧重绘会叠残影
    /// （build82 iOS 16 复测仍闪）：旧系统阴影降到 radius 2/4 只留轮廓感，
    /// 靠 1pt 描边分层；iOS 17+ 保持原阴影。
    func appCardShadow(elevated: Bool = false) -> some View {
        if Motion.isLegacyOS {
            return shadow(color: Palette.cardShadow,
                          radius: elevated ? 4 : 2, x: 0, y: 1)
        }
        return shadow(color: Palette.cardShadow,
                      radius: elevated ? 14 : 10, x: 0, y: elevated ? 5 : 4)
    }

    /// iOS 17 以下大卡合成隔离：整卡压成一层再滚动，避免子视图逐层重绘残影；
    /// 只用在刷机页五张大卡（SectionCard），不全页 drawingGroup。
    @ViewBuilder
    func legacyCardCompositing() -> some View {
        if Motion.isLegacyOS {
            self.compositingGroup()
        } else {
            self
        }
    }

    /// 百分比数字平滑滚动（iOS 16+ 数字过渡，旧系统等宽数字不跳宽）。
    @ViewBuilder
    func smoothPercentText() -> some View {
        if #available(iOS 16.0, *) {
            self.monospacedDigit()
                .contentTransition(.numericText())
        } else {
            self.monospacedDigit()
        }
    }
}

/// 加载骨架块：占位尺寸与真实内容一致，加载完成不跳变；
/// 减弱动态效果时静止显示，不呼吸。
struct SkeletonBlock: View {
    var cornerRadius: CGFloat = Layout.microRadius
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Palette.surfaceInset)
            .opacity(pulsing && !reduceMotion ? 0.55 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
            .accessibilityHidden(true)
    }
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

/// 全界面统一触感反馈（build51）：点按/切换/成功/警告都有对应震动，系统「触感反馈」关闭时自动无感，不需要额外开关。
enum Haptics {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

/// 全界面统一按压反馈：轻微缩放 + 变淡，松手弹簧回弹。
struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// 大卡片按压反馈：比按钮更克制（0.98），整卡点选时有明确手感又不晃眼。
struct CardPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.92 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// 统一搜索框：聚焦高亮边框、清除按钮淡入淡出、点清除带触感、键盘「搜索」收起。
struct AppSearchField: View {
    let placeholder: String
    @Binding var text: String
    var accessibilityLabel: String = "搜索"
    var inset: Bool = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.footnote.weight(.semibold))
                .foregroundColor(focused ? Palette.toneB : Palette.textSecondary)
            TextField(placeholder, text: $text)
                .font(.subheadline)
                .foregroundColor(Palette.text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { focused = false }
                .accessibilityLabel(accessibilityLabel)
            if !text.isEmpty {
                Button {
                    Haptics.selection()
                    withAnimation(Motion.quickFade) { text = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundColor(Palette.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("清除搜索")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : 4)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: inset ? Layout.compactRadius : Layout.innerRadius, style: .continuous)
            .fill(inset ? Palette.surfaceInset : Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: inset ? Layout.compactRadius : Layout.innerRadius, style: .continuous)
            .stroke(focused ? Palette.toneB.opacity(0.65) : Palette.border, lineWidth: focused ? 1.5 : 1))
        .animation(Motion.fade, value: focused)
        .animation(Motion.quickFade, value: text.isEmpty)
    }
}

extension View {
    /// 弹层统一手感：顶部拖拽条 + 大档位（iOS 16+；iOS 15 保持系统默认）。
    @ViewBuilder
    func appSheetPresentation() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents([.large])
                .presentationDragIndicator(.visible)
        } else {
            self
        }
    }

    /// 滚动时交互式收起键盘（iOS 16+；iOS 15 无此 API，保持原样）。
    @ViewBuilder
    func appScrollDismissKeyboard() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
    }

    /// 卡片入场：依次淡入上浮；开启「减弱动态效果」时直接显示。
    func cardEntrance(index: Int = 0) -> some View {
        modifier(CardEntranceModifier(index: index))
    }

    /// 长操作展开：内容插入时以高度变化为主，配合透明度与轻微位移 spring 展开；
    /// 结束/结果态切换同样平滑。减弱动态效果时只淡入淡出，不缩放、不位移。
    func operationExpand(active: Bool) -> some View {
        modifier(OperationExpandModifier(active: active))
    }

    /// 底部浮动条弹出：缩放 + 透明度 + 上移；减弱动态效果时只淡入淡出。
    func operationPopIn(active: Bool) -> some View {
        modifier(OperationPopInModifier(active: active))
    }
}

private struct OperationExpandModifier: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .transition(reduceMotion || Motion.isLegacyOS
                        ? .opacity
                        : .asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .top)),
                            removal: .opacity))
            .animation(reduceMotion
                       ? Motion.fade
                       : Motion.expand,
                       value: active)
    }
}

private struct OperationPopInModifier: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .transition(reduceMotion || Motion.isLegacyOS
                        ? .opacity
                        : .asymmetric(
                            insertion: .scale(scale: 0.94, anchor: .bottom)
                                .combined(with: .opacity)
                                .combined(with: .move(edge: .bottom)),
                            removal: .scale(scale: 0.97, anchor: .bottom)
                                .combined(with: .opacity)))
            .animation(reduceMotion
                       ? Motion.fade
                       : Motion.pop,
                       value: active)
    }
}

/// 统一展开箭头：折叠态明确可点，展开时旋转；减弱动态效果时不旋转动画。
struct DisclosureChevron: View {
    let expanded: Bool
    var tint: Color = Palette.toneB
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "chevron.down")
            .font(.caption.weight(.bold))
            .foregroundColor(tint)
            .rotationEffect(.degrees(expanded ? 180 : 0))
            .frame(width: 26, height: 26)
            .background(Circle().fill(tint.opacity(expanded ? 0.20 : 0.12)))
            .overlay(Circle().stroke(tint.opacity(0.32), lineWidth: 1))
            .animation(reduceMotion ? Motion.quickFade
                       : Motion.standard,
                       value: expanded)
            .accessibilityHidden(true)
    }
}

/// 分组吸顶标题：计数与所属操作贴在标题行，滚动时由 LazyVStack pinnedViews 固定。
struct StickySectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var countText: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(title: String,
         subtitle: String? = nil,
         icon: String? = nil,
         countText: String? = nil,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.countText = countText
        self.trailing = trailing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 7) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                if let countText = countText {
                    Text(countText)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                trailing()
            }
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, 10)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.bg.opacity(0.96))
        .overlay(alignment: .bottom) {
            DualToneRule(opacity: 0.28)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct CardEntranceModifier: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(appeared || reduceMotion || Motion.isLegacyOS ? 1 : 0)
            .offset(y: appeared || reduceMotion || Motion.isLegacyOS ? 0 : 14)
            .onAppear {
                guard !appeared else { return }
                if reduceMotion || Motion.isLegacyOS {
                    appeared = true
                } else {
                    withAnimation(Motion.expand
                        .delay(Double(index) * 0.06)) {
                        appeared = true
                    }
                }
            }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if tone == .danger { Haptics.warning() }
            else if filled { Haptics.medium() }
            else { Haptics.light() }
            action()
        } label: {
            HStack(spacing: 6) {
                if showsProgress {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: foreground))
                        .scaleEffect(0.72)
                        .transition(reduceMotion ? .opacity
                                    : .scale(scale: 0.6).combined(with: .opacity))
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
        .animation(reduceMotion ? Motion.quickFade
                   : Motion.standard, value: disabled)
        .animation(reduceMotion ? Motion.quickFade
                   : Motion.standard, value: showsProgress)
        .animation(Motion.fade, value: title)
        .accessibilityLabel(accessibilityLabel ?? title)
        .accessibilityHint(disabled ? "当前不可用" : "")
    }

    private var isNeutral: Bool { tone == .neutral && tint == nil }

    private var baseColor: Color { tint ?? tone.color }

    private var foreground: Color {
        if filled { return Palette.onFill }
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
        Button {
            Haptics.light()
            action()
        } label: {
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
        .animation(Motion.fade, value: disabled)
        .accessibilityLabel(title)
        .accessibilityHint(disabled ? "当前不可用" : "")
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
        .foregroundColor(filled ? Palette.onFill : color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(filled ? color : color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(filled ? 0 : 0.38), lineWidth: 1))
        .animation(Motion.fade, value: text)
        .animation(Motion.fade, value: filled)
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
                    Haptics.success()
                    withAnimation(Motion.press) { copied = true }
                    UIAccessibility.post(notification: .announcement, argument: "已复制\(key)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        withAnimation(Motion.fade) { copied = false }
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .id(copied)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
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
        .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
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
        .padding(Layout.panelPadding)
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
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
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
                .appCardShadow()
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .legacyCardCompositing()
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
        .padding(Layout.screenPadding)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface).appCardShadow())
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
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface).appCardShadow())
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

    /// ScrollView+VStack 版 cardRow：等价 List 行内边距，但不走 List 高度估算（旧 iOS 上 List 变高行回滚时高度重算，表现为往上滑滑不完）。
    func cardStackRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        padding(.top, top)
            .padding(.bottom, bottom)
            .padding(.horizontal, Layout.screenPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

}

// MARK: - Local files

struct LocalFileList: View {
    @EnvironmentObject private var model: AppModel
    let ext: String
    let asTheme: Bool
    /// build62 待确认删除的本机文件（bin 此前无删除入口）。
    @State private var pendingDelete: LocalFile?
    @State private var pendingRename: LocalFile?
    @State private var renameText = ""
    @State private var shareFile: LocalFile?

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
                    Haptics.light()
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
                        HStack(spacing: 6) {
                            Button {
                                Haptics.medium()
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
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityLabel("导入本机文件 \(file.name)，\(FileSizeText.format(file.size))")

                            Menu {
                                Button {
                                    Haptics.medium()
                                    model.importLocalFile(file, asTheme: asTheme)
                                } label: { Label("导入", systemImage: "square.and.arrow.down") }
                                Button {
                                    renameText = (file.name as NSString).deletingPathExtension
                                    pendingRename = file
                                } label: { Label("重命名", systemImage: "pencil") }
                                Button {
                                    shareFile = file
                                } label: { Label("分享 / 导出", systemImage: "square.and.arrow.up") }
                                Button(role: .destructive) {
                                    Haptics.warning()
                                    pendingDelete = file
                                } label: { Label("删除", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(Palette.textSecondary)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .disabled(model.flashing || model.themeBusy)
                            .accessibilityLabel("管理本机文件 \(file.name)")
                        }
                        .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
                        .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                    }
                }
                .confirmationDialog(
                    pendingDelete.map { "删除本机文件「\($0.name)」？删除后无法恢复。" } ?? "",
                    isPresented: Binding(get: { pendingDelete != nil },
                                         set: { if !$0 { pendingDelete = nil } }),
                    titleVisibility: .visible,
                    presenting: pendingDelete
                ) { file in
                    Button("删除", role: .destructive) {
                        pendingDelete = nil
                        model.deleteLocalFile(file)
                    }
                    Button("取消", role: .cancel) { pendingDelete = nil }
                }
                .alert("重命名", isPresented: Binding(get: { pendingRename != nil },
                                                    set: { if !$0 { pendingRename = nil } }),
                       presenting: pendingRename) { file in
                    TextField("文件名（不含扩展名）", text: $renameText)
                    Button("保存") {
                        pendingRename = nil
                        model.renameLocalFile(file, to: renameText)
                    }
                    Button("取消", role: .cancel) { pendingRename = nil }
                } message: { file in
                    Text("扩展名 .\(file.ext) 保持不变。")
                }
                .sheet(item: $shareFile) { file in
                    ShareSheet(items: [file.url])
                }
            }
        }
    }
}

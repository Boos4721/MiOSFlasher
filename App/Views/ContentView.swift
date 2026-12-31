import SwiftUI
import MiOSFlasherCore

enum AppTab: Hashable {
    case flash
    case themes
    case logs

    /// 边缘滑动切换顺序：刷机 → 主题 → 日志。
    var next: AppTab? {
        switch self {
        case .flash: return .themes
        case .themes: return .logs
        case .logs: return nil
        }
    }

    var previous: AppTab? {
        switch self {
        case .flash: return nil
        case .themes: return .flash
        case .logs: return .themes
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw = AppAppearance.system.rawValue
    @State private var selectedTab: AppTab = UIDemo.initialTab
    @State private var showThemePicker = false
    @State private var pendingTab: AppTab?
    /// 启动弹窗（每次启动都弹，确认关闭）：防倒卖声明，新旧版本 IPA 均带。
    @State private var showAntiResaleNotice: Bool = {
        #if DEBUG
        if ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("MIOS_UI_DEMO") }) {
            return false
        }
        #endif
        return true
    }()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func goToTab(_ tab: AppTab) {
        // iOS 17 以下切页不带动画，避免长页面滑动切换时残影闪动（build82）。
        if Motion.isLegacyOS {
            selectedTab = tab
        } else {
            withAnimation(reduceMotion ? Motion.quickFade
                          : Motion.standard) {
                selectedTab = tab
            }
        }
    }

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        GeometryReader { geo in
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                StatusHeaderView(onGoConnect: { goToTab(.flash) })
                DualToneRule(opacity: 0.75)
                TabView(selection: guardedTabSelection) {
                    FlashHomeView()
                        .tag(AppTab.flash)
                        .tabItem { Label("刷机", systemImage: "bolt.horizontal.circle") }
                    ThemeManagerView(showThemePicker: $showThemePicker, onGoConnect: { goToTab(.flash) })
                        .tag(AppTab.themes)
                        .tabItem { Label("主题", systemImage: "paintpalette.fill") }
                    LogScreen()
                        .tag(AppTab.logs)
                        .tabItem { Label("日志", systemImage: "text.alignleft") }
                }
            }
        }
        // 边缘滑动切 tab：只认屏幕左右边缘 28pt 内起手、横向占优的滑动，
        // simultaneous 不抢市场筛选横滑/搜索/模拟器/列表手势；切换仍走
        // 刷机守护确认，刷写中滑动离开同样要确认，不能绕过。
        .simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .local)
                .onEnded { value in
                    handleEdgeSwipe(value, width: geo.size.width)
                }
        )
        }
        .tint(Palette.toneA)
        .preferredColorScheme(appearance.colorScheme)
        .onAppear {
            model.refreshLocalFiles()
            model.refreshLocalThemeFiles()
            UIDemo.applyIfNeeded(to: model)
            #if DEBUG
            SimulatorDebugCapture.shared.runIfRequested()
            TourVideoExportProbe.runIfRequested()
            #endif
            model.autoCheckAppUpdateIfNeeded()
            model.refreshRemoteConfig()
            model.autoRefreshThemeMarket()
        }
        .alert(model.remoteConfig.announcement.title,
               isPresented: Binding(
                   get: { showAntiResaleNotice && model.shouldShowAnnouncement },
                   set: { if !$0 { showAntiResaleNotice = false } })) {
            Button(model.remoteConfig.announcement.buttonTitle) {
                model.markAnnouncementShown()
                showAntiResaleNotice = false
            }
        } message: {
            Text(model.remoteConfig.announcement.message == AntiResaleNotice.body
                 ? AntiResaleNotice.resolved(remote: model.remoteAnnouncement)
                 : model.remoteConfig.announcement.message)
        }
        .alert("提示",
               isPresented: Binding(get: { model.notice != nil },
                                    set: { if !$0 { model.notice = nil } })) {
            Button("好") { model.notice = nil }
        } message: {
            Text(model.notice ?? "")
        }
        .confirmationDialog("刷写/上传正在进行中，确定离开当前页面？",
                            isPresented: Binding(get: { pendingTab != nil },
                                                 set: { if !$0 { pendingTab = nil } }),
                            titleVisibility: .visible) {
            Button("仍然离开") {
                if let target = pendingTab {
                    selectedTab = target
                }
                pendingTab = nil
            }
            Button("留在当前页面", role: .cancel) { pendingTab = nil }
        } message: {
            Text(model.flashGuardBackConfirmation ?? "")
        }
        .onChange(of: selectedTab) { _ in
            Haptics.selection()
        }
        .onChange(of: scenePhase) { phase in
            model.handleScenePhaseChange(isActive: phase == .active, isBackground: phase == .background)
            if phase == .active {
                model.autoRefreshThemeMarket()
            }
        }
        .onOpenURL { url in
            if url.scheme?.lowercased() == ThemeShareLink.scheme {
                model.shareSheetRequest = .scan
                model.handleIncomingThemeLink(url.absoluteString)
                return
            }
            switch url.pathExtension.lowercased() {
            case "ntm": model.pickThemeFile(url: url)
            case "bin": model.pickFirmwareFile(url: url)
            default:
                model.log("[ERR] 不支持的文件类型: \(url.lastPathComponent)")
                model.notice = "这个文件类型不支持：请选择 .bin 固件或 .ntm 主题文件。"
            }
        }
        .fullScreenCover(item: $model.simulatorRequest) { request in
            ThemeSimulatorScreen(request: request, onClose: { model.closeSimulator() })
        }
        .sheet(item: $model.healthCheckRequest) { request in
            ThemeHealthCheckView(request: request)
                .appSheetPresentation()
                .onDisappear { model.closeHealthCheck() }
        }
        .sheet(item: $model.vehicleHealthCheckRequest) { request in
            VehicleHealthCheckView(request: request)
                .appSheetPresentation()
        }
        .sheet(isPresented: $model.showVehicleStatus) {
            VehicleStatusView(onGoConnect: { goToTab(.flash) })
                .appSheetPresentation()
        }
        .sheet(isPresented: $model.showConnectionSelfCheck) {
            ConnectionSelfCheckView()
                .appSheetPresentation()
        }
        .sheet(isPresented: $model.showDataFileManager) {
            DataFileManagerView()
                .appSheetPresentation()
        }
        .sheet(item: $model.tourExportRequest) { request in
            TourVideoExportView(themeName: request.themeName,
                                themeData: request.data,
                                onCancel: { model.closeTourExport() })
                .appSheetPresentation()
        }
        .sheet(item: $model.shareSheetRequest) { mode in
            ThemeShareSheet(mode: mode)
                .appSheetPresentation()
        }
        .sheet(item: $model.appUpdatePrompt) { prompt in
            AppUpdateSheet(prompt: prompt)
                .appSheetPresentation()
        }
        .sheet(isPresented: $model.showHiddenDisFlash) {
            DisFlashView()
        }
    }

    /// 边缘滑动：左边缘向右滑回上一 tab，右边缘向左滑去下一 tab。
    /// 阈值与横向占优保证不误触纵向滚动与横滑控件；目标切换复用守护逻辑。
    private func handleEdgeSwipe(_ value: DragGesture.Value, width: CGFloat) {
        let edge: CGFloat = 28
        let dx = value.translation.width
        let dy = value.translation.height
        guard abs(dx) > 56, abs(dx) > abs(dy) * 2 else { return }
        let target: AppTab?
        if value.startLocation.x <= edge, dx > 0 {
            target = selectedTab.previous
        } else if value.startLocation.x >= width - edge, dx < 0 {
            target = selectedTab.next
        } else {
            target = nil
        }
        guard let target, target != selectedTab else { return }
        if model.isFlashGuardActive {
            pendingTab = target
        } else {
            goToTab(target)
        }
    }

    /// Tab selection that asks for confirmation while a guarded flash/upload runs.
    private var guardedTabSelection: Binding<AppTab> {
        Binding(get: { selectedTab },
                set: { target in
                    if target != selectedTab, model.isFlashGuardActive {
                        pendingTab = target
                    } else {
                        selectedTab = target
                    }
                })
    }
}

// MARK: - Status header

struct StatusHeaderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false
    /// 连接状态展开：默认适度收紧，点按展开详情；车辆/TFT/蓝牙状态变化时自动展开片刻再收起。
    @State private var expanded = false
    @State private var manuallyExpanded = false
    @State private var autoExpandGeneration = 0
    @State private var lastAutoExpandAt: Date?
    @State private var lastManualCollapseAt: Date?
    /// 隐藏 DIS 入口：顶栏版本号 3 秒内连点 7 次，普通用户不可见。
    @State private var versionTapCount = 0
    @State private var versionTapDeadline = Date.distantPast
    var onGoConnect: () -> Void = {}

    private var expandAnimation: Animation {
        reduceMotion ? Motion.fade
            : Motion.expand
    }

    private var isActive: Bool { model.scanning || model.busy }

    private var tone: Color {
        if !model.bluetoothReady && model.identity == nil && !model.scanning && !model.busy {
            return Palette.amber
        }
        return model.statusColor
    }

    private var titleText: String {
        if !model.bluetoothReady && model.identity == nil && !model.scanning && !model.busy {
            return model.statusText == "未连接车辆" ? "蓝牙未就绪" : model.statusText
        }
        return model.statusText
    }

    private var vehicleText: String {
        if let identity = model.identity {
            if let modelName = identity.modelName {
                return "\(identity.serial) · \(modelName)"
            }
            return identity.serial
        }
        if !model.bluetoothReady { return "请先在系统设置中开启蓝牙" }
        if model.scanning { return "正在扫描附近车辆…" }
        return "在「刷机」页扫描并连接车机"
    }

    private var tftText: String {
        guard let raw = model.tftVersionRaw else { return "TFT —" }
        return "TFT \(NinebotVersion.format(raw))"
    }

    private var tftColor: Color {
        guard let raw = model.tftVersionRaw else { return Palette.muted }
        return raw == NinebotVersion.tft215Raw ? Palette.green : Palette.red
    }

    private var tftIcon: String {
        guard let raw = model.tftVersionRaw else { return "cpu" }
        return raw == NinebotVersion.tft215Raw ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 10 : 0) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    accessibleBody
                } else {
                    compactBody
                }
            }
            if expanded {
                Divider()
                    .overlay(Palette.border.opacity(0.7))
                expandedDetail
                    .operationExpand(active: expanded)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.cardShadow,
                        radius: Motion.isLegacyOS ? 2 : (expanded ? 12 : 7),
                        x: 0, y: Motion.isLegacyOS ? 1 : (expanded ? 5 : 3))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .stroke(expanded ? Palette.toneB.opacity(0.38) : Palette.border,
                        lineWidth: 1)
        )
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(Palette.bg)
        .animation(expandAnimation, value: expanded)
        .onChange(of: model.identity?.serial) { serial in
            if serial != nil { autoExpandBriefly() }
        }
        .onChange(of: model.tftVersionRaw) { raw in
            if raw != nil { autoExpandBriefly() }
        }
        .onChange(of: model.bluetoothReady) { ready in
            if ready { autoExpandBriefly() }
        }
    }

    private func registerVersionTap() {
        let now = Date()
        if now > versionTapDeadline { versionTapCount = 0 }
        versionTapDeadline = now.addingTimeInterval(3)
        versionTapCount += 1
        if versionTapCount >= 7 {
            versionTapCount = 0
            Haptics.light()
            model.showHiddenDisFlash = true
        }
    }

    private func toggleExpanded() {
        Haptics.selection()
        autoExpandGeneration += 1
        withAnimation(expandAnimation) {
            expanded.toggle()
            manuallyExpanded = expanded
            if !expanded { lastManualCollapseAt = Date() }
        }
    }

    /// 只在有意义的状态到达时短暂展开：手动展开不自动收，手动收起后
    /// 30 秒内不被自动展开打扰，连续状态变化 8 秒内只展开一次。
    private func autoExpandBriefly() {
        guard !manuallyExpanded else { return }
        let now = Date()
        if let collapsedAt = lastManualCollapseAt,
           now.timeIntervalSince(collapsedAt) < 30 { return }
        if let last = lastAutoExpandAt,
           now.timeIntervalSince(last) < 8 { return }
        lastAutoExpandAt = now
        autoExpandGeneration += 1
        let generation = autoExpandGeneration
        withAnimation(expandAnimation) { expanded = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            guard generation == autoExpandGeneration, !manuallyExpanded else { return }
            withAnimation(expandAnimation) { expanded = false }
        }
    }

    /// 展开详情只补折叠态没有的信息，不重复车辆/TFT/版本，避免展开时高度跳变。
    private var expandedDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: model.identity == nil ? "antenna.radiowaves.left.and.right" : "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(tone)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                Text(detailHint)
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if model.identity == nil {
                    Button {
                        Haptics.light()
                        onGoConnect()
                    } label: {
                        HStack(spacing: 3) {
                            Text("去连接")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(Palette.toneA)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(Capsule().fill(Palette.toneA.opacity(0.14)))
                        .overlay(Capsule().stroke(Palette.toneA.opacity(0.38), lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("前往刷机页连接车辆")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    StatusBadge(text: model.bluetoothReady ? "蓝牙就绪" : "蓝牙未就绪",
                                icon: "dot.radiowaves.left.and.right",
                                color: model.bluetoothReady ? Palette.toneB : Palette.amber)
                    StatusBadge(text: model.tftIP.isEmpty ? "Wi-Fi 未建立" : "Wi-Fi \(model.tftIP)",
                                icon: "wifi",
                                color: model.tftIP.isEmpty ? Palette.textSecondary : Palette.green)
                    StatusBadge(text: "v\(AppModel.appVersion) · \(model.buildLabel)",
                                icon: "app.badge", color: Palette.textSecondary)
                        .contentShape(Rectangle())
                        .highPriorityGesture(TapGesture().onEnded { registerVersionTap() })
                    Text("MIOS Flasher · by Boos4721")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .lineLimit(1)
                }
                .padding(.vertical, 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var detailHint: String {
        if !model.bluetoothReady && model.identity == nil {
            return "蓝牙就绪后，在刷机页扫描并连接车机；主题市场与本机主题离线仍可使用。"
        }
        if model.scanning { return "正在扫描附近车辆，找到后点选即可连接。" }
        if model.busy { return "正在与车辆通信，请保持手机靠近车机。" }
        if model.identity != nil {
            return model.tftIP.isEmpty
                ? "车辆已识别；读取 Wi-Fi 参数后可刷写固件与主题。"
                : "Wi-Fi 通道 \(model.tftIP)，可刷写固件与主题。"
        }
        return "连接后可读取主题目录、一键刷入主题与刷写固件；离线也能逛市场和预览本机主题。"
    }

    private var compactBody: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: toggleExpanded) {
                HStack(alignment: .center, spacing: 10) {
                    statusIcon
                    titleBlock
                    Spacer(minLength: 4)
                    StatusBadge(text: tftText, icon: tftIcon, color: tftColor)
                    DisclosureChevron(expanded: expanded)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起连接状态详情" : "展开连接状态详情")
            .accessibilityValue("\(titleText)，\(vehicleText)，\(tftText)，by Boos4721，v\(AppModel.appVersion) \(model.buildLabel)")
            AppearanceMenuButton()
        }
    }

    private var accessibleBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    statusIcon
                    titleBlock
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                AppearanceMenuButton()
            }
            HStack(spacing: 8) {
                StatusBadge(text: tftText, icon: tftIcon, color: tftColor)
                Spacer(minLength: 4)
                Button(action: toggleExpanded) {
                    HStack(spacing: 4) {
                        Text(expanded ? "收起详情" : "展开详情")
                        DisclosureChevron(expanded: expanded)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(Palette.toneB)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .background(Capsule().fill(Palette.toneB.opacity(0.12)))
                    .overlay(Capsule().stroke(Palette.toneB.opacity(0.32), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(expanded ? "收起连接状态详情" : "展开连接状态详情")
            }
        }
    }

    private var statusIcon: some View {
        ZStack {
            Circle()
                .fill(tone.opacity(0.16))
                .frame(width: 32, height: 32)
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Palette.toneA, Palette.toneB],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
                .frame(width: 32, height: 32)
            Circle()
                .fill(tone)
                .frame(width: 9, height: 9)
                .scaleEffect(pulsing && isActive && !reduceMotion ? 1.45 : 1)
                .opacity(pulsing && isActive && !reduceMotion ? 0.55 : 1)
        }
        .accessibilityHidden(true)
        .onAppear { updatePulse() }
        .onChange(of: isActive) { _ in updatePulse() }
    }

    private func updatePulse() {
        if isActive && !reduceMotion {
            pulsing = false
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        } else {
            withAnimation(Motion.fade) { pulsing = false }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titleText)
                .font(.subheadline.weight(.semibold))
                .animation(Motion.fade, value: titleText)
                .foregroundColor(Palette.text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .truncationMode(.tail)
            Text(vehicleText)
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .truncationMode(.tail)
            // 署名 + 版本号折叠态也可见：次行小字不挤压连接状态，版本号保持完整不截断。
            HStack(spacing: 4) {
                Text("by Boos4721")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("·")
                    .accessibilityHidden(true)
                Text("v\(AppModel.appVersion) · \(model.buildLabel)")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                    // 版本号位于展开按钮内：必须用 highPriorityGesture，
                    // 否则点按被外层 Button(toggleExpanded) 吃掉，隐藏入口失效。
                    .highPriorityGesture(TapGesture().onEnded { registerVersionTap() })
            }
            .font(.caption2)
            .foregroundColor(Palette.muted)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("作者 Boos4721，版本 \(AppModel.appVersion)，\(model.buildLabel)")
        }
    }

}

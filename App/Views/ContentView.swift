import SwiftUI
import MiOSFlasherCore

enum AppTab: Hashable {
    case flash
    case themes
    case logs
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

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                StatusHeaderView(onGoConnect: { selectedTab = .flash })
                DualToneRule(opacity: 0.75)
                TabView(selection: guardedTabSelection) {
                    FlashHomeView()
                        .tag(AppTab.flash)
                        .tabItem { Label("刷机", systemImage: "bolt.horizontal.circle") }
                    ThemeManagerView(showThemePicker: $showThemePicker, onGoConnect: { selectedTab = .flash })
                        .tag(AppTab.themes)
                        .tabItem { Label("主题", systemImage: "paintpalette.fill") }
                    LogScreen()
                        .tag(AppTab.logs)
                        .tabItem { Label("日志", systemImage: "text.alignleft") }
                }
            }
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
        .alert("导入结果",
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
            model.handleScenePhaseChange(isActive: phase == .active)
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
            default: model.log("[ERR] 不支持的文件类型: \(url.lastPathComponent)")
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
            VehicleStatusView(onGoConnect: { selectedTab = .flash })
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
    var onGoConnect: () -> Void = {}

    private var expandAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.18)
            : .spring(response: 0.42, dampingFraction: 0.82)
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
        VStack(alignment: .leading, spacing: expanded ? 9 : 0) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    accessibleBody
                } else {
                    compactBody
                }
            }
            if expanded && !dynamicTypeSize.isAccessibilitySize {
                expandedDetail
                    .operationExpand(active: expanded)
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, 9)
        .background(Palette.bg)
        .animation(expandAnimation, value: expanded)
        .onChange(of: model.identity?.serial) { _ in autoExpandBriefly() }
        .onChange(of: model.tftVersionRaw) { _ in autoExpandBriefly() }
        .onChange(of: model.bluetoothReady) { _ in autoExpandBriefly() }
    }

    private func toggleExpanded() {
        Haptics.selection()
        autoExpandGeneration += 1
        withAnimation(expandAnimation) {
            expanded.toggle()
            manuallyExpanded = expanded
        }
    }

    private func autoExpandBriefly() {
        guard !manuallyExpanded else { return }
        autoExpandGeneration += 1
        let generation = autoExpandGeneration
        withAnimation(expandAnimation) { expanded = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            guard generation == autoExpandGeneration, !manuallyExpanded else { return }
            withAnimation(expandAnimation) { expanded = false }
        }
    }

    /// 展开详情：连接提示、车辆、TFT 与版本完整保留，不因收紧顶栏而丢失。
    private var expandedDetail: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: model.identity == nil ? "antenna.radiowaves.left.and.right" : "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(tone)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(vehicleText)
                        .font(.footnote.weight(.medium))
                        .foregroundColor(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detailHint)
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            HStack(spacing: 6) {
                StatusBadge(text: tftText, icon: tftIcon, color: tftColor)
                StatusBadge(text: "v\(AppModel.appVersion) · \(model.buildLabel)",
                            icon: "app.badge", color: Palette.textSecondary)
                Spacer(minLength: 0)
                Text("MIOS Flasher · by Boos4721")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(LinearGradient(colors: [Palette.toneA.opacity(0.10),
                                              Palette.surface,
                                              Palette.toneB.opacity(0.10)],
                                     startPoint: .leading, endPoint: .trailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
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
                    VStack(alignment: .trailing, spacing: 3) {
                        StatusBadge(text: tftText, icon: tftIcon, color: tftColor)
                        Text("v\(AppModel.appVersion) · \(model.buildLabel)")
                            .font(.caption2)
                            .foregroundColor(Palette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundColor(Palette.textSecondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 24, height: 36)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起连接状态详情" : "展开连接状态详情")
            .accessibilityValue("\(titleText)，\(vehicleText)，\(tftText)")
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
            VStack(alignment: .leading, spacing: 6) {
                StatusBadge(text: tftText, icon: tftIcon, color: tftColor)
                buildLabel
            }
            .accessibilityElement(children: .combine)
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
            withAnimation(.easeOut(duration: 0.2)) { pulsing = false }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titleText)
                .font(.subheadline.weight(.semibold))
                .animation(.easeOut(duration: 0.2), value: titleText)
                .foregroundColor(Palette.text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
            Text(vehicleText)
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buildLabel: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text("v\(AppModel.appVersion) · \(model.buildLabel)")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            (Text("MIOS Flasher · by ").foregroundColor(Palette.muted.opacity(0.85))
             + Text("Boos4721").foregroundColor(Palette.muted.opacity(0.85)))
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

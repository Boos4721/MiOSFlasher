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
        // 截图/演示 harness 不弹，避免挡住自动化截图；Release/Hotspot 每次启动必弹。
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
                StatusHeaderView()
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
            RoadTestCompositeProbe.runIfRequested()
            #endif
            model.autoCheckAppUpdateIfNeeded()
            model.refreshRemoteConfig()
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
            // 热配置正文优先；配置为默认文案时 update.json 公告仍可覆盖。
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
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibleBody
            } else {
                compactBody
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, 10)
        .background(Palette.bg)
    }

    private var compactBody: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                statusIcon
                titleBlock
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    StatusBadge(text: tftText, icon: tftIcon, color: tftColor)
                    buildLabel
                }
                .frame(width: 112, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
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
                .frame(width: 34, height: 34)
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Palette.toneA, Palette.toneB],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
                .frame(width: 34, height: 34)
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

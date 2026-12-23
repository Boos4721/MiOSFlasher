import Foundation
import SwiftUI
import MiOSFlasherCore

/// 仅用于本地截图/预览的展示状态注入（DEBUG 构建，通过环境变量触发）。
/// Release / Hotspot 构建里这些分支会被编译剔除，不影响协议与业务逻辑。
enum UIDemo {
    static var initialTab: AppTab {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        switch env["MIOS_UI_DEMO_TAB"] {
        case "themes": return .themes
        case "logs": return .logs
        default:
            if telemetryDashboardDemo { return .themes }
            let state = env["MIOS_UI_DEMO_STATE"] ?? ""
            if state == "market" { return .themes }
            if state.hasPrefix("update_about") || state.hasPrefix("update_up_to_date")
                || state.hasPrefix("update_settings") || state == "launch_update_prompt" {
                return .logs
            }
            return .flash
        }
        #else
        return .flash
        #endif
    }

    /// 日志页分区：默认「运行日志」，`MIOS_UI_DEMO_LOG_SECTION=about` 或更新类演示状态打开「关于与更新」。
    static var initialLogSection: LogSection {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["MIOS_UI_DEMO_LOG_SECTION"] == "about" { return .about }
        let state = env["MIOS_UI_DEMO_STATE"] ?? ""
        if state.hasPrefix("update_about") || state.hasPrefix("update_up_to_date")
            || state.hasPrefix("update_settings") || state == "launch_update_prompt" {
            return .about
        }
        #endif
        return .logs
    }

    /// 路测数据看板演示：启动即打开遥测页并弹出合成示例的看板详情（仅 DEBUG 截图用）。
    static var telemetryDashboardDemo: Bool {
        #if DEBUG
        let demo = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_TELEMETRY_DEMO"] ?? ""
        return demo.hasPrefix("dashboard") || demo == "export"
        #else
        false
        #endif
    }

    /// 主题市场演示：启动即打开市场页（仅 DEBUG 截图用）。
    static var marketDemoOpen: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] == "market"
        #else
        false
        #endif
    }

    /// 应用更新演示：设置面板展开（仅 DEBUG）。
    static var updateSettingsExpanded: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] == "update_settings"
        #else
        false
        #endif
    }

    /// 演示导出完成页截图演示（"done" / "saved"），仅 DEBUG。
    static var tourExportDemo: String? {
        #if DEBUG
        let value = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_TOUR_STATE"]
        return (value?.isEmpty ?? true) ? nil : value
        #else
        return nil
        #endif
    }

    /// DEBUG-only: show the road-test composite export done state.
    static var roadTestExportDemo: Bool {
        ProcessInfo.processInfo.environment["MIOS_UI_DEMO_ROADTEST_EXPORT"] == "1"
    }

    /// DEBUG-only synthetic composite preview frame for screenshots.
    static func roadTestPreviewImage() -> UIImage? {
        let size = CGSize(width: 1280, height: 720)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            UIColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            // Map panel with grid + track.
            UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: 426, height: 720))
            UIColor.white.withAlphaComponent(0.07).setStroke()
            cg.setLineWidth(1)
            var gx: CGFloat = 0
            while gx <= 426 { cg.move(to: CGPoint(x: gx, y: 0)); cg.addLine(to: CGPoint(x: gx, y: 720)); gx += 36 }
            var gy: CGFloat = 0
            while gy <= 720 { cg.move(to: CGPoint(x: 0, y: gy)); cg.addLine(to: CGPoint(x: 426, y: gy)); gy += 36 }
            cg.strokePath()
            let track = [CGPoint(x: 60, y: 640), CGPoint(x: 120, y: 520), CGPoint(x: 180, y: 430),
                         CGPoint(x: 240, y: 330), CGPoint(x: 300, y: 230), CGPoint(x: 350, y: 130)]
            UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 0.95).setStroke()
            cg.setLineWidth(4); cg.setLineCap(.round); cg.setLineJoin(.round)
            cg.move(to: track[0])
            for pt in track.dropFirst() { cg.addLine(to: pt) }
            cg.strokePath()
            UIColor.white.setFill()
            cg.fillEllipse(in: CGRect(x: 230, y: 320, width: 20, height: 20))
            UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: 233.5, y: 323.5, width: 13, height: 13))
            // Dashboard placeholder.
            UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1).setFill()
            cg.fill(CGRect(x: 426, y: 120, width: 854, height: 480))
            let speed = "42" as NSString
            speed.draw(at: CGPoint(x: 500, y: 260), withAttributes: [
                .font: UIFont.systemFont(ofSize: 180, weight: .bold),
                .foregroundColor: UIColor.white])
            let gear = "D" as NSString
            gear.draw(at: CGPoint(x: 1080, y: 300), withAttributes: [
                .font: UIFont.systemFont(ofSize: 110, weight: .bold),
                .foregroundColor: UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1)])
            // Overlay strip.
            UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 1).setFill()
            cg.fill(CGRect(x: 426, y: 600, width: 854, height: 120))
            ("42 km/h" as NSString).draw(at: CGPoint(x: 448, y: 618), withAttributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.white])
            ("档位 D" as NSString).draw(at: CGPoint(x: 676, y: 626), withAttributes: [
                .font: UIFont.systemFont(ofSize: 30, weight: .semibold),
                .foregroundColor: UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 1)])
            ("电量 86%" as NSString).draw(at: CGPoint(x: 846, y: 626), withAttributes: [
                .font: UIFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: UIColor.white])
        }
    }

    static var initialThemeScrollAnchor: String? {
        #if DEBUG
        if let anchor = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_THEME_ANCHOR"] {
            return anchor.isEmpty ? nil : anchor
        }
        let state = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] ?? ""
        return nil
        #else
        return nil
        #endif
    }

    static var initialFlashScrollAnchor: String? {
        #if DEBUG
        let anchor = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_FLASH_ANCHOR"]
        return (anchor?.isEmpty ?? true) ? nil : anchor
        #else
        return nil
        #endif
    }

    /// 截图演示：`MIOS_UI_DEMO_FIRMWARE_VERSIONS=expanded` 时降级版本列表初始展开（仅 DEBUG）。
    static var firmwareVersionsDemoExpanded: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["MIOS_UI_DEMO_FIRMWARE_VERSIONS"] == "expanded"
        #else
        return false
        #endif
    }

    /// 演示用：自动弹出校验详情（"valid" / "invalid"），仅 DEBUG 生效。
    static var initialValidationDetail: String? {
        #if DEBUG
        let mode = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_VALIDATION_DETAIL"]
        return (mode?.isEmpty ?? true) ? nil : mode
        #else
        return nil
        #endif
    }

    /// 模拟器一键演示视频的截图/演示注入（仅 DEBUG 生效）。
    struct SimulatorTourDemo: Equatable {
        let scene: PreviewTourScene?
        let elapsed: Double
        let pausedByInteraction: Bool
    }

    static var simulatorTourDemo: SimulatorTourDemo? {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard env["MIOS_UI_DEMO_TOUR"] == "1" || env["MIOS_UI_DEMO_TOUR_SCENE"] != nil else { return nil }
        let scene: PreviewTourScene?
        switch env["MIOS_UI_DEMO_TOUR_SCENE"] ?? "" {
        case "boot": scene = .boot
        case "cruise": scene = .cruise
        case "boost": scene = .boost
        case "shift": scene = .shift
        case "reverse": scene = .reverse
        case "charging": scene = .charging
        case "incomingCall": scene = .incomingCall
        case "inCall": scene = .inCall
        case "volumeHUD": scene = .volumeHUD
        case "signals": scene = .signals
        case "navigation": scene = .navigation
        case "settingsPage": scene = .settingsPage
        case "musicPage": scene = .musicPage
        case "batteryPage": scene = .batteryPage
        case "phonePage": scene = .phonePage
        case "nightMode": scene = .nightMode
        case "returnCruise": scene = .returnCruise
        default: scene = nil
        }
        let elapsed = Double(env["MIOS_UI_DEMO_TOUR_ELAPSED"] ?? "") ?? 0
        let paused = env["MIOS_UI_DEMO_TOUR_PAUSED"] == "interact"
        return SimulatorTourDemo(scene: scene, elapsed: elapsed, pausedByInteraction: paused)
        #else
        return nil
        #endif
    }

    /// 体检报告截图演示数据：用简单的色块 PNG 充当缩略帧。
    static var healthCheckDemoReport: HealthCheckReport? {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] == "health_check" else { return nil }
        let pngURL = UIDemo.healthDemoThumbnailURL()
        let dataURL = pngURL.flatMap { try? Data(contentsOf: $0) }.map { "data:image/png;base64," + $0.base64EncodedString() }
        let vectors = HealthMatrixCatalog.loadBundled()
        let findings = [
            HealthCheckFinding(vectorID: "dock_music", vectorTitle: "底栏 · 音乐",
                               issue: .missingModal,
                               detail: "该主题缺少 PROG 4，底栏页面无法显示（模拟器会回退到驾驶舱）。",
                               frameDataURL: dataURL, durationMs: 182),
            HealthCheckFinding(vectorID: "call_long_contact", vectorTitle: "长联系人名",
                               issue: .frameTimeOutlier,
                               detail: "渲染耗时 512 ms，超过阈值 400 ms（仅警告，可能是低端设备或复杂特效）。",
                               frameDataURL: dataURL, durationMs: 512),
            HealthCheckFinding(vectorID: "weather_12", vectorTitle: "天气类型 12",
                               issue: .blankFrame,
                               detail: "画面接近纯色（亮度偏差 0.42 / 颜色占比 0.4%）",
                               frameDataURL: dataURL, durationMs: 96)
        ]
        return HealthCheckReport(total: vectors.count,
                                 passed: vectors.count - Set(findings.map(\.vectorID)).count,
                                 findings: findings,
                                 durationMs: 8420)
        #else
        return nil
        #endif
    }

    #if DEBUG
    private static func healthDemoThumbnailURL() -> URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let url = docs.appendingPathComponent("demo_health_thumb.png")
        if !FileManager.default.fileExists(atPath: url.path) {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 854, height: 480))
            let image = renderer.image { ctx in
                UIColor(red: 0.07, green: 0.06, blue: 0.09, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 854, height: 480))
                UIColor(red: 1.0, green: 0.48, blue: 0.1, alpha: 1).setFill()
                ctx.fill(CGRect(x: 60, y: 190, width: 420, height: 120))
                UIColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1).setFill()
                ctx.fill(CGRect(x: 520, y: 120, width: 260, height: 240))
            }
            try? image.pngData()?.write(to: url)
        }
        return url
    }
    #endif

    /// N2 A/B 对比截图演示（仅 DEBUG）：分隔线拖动中 / 双侧重载同状态。
    struct SimulatorCompareDemo: Equatable {
        let initialFraction: Double?
        let dragging: Bool
    }

    static var simulatorCompareDemo: SimulatorCompareDemo? {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_COMPARE"] {
        case "mid_drag": return SimulatorCompareDemo(initialFraction: 0.42, dragging: true)
        case "boost_night": return SimulatorCompareDemo(initialFraction: 0.5, dragging: false)
        default: return nil
        }
        #else
        return nil
        #endif
    }

    /// 模拟器控制区截图锚点（power / page / driving / music），仅 DEBUG。
    static var simulatorControlsAnchor: String? {
        #if DEBUG
        let value = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_SIM_ANCHOR"]
        return (value?.isEmpty ?? true) ? nil : value
        #else
        return nil
        #endif
    }

    /// 截图演示：打开模拟器时自动应用指定名称/ID 的场景预设（仅 DEBUG）。
    static var simulatorPresetName: String? {
        #if DEBUG
        let value = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_SIM_PRESET"]
        return (value?.isEmpty ?? true) ? nil : value
        #else
        return nil
        #endif
    }

    /// 截图演示：`MIOS_UI_DEMO_BOOT=0` 可跳过主题载入后的自动开机动画（仅 DEBUG）。
    static var simulatorSkipsAutoBoot: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["MIOS_UI_DEMO_BOOT"] == "0"
        #else
        return false
        #endif
    }

    /// N1：模拟器打开时的 EXT281 日夜会话。默认跟随手机本地时间
    /// （19:00–07:00 夜间），DEBUG 可用 MIOS_UI_DEMO_DAYNIGHT=night/day 固定演示。
    static var simulatorDayNightSession: DayNightSession {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        switch env["MIOS_UI_DEMO_DAYNIGHT"] {
        case "night": return DayNightSession(flag: 0, userOverrode: false)
        case "day": return DayNightSession(flag: 1, userOverrode: false)
        default: break
        }
        #endif
        return DayNightSession()
    }

    /// N1: 截图演示状态（night / boost_night）直接指定 EXT281，视作用户已选择，
    /// 避免打开模拟器后被时间默认值覆盖。
    static var simulatorPinsUserDayNight: Bool {
        #if DEBUG
        let state = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_SIM_STATE"]
        return state == "night" || state == "boost_night"
        #else
        return false
        #endif
    }

    /// 模拟器初始状态（截图用），仅 DEBUG 生效。
    static var simulatorInitialState: ThemeSimulatorState {
        var state = ThemeSimulatorState.cockpitDefault
        state.weatherFlag = simulatorDayNightSession.flag
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_SIM_STATE"] {
        case "night":
            state.weatherFlag = 0
            state.weatherType = 12
        case "boost_night":
            state.weatherFlag = 0
            state.weatherType = 12
            state.gear = .x2
            state.speedKmh = 94
        case "call":
            state.incomingCall = true
        case "navi":
            state.naviMode = true
            state.dockPage = .navigation
        case "settings":
            state.dockPage = .settings
        case "settings_theme":
            state.dockPage = .settings
            state.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 3) // 背景风格
        case "settings_nitro":
            state.dockPage = .settings
            state.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 2) // 氮气触发延时
        case "settings_exit":
            state.dockPage = .settings
            state.settings = ThemeSimulatorSettingsState(category: 3, rowInCategory: 5) // 退出设置
        case "gears":
            state.gear = .s
            state.speedKmh = 64
        case "gear_c":
            state.gear = .c
            state.speedKmh = 42
        case "gear_f":
            state.gear = .f
            state.speedKmh = 64
        case "ready_off":
            state.gear = .d
            state.readyOverride = false
            state.speedKmh = 42
        case "ready_on":
            state.gear = .d
            state.readyOverride = true
            state.speedKmh = 42
        case "music":
            state.dockPage = .music
        case "battery":
            state.dockPage = .battery
        case "phone":
            state.dockPage = .phone
            state.callState = 1
            state.incomingCall = true
            state.callContact = PreviewTour.callContact
        case "volume":
            state.volumePercent = 70
            state.volumeTrigger = 3
            state.volumeDirection = 1
        case "tire_alert":
            state.activeNotifications = [.tirePressure]
        case "overheat_alert":
            state.activeNotifications = [.batteryOverheat]
        case "fault_alert":
            state.activeNotifications = [.absFault, .obdFault]
        case "notice_alert":
            state.activeNotifications = [.lowBattery, .maintenance]
        case "msg_page":
            state.activeNotifications = [.tirePressure, .obdFault, .sideStand]
            state.dockPage = .messages
        default:
            break
        }
        #endif
        return state
    }

    @MainActor
    static func applyIfNeeded(to model: AppModel) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["MIOS_UI_DEMO"] == "1" else { return }
        guard !applied else { return }
        applied = true

        if let identity = try? VehicleIdentity(savedKeyOnVehicle: true,
                                                authParameter: [UInt8](repeating: 0, count: 16),
                                                serialBytes: Array("2PDE1234567890".utf8)) {
            model.identity = identity
        }
        model.authenticated = true
        model.bluetoothReady = true
        model.statusText = "已认证连接 (Encryption2 就绪)"
        model.statusColor = Palette.green
        model.tftVersionRaw = NinebotVersion.tft215Raw
        model.disVersionRaw = 0x0105
        model.savedKeyCount = 2
        model.wifiInfo = TftWifiInfo(ssid: "Ninebot-TFT-2A7C", password: "12345678", ip: "192.168.1.1", otaPort: 16868)
        model.tftIP = "192.168.1.1"
        model.tftPort = "16868"
        model.wifiStatus = "Wi-Fi 通道状态: Wi-Fi 通道已就绪: 192.168.1.1:16868 (延迟 24 ms) [可直接刷机]"

        if let catalog = try? MthClient(channel: DemoRpcChannel()).catalog() {
            model.catalog = catalog
        }
        model.themeStage = "主题传输状态: 目录刷新完成 (seq=42, 激活槽位 #0)"
        model.importedThemeName = "cloud_break_01.ntm"
        model.importedThemeData = [UInt8](repeating: 0x4E, count: 424_346)

        model.demoPinsLocalThemeFiles = true
        model.localThemeFilesLoading = false
        if ProcessInfo.processInfo.environment["MIOS_UI_DEMO_LOCAL_FILES"] == "empty" {
            model.localThemeFiles = []
        } else {
            model.localThemeFiles = demoLocalThemeFiles()
        }

        // 演示降级条目从目录派生（首个降级版本），不写死版本号字面量。
        let demoDowngrade = FirmwareCatalog.entries.first(where: { $0.isDowngrade })
        switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] {
        case "selfcheck":
            model.showConnectionSelfCheck = true
        case "datafiles":
            model.dataFileEntries = [
                .init(name: "slot_0", path: "/data/mios/slot_0", size: 0, isDirectory: true),
                .init(name: "slot_1", path: "/data/mios/slot_1", size: 0, isDirectory: true),
                .init(name: "stage.tmp", path: "/data/mios/stage.tmp", size: 912_272, isDirectory: false),
                .init(name: "pure_island-165b.ntm", path: "/data/mios/pure_island-165b.ntm", size: 912_272, isDirectory: false),
                .init(name: "config.json", path: "/data/mios/config.json", size: 1_024, isDirectory: false),
            ]
            model.showDataFileManager = true
        case "firmware_downloading":
            model.firmwareDownloadState = .downloading(tag: demoDowngrade?.tag ?? "",
                                                       route: .ghProxyCom,
                                                       received: 2_600_000,
                                                       total: demoDowngrade?.size ?? 0,
                                                       bytesPerSecond: 1_150_000)
        case "firmware_done":
            model.firmwareDownloadState = .done(tag: demoDowngrade?.tag ?? "")
            model.importedFirmwareName = demoDowngrade?.assetName
            model.firmwareChoice = .custom
        case "firmware_failed":
            model.firmwareDownloadState = .failed(tag: demoDowngrade?.tag ?? "", message: "HTTP 502")
        case "flashing":
            model.flashing = true
            model.flashFailed = false
            model.flashProgress = 0.42
            model.flashStats = "进度: 42% (13653/32506) | 速率: 86 KB/s | 剩余: 29.4 s"
            model.flashStage = "状态: BEGIN 握手成功 (batchAck=8, resume=-1, 共 32506 包)，开始高速传输..."
        case "hotspot_read":
            model.applyDemoHotspot(stage: .parametersRead,
                                   detail: "SSID Ninebot-TFT-2A7C · 即将自动连接热点...")
        case "hotspot_connecting":
            model.applyDemoHotspot(stage: .connecting,
                                   detail: "自动加入热点 Ninebot-TFT-2A7C → 192.168.1.1:16868 ...",
                                   busy: true)
        case "hotspot_verifying":
            model.applyDemoHotspot(stage: .verifying,
                                   detail: "检测到车机 Wi-Fi 地址 192.168.1.7，正在验证 192.168.1.1:16868...",
                                   busy: true)
        case "hotspot_ready":
            model.applyDemoHotspot(stage: .ready,
                                   detail: "已连接热点并验证 192.168.1.1:16868 (延迟 24 ms) · 手机地址 192.168.1.7")
        case "hotspot_fallback":
            model.applyDemoHotspot(stage: .fallback,
                                   detail: "系统未授权热点配置 (entitlement 缺失，code 8)。密码已自动复制；点「打开 Wi-Fi 设置」手动连接 Ninebot-TFT-2A7C，App 将在最多 45 秒内自动检测并继续",
                                   fallbackReason: "系统未授权热点配置 (entitlement 缺失，code 8)",
                                   passwordCopied: true,
                                   manualPolling: true)
        case "hotspot_timeout":
            model.applyDemoHotspot(stage: .failed,
                                   detail: "45 秒内未检测到车机热点（192.168.1.1:16868 不可达）",
                                   fallbackReason: "45 秒内未检测到车机热点（192.168.1.1:16868 不可达）",
                                   timedOut: true)
        case "pipeline_connect":
            model.applyDemoPipeline(stage: .connect,
                                    status: "一键刷机: ① 连接车辆 — 请在设备列表选择车辆并点击「连接」")
        case "pipeline_auth":
            model.applyDemoPipeline(stage: .authenticate,
                                    status: "一键刷机: ② 请在 60 秒内按一下车把按键完成配对...",
                                    completed: [.connect])
        case "pipeline_readwifi":
            model.applyDemoPipeline(stage: .readWifi,
                                    status: "一键刷机: ③ 读取车机 Wi-Fi 参数...",
                                    completed: [.connect, .authenticate])
        case "pipeline_join":
            model.applyDemoPipeline(stage: .joinHotspot,
                                    status: "一键刷机: ④ 已读取参数，正在自动连接热点 Ninebot-TFT-2A7C ...",
                                    completed: [.connect, .authenticate, .readWifi])
        case "pipeline_validate":
            model.applyDemoPipeline(stage: .validateFirmware,
                                    status: "一键刷机: ⑤ 校验固件包...",
                                    completed: [.connect, .authenticate, .readWifi, .joinHotspot])
        case "pipeline_confirm":
            let target = FlashPipelineTarget(serial: "2PDE1234567890",
                                             ip: "192.168.1.1",
                                             port: 16868,
                                             firmwareLabel: AppModel.bundledAssetsManifest?.firmwareLoadedLabel ?? "米系 mios-tft",
                                             firmwareVersion: "2.5.15",
                                             tftVersionRaw: NinebotVersion.tft215Raw)
            model.applyDemoPipeline(stage: .confirm,
                                    status: "一键刷机: ⑥ 刷前确认 — 请核对 SN / IP / 固件版本后点击「确认开始刷机」",
                                    completed: [.connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware],
                                    awaitingConfirmation: true,
                                    confirmationTarget: target)
        case "pipeline_flash":
            model.applyDemoPipeline(stage: .flash,
                                    status: "一键刷机: ⑦ 正在刷写固件...",
                                    completed: [.connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware, .confirm],
                                    confirmed: true)
            model.flashing = true
            model.flashFailed = false
            model.flashProgress = 0.42
            model.flashStats = "进度: 42% (13653/32506) | 速率: 86 KB/s | 剩余: 29.4 s"
            model.flashStage = "状态: BEGIN 握手成功 (batchAck=8, resume=-1, 共 32506 包)，开始高速传输..."
        case "pipeline_cooldown":
            model.applyDemoPipeline(stage: .cooldown,
                                    status: "一键刷机: ⑧ 刷写完成，等待仪表重启校验（冷却剩余 37 秒）...",
                                    completed: [.connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware, .confirm, .flash],
                                    confirmed: true,
                                    cooldownRemaining: 37)
        case "pipeline_reconnect":
            model.applyDemoPipeline(stage: .reconnectVerify,
                                    status: "一键刷机: ⑨ 仪表重启中，正在扫描并自动重连蓝牙以核对 TFT 版本...",
                                    completed: [.connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware, .confirm, .flash, .cooldown],
                                    confirmed: true)
        case "pipeline_done":
            model.applyDemoPipeline(stage: nil,
                                    status: "一键刷机完成：刷后核对通过：TFT 版本仍为 2.5.15 (0x025F)",
                                    completed: Set(FlashPipelineStage.allCases),
                                    finished: true)
        case "pipeline_failed":
            let failure = FlashPipelineFailure(stage: .flash,
                                               reason: "刷写失败: TCP 连接车机 192.168.1.1:16868 超时",
                                               retryStage: .validateFirmware)
            model.applyDemoPipeline(stage: .flash,
                                    status: "一键刷机失败 [刷写固件]: 刷写失败: TCP 连接车机 192.168.1.1:16868 超时",
                                    completed: [.connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware, .confirm],
                                    failure: failure,
                                    confirmed: true)
            model.flashing = false
            model.flashFailed = true
            model.flashProgress = 0
            model.flashStats = "进度: 失败 | 速率: - | 剩余: -"
            model.flashStage = "状态: 刷机失败 - TCP 连接车机 192.168.1.1:16868 超时"
        case "flash_failed":
            model.flashing = false
            model.flashFailed = true
            model.flashProgress = 0
            model.flashStats = "进度: 失败 | 速率: - | 剩余: -"
            model.flashStage = "状态: 刷机失败 - TCP 连接车机 192.168.1.1:16868 超时"
        case "theme_failed":
            model.themeFailed = true
            model.themeProgress = 0
            model.themeBusy = false
            model.themeStage = "一键启用失败[上传]: 连接车机 192.168.1.1:16869 失败（UDP/TCP 均无响应）。若刚刷完固件，请先在卡片 2 重新读取 Wi-Fi 参数并测试连通。"
        case "theme_uploading":
            model.themeFailed = false
            model.themeBusy = true
            model.themeProgress = 0.52
            model.themeStage = "车机分配槽位 #3，开始上传..."
        case "theme_done":
            model.themeFailed = false
            model.themeBusy = false
            model.themeProgress = 1
            model.themeStage = "一键启用成功: EVA 战术蜂窝 -> 槽位 #3"
        case "flashguard_active":
            model.flashing = true
            model.flashFailed = false
            model.flashProgress = 0.31
            model.flashStats = "进度: 31% (10077/32506) | 速率: 84 KB/s | 剩余: 33.1 s"
            model.flashStage = "状态: 开始高速传输..."
            model.applyDemoFlashGuard("active")
        case "flashguard_lowbattery":
            model.flashing = true
            model.flashFailed = false
            model.flashProgress = 0.48
            model.flashStats = "进度: 48% (15603/32506) | 速率: 86 KB/s | 剩余: 25.1 s"
            model.flashStage = "状态: 开始高速传输..."
            model.applyDemoFlashGuard("lowbattery")
        case "flashguard_background":
            model.themeBusy = true
            model.themeFailed = false
            model.themeProgress = 0.42
            model.themeStage = "已上传 420 KB / 988 KB"
            model.applyDemoFlashGuard("background")
        case "flashguard_resumed_active":
            model.flashing = true
            model.flashFailed = false
            model.flashProgress = 0.55
            model.flashStats = "进度: 55% (17878/32506) | 速率: 82 KB/s | 剩余: 22.4 s"
            model.flashStage = "状态: 断线重连后按断点续传继续..."
            model.applyDemoFlashGuard("resumed_active")
        case "flashguard_resumed_failed":
            model.themeFailed = true
            model.themeBusy = false
            model.themeProgress = 0
            model.themeStage = "主题上传失败: TCP 连接车机 192.168.1.1:16868 超时"
            model.applyDemoFlashGuard("resumed_failed")
        case "input_inject":
            if let theme = AppModel.availableBuiltinThemes.first,
               let url = AppModel.effectiveBuiltinThemeURL(for: theme),
               let data = try? Data(contentsOf: url) {
                model.simulatorRequest = ThemeSimulatorRequest(themeName: theme.title,
                                                               data: data,
                                                               failureMessage: nil)
            }
        case "gesture_hint":
            if let theme = AppModel.availableBuiltinThemes.first,
               let url = AppModel.effectiveBuiltinThemeURL(for: theme),
               let data = try? Data(contentsOf: url) {
                model.simulatorRequest = ThemeSimulatorRequest(themeName: theme.title,
                                                               data: data,
                                                               failureMessage: nil)
            }
        case "tour_export":
            if let theme = AppModel.availableBuiltinThemes.first,
               let url = AppModel.effectiveBuiltinThemeURL(for: theme),
               let data = try? Data(contentsOf: url) {
                model.tourExportRequest = TourExportRequest(themeName: theme.title, data: data)
            }
        case "theme_share", "theme_share_upload", "theme_share_progress",
             "theme_share_qr", "theme_share_paste", "theme_share_paste_form", "theme_share_history":
            guard let asset = demoShareAsset(model) else { break }
            model.resetShareUploadState()
            model.shareDemoConfig = nil
            model.shareSheetRequest = .share(asset)
            switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] ?? "" {
            case "theme_share_progress":
                let demoURL = URL(string: "https://files.catbox.moe/eva-549f2597.ntm")!
                model.shareUploadAssetID = asset.id
                model.shareUploading = true
                model.shareUploadStates = [
                    .catbox: .failure("catbox 服务异常（HTTP 503），已自动切换下一线路"),
                    .filebin: .uploading(0.58),
                    .uguu: .pending
                ]
                model.log("[UI Demo] 分享上传进度演示: \(demoURL.absoluteString)")
            case "theme_share_qr":
                model.shareDemoConfig = ShareSheetDemoConfig(scrollToQR: true)
                let url = URL(string: "https://files.catbox.moe/eva-\(String(asset.sha256.prefix(8))).ntm")!
                let entry = ShareHistoryEntry.make(themeName: asset.themeName, route: .catbox,
                                                   url: url, sha256: asset.sha256)
                model.shareUploadAssetID = asset.id
                model.shareUploadStates = [.catbox: .success(url)]
                model.shareUploadResult = ShareUploadOutcome(assetID: asset.id,
                                                             themeName: asset.themeName,
                                                             fileName: asset.fileName,
                                                             size: asset.size,
                                                             sha256: asset.sha256,
                                                             route: .catbox,
                                                             url: url,
                                                             altLinks: [(.filebin, URL(string: "https://filebin.net/miosflasher-demo/eva-549f2597.ntm")!)],
                                                             historyEntry: entry)
            case "theme_share_paste":
                model.shareDemoConfig = ShareSheetDemoConfig(tab: "粘贴直链",
                                                             pasteURL: "https://example.com/themes/eva_system01.ntm",
                                                             pasteSHA: asset.sha256,
                                                             pasteName: asset.themeName,
                                                             autoGeneratePaste: true,
                                                             showHistoryQR: false,
                                                             scrollToQR: true)
            case "theme_share_paste_form":
                model.shareDemoConfig = ShareSheetDemoConfig(tab: "粘贴直链",
                                                             pasteURL: "https://example.com/themes/eva_system01.ntm",
                                                             pasteSHA: asset.sha256,
                                                             pasteName: asset.themeName,
                                                             autoGeneratePaste: false,
                                                             showHistoryQR: false,
                                                             scrollToQR: false)
            case "theme_share_history":
                let now = Date()
                let entries: [ShareHistoryEntry] = [
                    ShareHistoryEntry.make(themeName: asset.themeName, route: .catbox,
                                           url: URL(string: "https://files.catbox.moe/eva-\(String(asset.sha256.prefix(8))).ntm")!,
                                           sha256: asset.sha256, at: now),
                    ShareHistoryEntry.make(themeName: "KTM 赛道·大数字", route: .filebin,
                                           url: URL(string: "https://litter.catbox.moe/ktm123.ntm")!,
                                           sha256: String(repeating: "b", count: 64), at: now.addingTimeInterval(-3600)),
                    ShareHistoryEntry.make(themeName: "BMW iDrive 8", route: nil,
                                           url: URL(string: "https://example.com/themes/bmw_id8.ntm")!,
                                           sha256: String(repeating: "c", count: 64), at: now.addingTimeInterval(-7200))
                ]
                model.shareHistory = entries
                model.shareDemoConfig = ShareSheetDemoConfig(tab: "最近分享", showHistoryQR: false)
            default:
                break
            }
        case "theme_share_scan":
            model.shareSheetRequest = .scan
        case "theme_share_sha_mismatch":
            model.shareIncomingName = "EVA 战术蜂窝"
            model.sharePreview = nil
            model.shareDownloading = false
            model.shareError = ThemeShareDownloadError.sha256Mismatch(expected: String(repeating: "a", count: 64),
                                                                      actual: String(repeating: "b", count: 64)).message
            model.shareSheetRequest = .scan
        case "theme_share_preview":
            let data = AppModel.availableBuiltinThemes.first
                .flatMap { AppModel.effectiveBuiltinThemeURL(for: $0) }
                .flatMap { try? Data(contentsOf: $0) }
            if let data = data,
               let url = URL(string: "https://example.com/eva_system01.ntm"),
               let preview = try? ThemeShareImportPolicy.evaluate(sourceURL: url,
                                                                  fileName: "eva_system01.ntm",
                                                                  data: [UInt8](data)).get() {
                model.sharePreview = preview
                model.sharePreviewData = data
            }
            model.shareSheetRequest = .scan
        case "telemetry":
            model.refreshTelemetryRecordings()
            model.showTelemetryCenter = true
        case "replay":
            model.refreshTelemetryRecordings()
            if let recording = model.telemetryRecordings.first(where: { $0.isSynthetic }),
               let theme = AppModel.availableBuiltinThemes.first,
               let url = AppModel.effectiveBuiltinThemeURL(for: theme),
               let data = try? Data(contentsOf: url) {
                model.simulatorRequest = ThemeSimulatorRequest(themeName: theme.title,
                                                               data: data,
                                                               failureMessage: nil,
                                                               autoPlayTour: false,
                                                               replayRecording: recording,
                                                               liveCoPilot: false,
                                                               themeFileURL: url)
            }
        case "copilot":
            if let theme = AppModel.availableBuiltinThemes.first,
               let url = AppModel.effectiveBuiltinThemeURL(for: theme),
               let data = try? Data(contentsOf: url) {
                model.simulatorRequest = ThemeSimulatorRequest(themeName: theme.title,
                                                               data: data,
                                                               failureMessage: nil,
                                                               autoPlayTour: false,
                                                               replayRecording: nil,
                                                               liveCoPilot: true,
                                                               themeFileURL: url)
            }
        case "health_check":
            model.healthCheckRequest = ThemeHealthCheckRequest(themeName: "EVA 战术蜂窝",
                                                               data: nil,
                                                               failureMessage: nil)
        case "update_available", "update_force", "update_route", "update_downloading",
             "update_up_to_date", "update_about", "update_settings", "launch_update_prompt":
            model.applyDemoAppUpdate(ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] ?? "")
        case "preflash_green":
            model.applyDemoVehicleHealthCheck("green")
        case "preflash_yellow":
            model.applyDemoVehicleHealthCheck("yellow")
        case "preflash_red":
            model.applyDemoVehicleHealthCheck("red")
        case "vehicle_status":
            model.applyDemoVehicleStatus()
        case "devices":
            model.rememberedVehicleSerial = "2PDE1234567890"
            model.autoConnectRememberedVehicle = false
            model.devices = [
                DiscoveredDevice(id: UUID(), name: "2PDE1234567890", rssi: -48),
                DiscoveredDevice(id: UUID(), name: "23DG0000000001", rssi: -67),
                DiscoveredDevice(id: UUID(), name: "Ninebot-S2", rssi: -74),
            ]
        default:
            break
        }
        model.log("[UI Demo] 已注入展示数据（仅 DEBUG 构建）")

        if let sim = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_OPEN_SIMULATOR"], !sim.isEmpty {
            let autoPlayTour = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_TOUR"] == "1"
            switch sim {
            case "bmw": model.openSimulator(builtinTheme: .bmw, autoPlayTour: autoPlayTour)
            case "ktm": model.openSimulator(builtinTheme: .ktm, autoPlayTour: autoPlayTour)
            case "local": if let entry = model.localThemeFiles.first {
                model.openSimulator(file: entry, autoPlayTour: autoPlayTour)
            }
            default:
                if sim.hasPrefix("doc:"),
                   let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let name = String(sim.dropFirst("doc:".count))
                    let url = docs.appendingPathComponent(name)
                    if let data = try? Data(contentsOf: url) {
                        model.simulatorRequest = ThemeSimulatorRequest(themeName: name,
                                                                       data: data,
                                                                       failureMessage: nil,
                                                                       autoPlayTour: autoPlayTour)
                    } else {
                        model.openSimulator(builtinTheme: .eva, autoPlayTour: autoPlayTour)
                    }
                } else {
                    model.openSimulator(builtinTheme: .eva, autoPlayTour: autoPlayTour)
                }
            }
        }

        if let compareDemo = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_COMPARE"], !compareDemo.isEmpty {
            let themes = AppModel.availableBuiltinThemes
            let themeA = themes.first ?? .eva
            let themeB = themes.first(where: { $0 != themeA }) ?? .bmw
            let dataA = AppModel.effectiveBuiltinThemeURL(for: themeA).flatMap { try? Data(contentsOf: $0) }
            let dataB = AppModel.effectiveBuiltinThemeURL(for: themeB).flatMap { try? Data(contentsOf: $0) }
            model.simulatorRequest = ThemeSimulatorRequest(
                themeName: themeA.title,
                data: dataA,
                failureMessage: dataA == nil ? "内置主题缺失" : nil,
                autoPlayTour: false,
                replayRecording: nil,
                liveCoPilot: false,
                themeFileURL: nil,
                compareTheme: ThemeComparePayload(name: themeB.title,
                                                  data: dataB,
                                                  failureMessage: dataB == nil ? "内置主题缺失" : nil))
            model.log("[UI Demo] A/B 对比演示: \(themeA.title) vs \(themeB.title) (\(compareDemo))")
        }
        #endif
    }

    #if DEBUG
    @MainActor private static var applied = false

    @MainActor private static func demoShareAsset(_ model: AppModel) -> ThemeShareAsset? {
        guard let theme = AppModel.availableBuiltinThemes.first,
              let url = AppModel.effectiveBuiltinThemeURL(for: theme),
              let data = try? Data(contentsOf: url) else { return nil }
        return model.makeShareAsset(themeName: theme.title,
                                    fileName: "\(theme.rawValue).ntm",
                                    slug: theme.rawValue,
                                    data: data)
    }

    private static func demoLocalThemeFiles() -> [ThemeFileEntry] {
        let now = Date()
        let eva = ThemeFileEntry(
            path: "/demo/Documents/eva_system01.ntm",
            fileName: "eva_system01.ntm",
            size: 439_936,
            modifiedAt: now.addingTimeInterval(-600),
            validation: .valid(ThemePackageInfo(title: "EVA 战术蜂窝",
                                                slug: "eva_system01",
                                                size: 439_936,
                                                fullCrc32: 0x6963_D93A,
                                                flags: NtmFlags(0x15FF))))
        let ktm = ThemeFileEntry(
            path: "/demo/Documents/ktm_track_big.ntm",
            fileName: "ktm_track_big.ntm",
            size: 495_280,
            modifiedAt: now.addingTimeInterval(-18_000),
            validation: .valid(ThemePackageInfo(title: "KTM 赛道 · 大数字",
                                                slug: "ktm_track_big",
                                                size: 495_280,
                                                fullCrc32: 0xDADD_07BA,
                                                flags: NtmFlags(0x1FF))))
        let broken = ThemeFileEntry(
            path: "/demo/Documents/cloud_break_01.ntm",
            fileName: "cloud_break_01.ntm",
            size: 2_048,
            modifiedAt: now.addingTimeInterval(-86_400),
            validation: .invalid(reason: "校验失败: 魔数不匹配 (非 NTM1 主题包)"))
        let bmw = ThemeFileEntry(
            path: "/demo/Documents/bmw_id8.ntm",
            fileName: "bmw_id8.ntm",
            size: 961_528,
            modifiedAt: now.addingTimeInterval(-172_800),
            validation: .valid(ThemePackageInfo(title: "BMW iDrive 8",
                                                slug: "bmw_id8",
                                                size: 961_528,
                                                fullCrc32: 0x098A_8788,
                                                flags: NtmFlags(0xCC88_87FF))))
        return [eva, ktm, broken, bmw]
    }
    #endif
}

#if DEBUG
/// 通过公开的 RpcChannel 协议构造一个只响应 HELLO/LIST 的内存通道，
/// 让模拟器截图能展示真实 `MthClient.Catalog` 形状的主题列表。
private final class DemoRpcChannel: RpcChannel {
    let label = "Demo TCP 16869"
    let transport: RpcTransportKind = .tcp

    private struct Seed {
        let slot: Int
        let size: Int
        let crc: UInt32
        let slug: String
        let title: String
    }

    private let activeSlot = 0
    private let catalogSeq: UInt32 = 42
    private let maxThemeBytes = 1_048_576
    private let seeds: [Seed] = [
        Seed(slot: 0, size: 473_620, crc: 0x1A2B_3C4D, slug: "eva_system01", title: "EVA 战术蜂窝"),
        Seed(slot: 1, size: 495_280, crc: 0x2B3C_4D5E, slug: "ktm_track_big", title: "KTM 赛道·大数字"),
        Seed(slot: 2, size: 961_528, crc: 0x3C4D_5E6F, slug: "bmw_id8", title: "BMW iDrive 8"),
        Seed(slot: 3, size: 424_346, crc: 0x4D5E_6F70, slug: "cloud_break_01", title: "苍穹·凌霄 2.0"),
        Seed(slot: 4, size: 861_696, crc: 0x5E6F_7081, slug: "track_race_light_cn", title: "TRACK RACE LIGHT CN"),
        Seed(slot: 5, size: 964_096, crc: 0x6F70_8192, slug: "crimson_glitch", title: "Crimson Glitch 红环故障")
    ]

    private func header(op: UInt8, slot: Int, reqId: UInt32, offset: Int, length: Int, crc: UInt32, body: [UInt8]) -> [UInt8] {
        var out = LE.u32(Int(MthClient.magic))
        out.append(1)
        out.append(op | 0x80)
        out.append(UInt8(slot & 0xFF))
        out.append(0)
        out.append(contentsOf: LE.u32(Int(reqId)))
        out.append(contentsOf: LE.u32(offset))
        out.append(contentsOf: LE.u32(length))
        out.append(contentsOf: LE.u32(Int(crc)))
        out.append(contentsOf: body)
        return out
    }

    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        guard packet.count >= 24 else {
            throw NinebotError.transport("demo packet too short")
        }
        let op = packet[5]
        let reqId = packet.u32le(at: 8)
        guard let parsed = MthClient.Op(rawValue: op) else {
            throw NinebotError.transport("demo channel unknown op \(op)")
        }
        switch parsed {
        case .hello:
            return header(op: op, slot: 0, reqId: reqId, offset: maxThemeBytes, length: 1, crc: 0, body: [])
        case .list:
            var body = [UInt8](repeating: 0, count: 512)
            for seed in seeds {
                let base = seed.slot * 64
                body[base] = 1
                body[base + 1] = 0
                let sizeBytes = LE.u32(seed.size)
                for i in 0..<4 { body[base + 4 + i] = sizeBytes[i] }
                let crcBytes = LE.u32(Int(seed.crc))
                for i in 0..<4 { body[base + 8 + i] = crcBytes[i] }
                let slugBytes = Array(seed.slug.utf8.prefix(19))
                for (i, byte) in slugBytes.enumerated() { body[base + 12 + i] = byte }
                let titleBytes = Array(seed.title.utf8.prefix(31))
                for (i, byte) in titleBytes.enumerated() { body[base + 32 + i] = byte }
            }
            var out = header(op: op, slot: 0, reqId: reqId, offset: 0, length: 512, crc: catalogSeq, body: body)
            out[6] = UInt8(activeSlot & 0xFF)
            return out
        default:
            throw NinebotError.transport("demo channel 不支持的操作: \(op)")
        }
    }

    func exchange(_ packet: [UInt8], timeout: TimeInterval, expectingOp: UInt8, reqId: UInt32) throws -> [UInt8] {
        try exchange(packet, timeout: timeout)
    }

    func close() {}
}
#endif

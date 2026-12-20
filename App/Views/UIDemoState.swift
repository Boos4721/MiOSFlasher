import Foundation
import SwiftUI
import MiOSFlasherCore

/// 仅用于本地截图/预览的展示状态注入（DEBUG 构建，通过环境变量触发）。
/// Release / Hotspot 构建里这些分支会被编译剔除，不影响协议与业务逻辑。
enum UIDemo {
    static var initialTab: AppTab {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_TAB"] {
        case "themes": return .themes
        case "logs": return .logs
        default: return .flash
        }
        #else
        return .flash
        #endif
    }

    static var initialThemeScrollAnchor: String? {
        #if DEBUG
        let anchor = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_THEME_ANCHOR"]
        return (anchor?.isEmpty ?? true) ? nil : anchor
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

    /// 演示用：自动弹出校验详情（"valid" / "invalid"），仅 DEBUG 生效。
    static var initialValidationDetail: String? {
        #if DEBUG
        let mode = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_VALIDATION_DETAIL"]
        return (mode?.isEmpty ?? true) ? nil : mode
        #else
        return nil
        #endif
    }

    /// 模拟器初始状态（截图用），仅 DEBUG 生效。
    static var simulatorInitialState: ThemeSimulatorState {
        var state = ThemeSimulatorState.cockpitDefault
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_SIM_STATE"] {
        case "night":
            state.weatherFlag = 0
            state.weatherType = 12
        case "call":
            state.incomingCall = true
        case "navi":
            state.naviMode = true
        case "volume":
            state.volumePercent = 70
            state.volumeTrigger = 3
            state.volumeDirection = 1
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

        switch ProcessInfo.processInfo.environment["MIOS_UI_DEMO_STATE"] {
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
        case "flash_failed":
            model.flashing = false
            model.flashFailed = true
            model.flashProgress = 0
            model.flashStats = "进度: 失败 | 速率: - | 剩余: -"
            model.flashStage = "状态: 刷机失败 - TCP 连接车机 192.168.1.1:16868 超时"
        case "theme_failed":
            model.themeFailed = true
            model.themeStage = "主题查询失败: 连接车机 192.168.1.1:16869 失败（UDP/TCP 均无响应）。若刚刷完固件，请先在卡片 2 重新读取 Wi-Fi 参数并测试连通。"
        default:
            break
        }
        model.log("[UI Demo] 已注入展示数据（仅 DEBUG 构建）")

        if let sim = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_OPEN_SIMULATOR"], !sim.isEmpty {
            switch sim {
            case "bmw": model.openSimulator(builtinTheme: .bmw)
            case "ktm": model.openSimulator(builtinTheme: .ktm)
            case "local": if let entry = model.localThemeFiles.first { model.openSimulator(file: entry) }
            default: model.openSimulator(builtinTheme: .eva)
            }
        }
        #endif
    }

    #if DEBUG
    @MainActor private static var applied = false

    private static func demoLocalThemeFiles() -> [ThemeFileEntry] {
        let now = Date()
        let eva = ThemeFileEntry(
            path: "/demo/Documents/eva_system01.ntm",
            fileName: "eva_system01.ntm",
            size: 440_768,
            modifiedAt: now.addingTimeInterval(-600),
            validation: .valid(ThemePackageInfo(title: "EVA 战术蜂窝",
                                                slug: "eva_system01",
                                                size: 440_768,
                                                fullCrc32: 0x0BEB_8964,
                                                flags: NtmFlags(0x15FF))))
        let ktm = ThemeFileEntry(
            path: "/demo/Documents/ktm_track_big.ntm",
            fileName: "ktm_track_big.ntm",
            size: 482_000,
            modifiedAt: now.addingTimeInterval(-18_000),
            validation: .valid(ThemePackageInfo(title: "KTM 赛道 · 大数字",
                                                slug: "ktm_track_big",
                                                size: 482_000,
                                                fullCrc32: 0x1227_00B0,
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
            size: 950_664,
            modifiedAt: now.addingTimeInterval(-172_800),
            validation: .valid(ThemePackageInfo(title: "BMW iDrive 8",
                                                slug: "bmw_id8",
                                                size: 950_664,
                                                fullCrc32: 0xD1DD_E60E,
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
        Seed(slot: 0, size: 440_768, crc: 0x1A2B_3C4D, slug: "eva_system01", title: "EVA 战术蜂窝"),
        Seed(slot: 1, size: 482_000, crc: 0x2B3C_4D5E, slug: "ktm_track_big", title: "KTM 赛道·大数字"),
        Seed(slot: 2, size: 950_664, crc: 0x3C4D_5E6F, slug: "bmw_id8", title: "BMW iDrive 8"),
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

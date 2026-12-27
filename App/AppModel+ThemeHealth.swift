import Foundation
import SwiftUI
import CoreBluetooth
import MiOSFlasherCore

/// 主题体检入口与版本横幅等 helpers（自 AppModel.swift 纯移动拆分，行为不变）。
@MainActor
extension AppModel {
    // MARK: - Theme health check (F5)

    /// 一键体检内置主题（只读，永不修改/刷写/启用）。
    func runHealthCheck(builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            healthCheckRequest = ThemeHealthCheckRequest(themeName: theme.title,
                                                         data: nil,
                                                         failureMessage: "内置 \(theme.title) 主题缺失，无法体检。")
            return
        }
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            self.healthCheckRequest = ThemeHealthCheckRequest(themeName: theme.title,
                                                              data: data,
                                                              failureMessage: data == nil ? "无法读取内置主题文件。" : nil)
        }
    }

    /// 一键体检本机 .ntm（Documents / 监听文件夹）。
    func runHealthCheck(file entry: ThemeFileEntry) {
        let url = entry.url
        let name = entry.displayName
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            self.healthCheckRequest = ThemeHealthCheckRequest(themeName: name,
                                                              data: data,
                                                              failureMessage: data == nil ? "无法读取主题文件。" : nil)
        }
    }

    func closeHealthCheck() {
        healthCheckRequest = nil
    }

    // MARK: - helpers

    var versionBanner: (text: String, color: Color) {
        guard let raw = tftVersionRaw else {
            return ("TFT 版本核验: 未读到版本寄存器（请在车机「关于本车」确认 TFT 为 2.5.15）", Palette.amber)
        }
        if raw == NinebotVersion.tft215Raw {
            return ("TFT 版本核验: \(NinebotVersion.format(raw)) (0x025F) [已匹配 2.5.15，可安全刷入完整 4 分区 A/B 包]", Palette.green)
        }
        return ("警告: 检测到 TFT 版本 \(NinebotVersion.format(raw))，非 2.5.15！请先在官方 App 升级后再刷入！", Palette.red)
    }

    static func hex4(_ value: Int) -> String {
        let text = String(value & 0xFFFF, radix: 16, uppercase: true)
        return String(repeating: "0", count: Swift.max(0, 4 - text.count)) + text
    }

    static func describe(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "已开启"
        case .poweredOff: return "未开启"
        case .unauthorized: return "未授权"
        case .unsupported: return "不支持"
        case .resetting: return "重置中"
        default: return "未知"
        }
    }
}

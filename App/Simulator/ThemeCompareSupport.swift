import Foundation
import MiOSFlasherCore

/// 对比主题 B 的载荷，随模拟器请求一起打开（A 为模拟器主主题）。
struct ThemeComparePayload: Equatable {
    let name: String
    let data: Data?
    let failureMessage: String?
}

/// 可作为 A/B 对比一侧的主题来源：内置主题或本机 .ntm 文件。
enum ThemeCompareSource: Equatable, Sendable {
    case builtin(BuiltinTheme)
    case file(ThemeFileEntry)

    var key: String {
        switch self {
        case .builtin(let theme): return "builtin:\(theme.rawValue)"
        case .file(let entry): return "file:\(entry.path)"
        }
    }

    var displayName: String {
        switch self {
        case .builtin(let theme): return theme.title
        case .file(let entry): return entry.displayName
        }
    }

    var subtitle: String {
        switch self {
        case .builtin(let theme):
            return "内置主题 · \(theme.rawValue).ntm"
        case .file(let entry):
            return "本机文件 · \(entry.fileName) · \(FileSizeText.format(entry.size))"
        }
    }
}

struct ThemeCompareOption: Identifiable, Equatable {
    let source: ThemeCompareSource

    var id: String { source.key }
    var title: String { source.displayName }
    var subtitle: String { source.subtitle }
}

struct ThemeCompareLoaded: Sendable {
    let name: String
    let data: Data?
    let failure: String?
}

private struct ThemeComparePair: Sendable {
    let a: ThemeCompareLoaded
    let b: ThemeCompareLoaded
}

/// 离线读取对比主题字节（内置资源或本机 .ntm），不触碰车辆/网络。
enum ThemeCompareLoader {
    static func load(_ source: ThemeCompareSource) -> ThemeCompareLoaded {
        switch source {
        case .builtin(let theme):
            guard let url = AppModel.bundledURL(theme.rawValue, "ntm") else {
                return ThemeCompareLoaded(name: theme.title, data: nil,
                                          failure: "内置 \(theme.title) 主题缺失，无法对比。")
            }
            do {
                return ThemeCompareLoaded(name: theme.title, data: try Data(contentsOf: url), failure: nil)
            } catch {
                return ThemeCompareLoaded(name: theme.title, data: nil,
                                          failure: "无法读取内置主题: \(error.localizedDescription)")
            }
        case .file(let entry):
            do {
                return ThemeCompareLoaded(name: entry.displayName, data: try Data(contentsOf: entry.url), failure: nil)
            } catch {
                return ThemeCompareLoaded(name: entry.displayName, data: nil,
                                          failure: "无法读取主题文件: \(error.localizedDescription)")
            }
        }
    }
}

@MainActor
extension AppModel {
    /// 可选对比主题列表：全部内置主题 + 校验通过的本机 .ntm 文件。
    func themeCompareOptions(excludingKey: String? = nil) -> [ThemeCompareOption] {
        var options: [ThemeCompareOption] = []
        for theme in AppModel.availableBuiltinThemes {
            let source = ThemeCompareSource.builtin(theme)
            if source.key == excludingKey { continue }
            options.append(ThemeCompareOption(source: source))
        }
        for entry in localThemeFiles where entry.isValid {
            let source = ThemeCompareSource.file(entry)
            if source.key == excludingKey { continue }
            options.append(ThemeCompareOption(source: source))
        }
        return options
    }

    /// 打开 A/B 对比模拟器：A 在左、B 在右，同一遥测锁定步进。
    func openCompareSimulator(themeA: ThemeCompareSource, themeB: ThemeCompareSource) {
        log("打开 A/B 对比模拟器: A=\(themeA.displayName) · B=\(themeB.displayName)")
        Task {
            let pair = await Task.detached(priority: .userInitiated) {
                ThemeComparePair(a: ThemeCompareLoader.load(themeA), b: ThemeCompareLoader.load(themeB))
            }.value
            self.openSimulatorPath = nil
            self.simulatorReload = nil
            self.simulatorRequest = ThemeSimulatorRequest(
                themeName: pair.a.name,
                data: pair.a.data,
                failureMessage: pair.a.data == nil ? (pair.a.failure ?? "无法读取主题 A。") : nil,
                autoPlayTour: false,
                replayRecording: nil,
                liveCoPilot: false,
                themeFileURL: nil,
                compareTheme: ThemeComparePayload(name: pair.b.name,
                                                  data: pair.b.data,
                                                  failureMessage: pair.b.data == nil
                                                    ? (pair.b.failure ?? "无法读取主题 B。") : nil)
            )
        }
    }
}

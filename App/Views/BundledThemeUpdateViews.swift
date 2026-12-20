import SwiftUI
import MiOSFlasherCore

/// build35 内置主题自动更新 UI：
/// - `BundledThemeUpdateSheet`：启动/手动检查发现主题更新后的提示（立即更新 / 稍后 / 忽略此版本），
///   下载中显示进度与线路，完成后显示校验结果；
/// - `BundledThemeUpdateCard`：日志页「关于与更新」里靠近应用更新卡片的主题更新入口（手动检查主题更新）。
struct BundledThemeUpdateSheet: View {
    @EnvironmentObject private var model: AppModel
    let prompt: BundledThemeUpdatePromptRequest

    private var state: BundledThemeUpdateState {
        model.bundledThemeUpdateState(forName: prompt.entry.name)
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch state {
                    case .downloading(let manifest, let route, let progress):
                        progressView(manifest: manifest, route: route, progress: progress, verifying: false)
                    case .verifying(let manifest, let route, let progress):
                        progressView(manifest: manifest, route: route, progress: progress, verifying: true)
                    case .updated(_, let record):
                        updatedView(record: record)
                    case .failed(let message):
                        failedView(message: message)
                    default:
                        promptView
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 16)
            }
        }
        .interactiveDismissDisabled(state.isDownloading)
        .onDisappear {
            if model.bundledThemeUpdatePrompt?.id == prompt.id {
                model.dismissBundledThemeUpdatePrompt(ignore: false)
            }
        }
    }

    private var promptView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("主题更新可用")
                        .font(.headline)
                        .foregroundColor(Palette.text)
                    Text("\(prompt.entry.title) · v\(prompt.manifest.version)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                }
                Spacer(minLength: 0)
                Button {
                    model.dismissBundledThemeUpdatePrompt(ignore: false)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(Palette.textSecondary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("稍后")
            }
            InsetPanel(tint: Palette.green) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(prompt.currentIsUpdated ? "当前已更新" : "当前内置")
                                .font(.caption2)
                                .foregroundColor(Palette.textSecondary)
                            Text(currentVersionText)
                                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                .foregroundColor(Palette.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Palette.muted)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("最新版本")
                                .font(.caption2)
                                .foregroundColor(Palette.green)
                            Text("v\(prompt.manifest.version)")
                                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                .foregroundColor(Palette.green)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    KeyValueRow(key: "主题", value: "\(prompt.entry.title) (\(prompt.entry.name).ntm)")
                    KeyValueRow(key: "大小", value: FileSizeText.format(prompt.manifest.size))
                    KeyValueRow(key: "新 SHA-256", value: prompt.manifest.sha256, copyable: true)
                    KeyValueRow(key: "CRC32", value: prompt.manifest.crc32)
                    KeyValueRow(key: "校验", value: "下载后强制校验大小 + SHA-256 + CRC32 + NTM 包结构，不匹配硬拒绝")
                }
            }
            .accessibilityIdentifier("theme-update-prompt-card")
            MessageBanner(tone: .info,
                          message: "更新通过 App 下载线路拉取，校验通过后保存在沙盒 BundledThemeUpdates/\(prompt.entry.name).ntm；内置副本保留为回退，主题卡、模拟器、一键启用与上传会优先使用已更新版本。",
                          title: "内置主题自动更新")
            AppButton(title: "立即更新", icon: "arrow.down.circle.fill", tone: .accent, filled: true) {
                model.startBundledThemeUpdate(entry: prompt.entry, manifest: prompt.manifest)
            }
            AppButton(title: "稍后", icon: "clock", tone: .neutral) {
                model.dismissBundledThemeUpdatePrompt(ignore: false)
            }
            AppButton(title: "忽略此版本", icon: "eye.slash", tone: .neutral) {
                model.dismissBundledThemeUpdatePrompt(ignore: true)
            }
        }
        .accessibilityIdentifier("theme-update-prompt")
    }

    private var currentVersionText: String {
        if let version = prompt.currentVersion {
            return "\(prompt.currentIsUpdated ? "已更新" : "内置") v\(version)"
        }
        return prompt.currentIsUpdated ? "已更新" : "内置"
    }

    private func progressView(manifest: BundledThemeManifest,
                              route: AppDownloadRoute,
                              progress: AppDownloadProgress?,
                              verifying: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verifying ? "正在校验主题更新" : "正在更新主题")
                .font(.headline)
                .foregroundColor(Palette.text)
            Text("\(prompt.entry.title) · v\(manifest.version)")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(Palette.textSecondary)
            InsetPanel(tint: Palette.green) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: Palette.green))
                            .scaleEffect(0.8)
                        Text(verifying ? "下载完成，正在校验 SHA-256 / CRC32 / NTM 包结构…" : "正在下载 · 线路 \(route.title)")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Spacer(minLength: 0)
                        if let fraction = progress?.fraction {
                            Text("\(Int((fraction * 100).rounded()))%")
                                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                .foregroundColor(Palette.green)
                        }
                    }
                    if verifying {
                        ProgressView(value: 1.0)
                            .tint(Palette.green)
                    } else if let fraction = progress?.fraction {
                        ProgressView(value: fraction)
                            .tint(Palette.green)
                            .accessibilityLabel("主题更新下载进度")
                            .accessibilityValue("\(Int((fraction * 100).rounded()))%")
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .tint(Palette.green)
                    }
                    Text(progressText(progress, total: manifest.size))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                    Text("线路：\(route.title)" + (route.isProxy ? "（代理加速 raw.githubusercontent.com）" : "（直连 GitHub）"))
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }
            }
            .accessibilityIdentifier("theme-update-progress")
        }
    }

    private func updatedView(record: BundledThemeStoredRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("主题已更新")
                .font(.headline)
                .foregroundColor(Palette.text)
            MessageBanner(tone: .success,
                          message: "已通过大小、SHA-256、CRC32 与 NTM 包结构校验，并保存到沙盒 BundledThemeUpdates。",
                          title: "\(prompt.entry.title) 已更新至 v\(record.version)")
            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    KeyValueRow(key: "文件", value: "\(record.name).ntm")
                    KeyValueRow(key: "位置", value: "沙盒 BundledThemeUpdates")
                    KeyValueRow(key: "大小", value: FileSizeText.format(record.size))
                    KeyValueRow(key: "SHA-256", value: record.sha256, copyable: true)
                    KeyValueRow(key: "CRC32", value: record.crc32)
                }
            }
            .accessibilityIdentifier("theme-update-finished")
            AppButton(title: "完成", icon: "checkmark", tone: .accent, filled: true) {
                model.dismissBundledThemeUpdatePrompt(ignore: false)
            }
        }
    }

    private func failedView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("主题更新失败")
                .font(.headline)
                .foregroundColor(Palette.text)
            MessageBanner(tone: .error,
                          message: message,
                          title: "更新失败",
                          guidance: "不匹配的主题包已硬拒绝、不会写入沙盒；可重试或切换下载线路。")
            AppButton(title: "重试更新", icon: "arrow.clockwise", tone: .accent, filled: true) {
                model.startBundledThemeUpdate(entry: prompt.entry, manifest: prompt.manifest)
            }
            AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                model.dismissBundledThemeUpdatePrompt(ignore: false)
            }
        }
        .accessibilityIdentifier("theme-update-failed")
    }

    private func progressText(_ progress: AppDownloadProgress?, total: Int) -> String {
        guard let progress else { return "0 B / \(FileSizeText.format(total))" }
        return "\(FileSizeText.format(progress.received)) / \(FileSizeText.format(progress.total ?? total))"
    }
}

// MARK: - Settings / about card (日志页「关于与更新」)

struct BundledThemeUpdateCard: View {
    @EnvironmentObject private var model: AppModel

    private var entries: [BundledThemeCatalogEntry] { AppModel.updatableBundledThemes }

    var body: some View {
        SectionCard(step: "主题",
                    icon: "paintbrush.fill",
                    title: "内置主题更新",
                    subtitle: "当前 v\(AppModel.appVersion) · build \(AppModel.appBuild) · 每次启动自动检查",
                    tint: Palette.toneA) {
            if entries.isEmpty {
                Text("当前构建没有可自动更新的内置主题。")
                    .font(.footnote)
                    .foregroundColor(Palette.textSecondary)
            } else {
                ForEach(entries) { entry in
                    themeRow(entry)
                }
            }
            AdaptiveActionRow {
                AppButton(title: model.bundledThemeUpdateChecking ? "检查中…" : "检查主题更新",
                          icon: "arrow.clockwise",
                          tone: .accent,
                          filled: true,
                          disabled: model.bundledThemeUpdateChecking,
                          showsProgress: model.bundledThemeUpdateChecking,
                          accessibilityLabel: "检查主题更新") {
                    model.checkBundledThemeUpdatesManually()
                }
            }
            Text("与「应用更新」共用自动检查开关（关闭后应用与内置主题都不再自动检查）；每次启动自动检查，失败静默不弹窗。忽略版本按主题分别记录，新版本发布后重新提示。下载后强制校验大小、SHA-256、CRC32 与 NTM 包结构，更新保存在沙盒 BundledThemeUpdates，内置副本保留为回退。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("theme-update-card")
    }

    @ViewBuilder
    private func themeRow(_ entry: BundledThemeCatalogEntry) -> some View {
        let state = model.bundledThemeUpdateState(forName: entry.name)
        InsetPanel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.bundledThemeVersionLabel(for: entry) ?? entry.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .accessibilityIdentifier("theme-update-card-version-\(entry.name)")
                    Spacer(minLength: 0)
                    switch state {
                    case .checking:
                        StatusBadge(text: "检查中", icon: "arrow.clockwise", color: Palette.toneB)
                    case .available:
                        StatusBadge(text: "更新可用", icon: "arrow.down.circle.fill", color: Palette.green, filled: true)
                    case .upToDate:
                        StatusBadge(text: "已是最新", icon: "checkmark.circle.fill", color: Palette.green)
                    case .downloading, .verifying:
                        StatusBadge(text: "更新中", icon: "arrow.down.circle", color: Palette.toneB)
                    case .updated:
                        StatusBadge(text: "已更新", icon: "checkmark.circle.fill", color: Palette.green)
                    case .failed, .checkFailed:
                        StatusBadge(text: "失败", icon: "exclamationmark.triangle.fill", color: Palette.red)
                    case .idle:
                        StatusBadge(text: "未检查", icon: "questionmark.circle", color: Palette.muted)
                    }
                }
                Text(entry.title + " · \(entry.name).ntm")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
                Text(state.message)
                    .font(.caption2)
                    .foregroundColor(tone(for: state))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("theme-update-card-status-\(entry.name)")
                if case .downloading(let manifest, let route, let progress) = state {
                    downloadProgress(manifest: manifest, route: route, progress: progress)
                } else if case .verifying(let manifest, let route, let progress) = state {
                    downloadProgress(manifest: manifest, route: route, progress: progress)
                }
                if case .available(let manifest) = state {
                    AppButton(title: "立即更新 v\(manifest.version)",
                              icon: "arrow.down.circle.fill",
                              tone: .secondary,
                              compact: true,
                              accessibilityLabel: "立即更新 \(entry.title) 主题到 v\(manifest.version)") {
                        model.startBundledThemeUpdate(entry: entry, manifest: manifest)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func downloadProgress(manifest: BundledThemeManifest,
                                  route: AppDownloadRoute,
                                  progress: AppDownloadProgress?) -> some View {
        if let fraction = progress?.fraction {
            ProgressView(value: fraction)
                .tint(Palette.green)
        } else {
            ProgressView()
                .progressViewStyle(.linear)
                .tint(Palette.green)
        }
        Text("v\(manifest.version) · 线路 \(route.title)" + (progress.map { " · \(FileSizeText.format($0.received)) / \(FileSizeText.format($0.total ?? manifest.size))" } ?? ""))
            .font(.system(.caption2, design: .monospaced))
            .foregroundColor(Palette.textSecondary)
    }

    private func tone(for state: BundledThemeUpdateState) -> Color {
        switch state {
        case .failed, .checkFailed: return Palette.red
        case .available, .updated: return Palette.green
        case .upToDate: return Palette.textSecondary
        default: return Palette.textSecondary
        }
    }
}

private extension AppModel {
    func bundledThemeVersionLabel(for entry: BundledThemeCatalogEntry) -> String? {
        if let theme = BuiltinTheme(rawValue: entry.name) {
            return bundledThemeVersionLabel(for: theme)
        }
        if let record = bundledThemeUpdatedRecords[entry.name] {
            return "已更新 v\(record.version)"
        }
        if let version = AppModel.bundledThemeVersion(forName: entry.name) {
            return "内置 v\(version)"
        }
        return nil
    }
}

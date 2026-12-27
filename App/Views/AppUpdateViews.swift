import SwiftUI
import UIKit
import MiOSFlasherCore

/// build31 应用内更新检查 UI：- `AppUpdatePromptView`：发现新版本提示（下载更新 / 稍后 / 忽略此版本；强制更新不可关闭，只能下载或打开 Release 页）- `AppUpdateDo…
struct AppUpdateSheet: View {
    @EnvironmentObject private var model: AppModel
    let prompt: AppUpdatePromptRequest

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.appUpdateDownload.isOpen {
                        AppUpdateDownloadView(info: prompt.info, forced: prompt.forced)
                    } else {
                        AppUpdatePromptView(info: prompt.info, forced: prompt.forced, automatic: prompt.automatic)
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 16)
            }
        }
        .interactiveDismissDisabled(prompt.forced)
        .onDisappear {
            if model.appUpdatePrompt?.id == prompt.id {
                model.dismissAppUpdatePrompt(ignore: false)
            }
        }
    }
}

// MARK: - Update available prompt

struct AppUpdatePromptView: View {
    @EnvironmentObject private var model: AppModel
    let info: AppUpdateInfo
    let forced: Bool
    var automatic: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if automatic {
                StatusBadge(text: "启动自动检查", icon: "arrow.clockwise", color: Palette.toneB)
                    .accessibilityIdentifier("update-launch-badge")
            }
            versionCard
            if !info.notesSummary.isEmpty {
                notesCard
            }
            if forced {
                MessageBanner(tone: .warning,
                              message: "当前版本 v\(AppModel.appVersion) build \(AppModel.appBuild) 低于最低版本 \(info.minimumVersionDisplay)，必须更新后才能继续使用。",
                              title: "强制更新",
                              guidance: "此弹窗不可关闭。请下载更新并签名安装，或打开 Release 页下载；更新到最低版本后弹窗自动消失。")
            }
            actionButtons
            Text("下载的是 adhoc-hotspot IPA（未签名 / 仅 ad-hoc 签名），App 无法自动安装；下载后需用你自己的证书签名安装。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier(forced ? "update-prompt-force" : "update-prompt-optional")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(forced ? "需要更新" : "发现新版本")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("MiOSFlasher \(info.versionName) · build \(info.versionCode)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
            }
            Spacer(minLength: 0)
            if !forced {
                Button {
                    model.dismissAppUpdatePrompt(ignore: false)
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
        }
    }

    private var versionCard: some View {
        InsetPanel(tint: forced ? Palette.amber : Palette.toneA) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusBadge(text: "当前 v\(AppModel.appVersion) · build \(AppModel.appBuild)",
                                icon: "iphone", color: Palette.muted)
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.muted)
                    StatusBadge(text: "最新 build \(info.versionCode)",
                                icon: "arrow.up.circle.fill",
                                color: forced ? Palette.amber : Palette.green)
                }
                if forced {
                    Text("强制更新 · 最低版本 \(info.minimumVersionDisplay)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.amber)
                }
                KeyValueRow(key: "版本标签", value: info.tag)
                if let size = info.assetSize {
                    KeyValueRow(key: "安装包", value: "\(info.assetName) · \(FileSizeText.format(size))")
                } else {
                    KeyValueRow(key: "安装包", value: info.assetName)
                }
                KeyValueRow(key: "校验", value: validationSummary)
            }
        }
        .accessibilityIdentifier("update-version-card")
    }

    private var validationSummary: String {
        switch info.digestSource {
        case .manifest: return "update.json 清单提供 SHA-256（强制校验）"
        case .api: return "GitHub API 提供 SHA-256 digest"
        case .none: return "清单与 API 均未提供摘要，下载后需二次确认「无法校验完整性」"
        }
    }

    private var notesCard: some View {
        InsetPanel {
            VStack(alignment: .leading, spacing: 6) {
                Text("更新内容")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Text(info.notesSummary)
                    .font(.footnote)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .accessibilityIdentifier("update-notes-card")
    }

    private var actionButtons: some View {
        VStack(spacing: 8) {
            AppButton(title: "下载更新", icon: "arrow.down.circle.fill", tone: .accent, filled: true) {
                model.openAppUpdateDownloadView()
            }
            if forced {
                AppButton(title: "打开 Release 页下载", icon: "safari", tone: .secondary) {
                    UIApplication.shared.open(info.releasePageURL ?? AppUpdateEndpoint.releasePageURL(tag: info.tag))
                }
            } else {
                AppButton(title: "稍后", icon: "clock", tone: .neutral) {
                    model.dismissAppUpdatePrompt(ignore: false)
                }
            }
            if !forced {
                AppButton(title: "忽略此版本", icon: "eye.slash", tone: .neutral) {
                    model.dismissAppUpdatePrompt(ignore: true)
                }
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - Download view (route picker + progress + result)

struct AppUpdateDownloadView: View {
    @EnvironmentObject private var model: AppModel
    let info: AppUpdateInfo
    let forced: Bool
    @State private var sharing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch model.appUpdateDownload {
            case .ready:
                routeSection
                AppButton(title: "开始下载", icon: "arrow.down.circle.fill", tone: .accent, filled: true) {
                    model.startAppUpdateDownload(info: info)
                }
            case .downloading(let route, let progress), .verifying(let route, let progress):
                if case .verifying = model.appUpdateDownload {
                    verifyingSection(route: route, progress: progress)
                } else {
                    progressSection(route: route, progress: progress)
                }
                AppButton(title: "取消下载", icon: "stop.circle", tone: .danger) {
                    model.cancelAppUpdateDownload()
                }
            case .unverified(let fileURL, let sha256, let route):
                unverifiedSection(fileURL: fileURL, sha256: sha256, route: route)
            case .finished(let fileURL, let sha256, let verified, let route):
                finishedSection(fileURL: fileURL, sha256: sha256, verified: verified, route: route)
            case .failed(let message):
                MessageBanner(tone: .error, message: message, title: "下载失败",
                              guidance: "可切换其他线路后重试；如全部线路失败请检查网络。")
                routeSection
                AppButton(title: "重试下载", icon: "arrow.clockwise", tone: .accent, filled: true) {
                    model.startAppUpdateDownload(info: info)
                }
            case .cancelled:
                MessageBanner(tone: .info, message: "下载已取消，未保存任何文件。")
                routeSection
                AppButton(title: "重新下载", icon: "arrow.clockwise", tone: .accent, filled: true) {
                    model.startAppUpdateDownload(info: info)
                }
            case .idle:
                AppButton(title: "开始下载", icon: "arrow.down.circle.fill", tone: .accent, filled: true) {
                    model.startAppUpdateDownload(info: info)
                }
            }
            if !model.appUpdateDownload.isActive {
                AppButton(title: "返回", icon: "chevron.left", tone: .neutral) {
                    model.clearAppUpdateDownload()
                }
            }
            Text("IPA 未签名（adhoc-hotspot 变体仅带 Hotspot entitlement 的 ad-hoc 签名），iOS 不允许 App 自动安装。下载并校验后请用 Sideloadly / AltStore / SideStore / TrollStore 自行签名安装。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $sharing) {
            if case .finished(let fileURL, _, _, _) = model.appUpdateDownload {
                ShareSheet(items: [fileURL])
            }
        }
        .accessibilityIdentifier("update-download-view")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("下载更新 · \(info.displayVersion)")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text(info.assetName)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if !model.appUpdateDownload.isActive && !forced {
                Button {
                    model.dismissAppUpdatePrompt(ignore: false)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(Palette.textSecondary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("关闭")
            }
        }
    }

    private var routeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("下载线路")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            ForEach(AppDownloadRoute.allCases) { route in
                AppUpdateRouteRow(route: route,
                                  selected: model.appUpdateRoute == route,
                                  disabled: model.appUpdateDownload.isActive) {
                    model.setAppUpdateRoute(route)
                }
            }
            Text("首选 \(model.appUpdateRoute.title)；失败时自动按顺序尝试其余线路兜底。")
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("update-route-picker")
    }

    private func progressSection(route: AppDownloadRoute, progress: AppDownloadProgress?) -> some View {
        InsetPanel(tint: Palette.toneB) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                        .scaleEffect(0.8)
                    Text("正在下载 · 线路 \(route.title)")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer(minLength: 0)
                    if let fraction = progress?.fraction {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(.system(.footnote, design: .monospaced).weight(.semibold))
                            .foregroundColor(Palette.toneB)
                    }
                }
                if let progress {
                    if let fraction = progress.fraction {
                        ProgressView(value: fraction)
                            .animation(Motion.standard, value: fraction)
                            .tint(Palette.toneB)
                            .accessibilityLabel("下载进度")
                            .accessibilityValue("\(Int((fraction * 100).rounded()))%")
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .tint(Palette.toneB)
                    }
                    Text(progressText(progress))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(Palette.toneB)
                }
                Text("线路：\(route.title)" + (route.isProxy ? "（代理加速 github.com）" : "（直连 GitHub）"))
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
            }
        }
        .accessibilityIdentifier("update-download-progress")
    }

    private func verifyingSection(route: AppDownloadRoute, progress: AppDownloadProgress?) -> some View {
        InsetPanel(tint: Palette.green) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.green))
                        .scaleEffect(0.8)
                    Text("下载完成，正在校验 SHA-256…")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                }
                ProgressView(value: 1.0)
                    .tint(Palette.green)
                Text("线路：\(route.title)" + (progress.map { " · \(FileSizeText.format($0.received))" } ?? ""))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
            }
        }
        .accessibilityIdentifier("update-download-verifying")
    }

    private func unverifiedSection(fileURL: URL, sha256: String, route: AppDownloadRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: .warning,
                          message: "发布 update.json 清单与 GitHub API 均未提供 SHA-256 摘要，无法校验完整性。请二次确认是否保留该文件；建议切换线路重试或自行核对哈希。",
                          title: "无法校验完整性",
                          guidance: "未确认前不会提供分享入口；选择「删除文件」会立即移除未校验安装包。")
            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    KeyValueRow(key: "文件", value: fileURL.lastPathComponent)
                    KeyValueRow(key: "线路", value: route.title)
                    KeyValueRow(key: "实际 SHA-256", value: sha256, copyable: true)
                }
            }
            .accessibilityIdentifier("update-download-unverified")
            AppButton(title: "仍然保留（自行承担风险）", icon: "checkmark.shield", tone: .accent, filled: true) {
                model.confirmUnverifiedAppUpdate()
            }
            AppButton(title: "删除未校验文件", icon: "trash", tone: .danger) {
                model.discardUnverifiedAppUpdate()
            }
            routeSection
            AppButton(title: "切换线路重试下载", icon: "arrow.clockwise", tone: .secondary) {
                model.startAppUpdateDownload(info: info)
            }
        }
        .accessibilityIdentifier("update-unverified-confirmation")
    }

    private func finishedSection(fileURL: URL, sha256: String, verified: Bool, route: AppDownloadRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: verified ? .success : .warning,
                          message: verified
                              ? "已与发布 SHA-256 比对一致，文件已保存到 Documents/Updates。"
                              : "用户已确认保留未校验完整性的文件，已计算并记录实际 SHA-256，请自行核对。",
                          title: verified ? "SHA-256 校验通过" : "已确认保留（无法校验完整性）",
                          guidance: "iOS 不能自动安装 IPA；请点「分享」或用「文件」App 自签安装。")
            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    KeyValueRow(key: "文件", value: fileURL.lastPathComponent)
                    KeyValueRow(key: "位置", value: "Documents/Updates", copyable: false)
                    KeyValueRow(key: "线路", value: route.title)
                    KeyValueRow(key: "SHA-256", value: sha256, copyable: true)
                }
            }
            .accessibilityIdentifier("update-download-finished")
            AppButton(title: "分享 / 导出 IPA", icon: "square.and.arrow.up", tone: .accent, filled: true) {
                sharing = true
            }
            Text("也可以在「文件」App → 我的 iPhone → MIOS Flasher → Updates 里找到这份 IPA。用 Sideloadly / AltStore / SideStore / TrollStore 自签安装；免费 Apple ID 签名 7 天过期。")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func progressText(_ progress: AppDownloadProgress) -> String {
        let received = FileSizeText.format(progress.received)
        if let total = progress.total {
            return "\(received) / \(FileSizeText.format(total))"
        }
        return received
    }
}

struct AppUpdateRouteRow: View {
    let route: AppDownloadRoute
    let selected: Bool
    let disabled: Bool
    let action: () -> Void

    private var subtitle: String {
        switch route {
        case .github: return "直连 GitHub，无需代理（可能较慢或被限速）"
        case .ghProxyCom: return "默认线路 · 代理加速 github.com"
        case .githubTbap: return "代理线路 · 备用 github.com 加速"
        case .ghm: return "代理线路 · 备用 github.com 加速"
        case .ghProxyCDN: return "代理线路 · CDN 加速 github.com"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.subheadline)
                    .foregroundColor(selected ? Palette.toneA : Palette.muted)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(route.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        if route == .default {
                            StatusBadge(text: "默认", color: Palette.toneA)
                        }
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Layout.panelPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
        .accessibilityLabel("\(route.title)，\(subtitle)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// MARK: - Settings / about card (日志页)

struct AppUpdateCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var showSettings = UIDemo.updateSettingsExpanded

    private var info: AppUpdateInfo? { model.appUpdateState.info }

    private var tone: BannerTone {
        switch model.appUpdateState {
        case .upToDate: return .success
        case .available(_, let forced): return forced ? .warning : .info
        case .cached: return .warning
        case .failed: return .error
        case .idle, .checking: return .info
        }
    }

    private var isUpToDate: Bool {
        if case .upToDate = model.appUpdateState { return true }
        return false
    }

    var body: some View {
        SectionCard(step: "关于",
                    icon: "arrow.down.circle",
                    title: "应用更新",
                    subtitle: "当前 v\(AppModel.appVersion) · build \(AppModel.appBuild) · 检查 GitHub Releases",
                    tint: Palette.toneB) {
            statusRow
            AdaptiveActionRow {
                AppButton(title: model.appUpdateState.isChecking ? "检查中…" : "检查更新",
                          icon: "arrow.clockwise", tone: .accent, filled: true,
                          disabled: model.appUpdateState.isChecking,
                          showsProgress: model.appUpdateState.isChecking,
                          accessibilityLabel: "检查更新") {
                    Task { await model.checkForAppUpdate(manual: true) }
                }
                if let info, !isUpToDate {
                    AppButton(title: model.appUpdateState.isChecking ? "查看更新" : "查看更新",
                              icon: "arrow.up.circle", tone: .secondary,
                              disabled: model.appUpdateState.isChecking) {
                        model.presentAppUpdateFromSettings(info: info)
                    }
                }
            }
            InsetPanel {
                Toggle(isOn: autoCheckBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动检查更新")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text(autoCheckSummary)
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.toneA)
                .accessibilityLabel("自动检查更新")
            }
            Button {
                withAnimation(Motion.standard) { showSettings.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("下载线路与检查来源")
                        .font(.footnote.weight(.semibold))
                    Spacer(minLength: 4)
                    Text(model.appUpdateRoute.title)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                    Text(showSettings ? "收起" : "展开")
                        .font(.caption2.weight(.semibold))
                    DisclosureChevron(expanded: showSettings)
                }
                .foregroundColor(Palette.toneB)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("下载线路与检查来源，当前 \(model.appUpdateRoute.title)")
            if showSettings {
                settingsPanel
                    .operationExpand(active: showSettings)
            }
        }
        .accessibilityIdentifier("update-settings-card")
    }

    private var autoCheckSummary: String {
        let base = "默认开启，每次启动自动检查应用与内置主题更新"
        guard let last = model.appUpdateLastCheckAt else { return base + " · 尚未检查" }
        return base + " · 上次 " + Self.dateText(last)
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("下载线路")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            VStack(spacing: 6) {
                ForEach(AppDownloadRoute.allCases) { route in
                    AppUpdateRouteRow(route: route,
                                      selected: model.appUpdateRoute == route,
                                      disabled: false) {
                        model.setAppUpdateRoute(route)
                    }
                }
            }
            Text("下载失败时自动按顺序切换其余线路兜底。检查来源：优先通过下载线路获取 release 的 update.json 清单（强制 SHA-256 校验）→ GitHub Releases API 直连/代理 → releases/latest 重定向；无摘要时需二次确认「无法校验完整性」。结果缓存 7 天。IPA 未签名，需自行签名安装，App 不会自动安装。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("update-settings-panel")
    }

    private var statusRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone.icon)
                .font(.footnote.weight(.semibold))
                .foregroundColor(tone.color)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.appUpdateState.message)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(isUpToDate ? Palette.green : Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let info, !info.notesSummary.isEmpty, !isUpToDate {
                    Text(info.notesSummary)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Layout.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(tone.color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(tone.color.opacity(0.32), lineWidth: 1))
        .accessibilityIdentifier("update-status-row")
    }

    private var autoCheckBinding: Binding<Bool> {
        Binding(get: { model.appUpdateAutoCheck },
                set: { model.setAppUpdateAutoCheck($0) })
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

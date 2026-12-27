import SwiftUI
import AVFoundation
import PhotosUI
import MiOSFlasherCore

/// W3 / build32 主题分享面板：- 分享模式：匿名直链上传生成二维码（catbox / litterbox / filebin / uguu，自动模式冗余双链）、粘贴直链生成二维码、最近分享历史；- 接收模式：扫…
struct ThemeShareSheet: View {
    enum Mode: Identifiable {
        case share(ThemeShareAsset)
        case scan

        var id: String {
            switch self {
            case .share(let asset): return "share-\(asset.id)"
            case .scan: return "scan"
            }
        }
    }

    enum ShareTab: String, CaseIterable, Identifiable {
        case upload = "上传分享"
        case paste = "粘贴直链"
        case history = "最近分享"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .upload: return "icloud.and.arrow.up"
            case .paste: return "link"
            case .history: return "clock.arrow.circlepath"
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let mode: Mode

    @State private var shareTab: ShareTab = .upload
    @State private var routeSelection: ShareRoute?
    @State private var pasteURLText = ""
    @State private var pasteSHAText = ""
    @State private var pasteNameText = ""
    @State private var pasteError: String?
    @State private var pasteCard: ThemeShareCardModel?
    @State private var historyCard: ThemeShareCardModel?
    @State private var scanInputText = ""
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var photoDecodeBusy = false
    @State private var scrollProxy: ScrollViewProxy?

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        switch mode {
                        case .share(let asset):
                            shareContent(asset)
                        case .scan:
                            scanContent
                        }
                        AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                            closeSheet()
                        }
                    }
                    .padding(Layout.screenPadding)
                    .padding(.bottom, 12)
                }
                .onAppear { scrollProxy = proxy }
            }
        }
        .sheet(isPresented: $showScanner) {
            QRScannerView { code in
                showScanner = false
                model.handleIncomingThemeLink(code)
            } onCancel: {
                showScanner = false
            }
        }
        .sheet(isPresented: $showPhotoPicker) {
            ThemeQRPhotoPickerView { data in
                showPhotoPicker = false
                handlePickedPhoto(data)
            } onCancel: {
                showPhotoPicker = false
            }
        }
        .onAppear {
            applyDemoConfigIfNeeded()
        }
    }

    private func applyDemoConfigIfNeeded() {
        #if DEBUG
        guard case .share = mode, let config = model.shareDemoConfig else { return }
        if let rawTab = config.tab, let parsed = ShareTab(rawValue: rawTab) { shareTab = parsed }
        if let url = config.pasteURL { pasteURLText = url }
        if let sha = config.pasteSHA { pasteSHAText = sha }
        if let name = config.pasteName { pasteNameText = name }
        if config.autoGeneratePaste { generatePasteCard() }
        if config.showHistoryQR, let first = model.shareHistory.first {
            historyCard = cardModel(for: first)
        }
        if config.scrollToQR {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                withAnimation(Motion.fade) {
                    scrollProxy?.scrollTo("share-qr-anchor", anchor: .top)
                }
            }
        }
        #endif
    }

    private func closeSheet() {
        if case .share = mode, model.shareUploading {
            model.cancelShareUpload()
        }
        dismiss()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("miosflasher://theme?url=<https-url>&sha256=<hex>&name=<enc> · 仅 HTTPS 下载，校验后需显式确认才导入")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                closeSheet()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("关闭分享面板")
        }
    }

    private var headerTitle: String {
        switch mode {
        case .share(let asset): return "分享主题 · \(asset.themeName)"
        case .scan:
            if let name = model.shareIncomingName, !name.isEmpty {
                return "接收主题 · \(name)"
            }
            return "主题分享 · 扫码 / 接收"
        }
    }

    // MARK: - Share content

    @ViewBuilder
    private func shareContent(_ asset: ThemeShareAsset) -> some View {
        tabPicker
        switch shareTab {
        case .upload:
            uploadTab(asset)
        case .paste:
            pasteTab
        case .history:
            historyTab
        }
    }

    private var tabPicker: some View {
        HStack(spacing: 6) {
            ForEach(ShareTab.allCases) { tab in
                Button {
                    Haptics.selection()
                    withAnimation(Motion.quickFade) { shareTab = tab }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.caption2.weight(.semibold))
                        Text(tab.rawValue)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundColor(shareTab == tab ? Palette.onFill : Palette.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                            .fill(shareTab == tab ? Palette.toneA : Palette.surfaceInset)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                            .stroke(shareTab == tab ? Color.clear : Palette.border, lineWidth: 1)
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("分享模式：\(tab.rawValue)")
                .accessibilityIdentifier("share-tab-\(tab.rawValue)")
            }
        }
    }

    private func uploadTab(_ asset: ThemeShareAsset) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            InsetPanel {
                VStack(alignment: .leading, spacing: 4) {
                    KeyValueRow(key: "主题", value: asset.themeName, monospaced: false)
                    KeyValueRow(key: "上传文件名", value: asset.uploadFileName)
                    KeyValueRow(key: "大小", value: asset.sizeLabel)
                    KeyValueRow(key: "SHA-256", value: asset.sha256, copyable: true)
                }
            }

            routePicker
            MessageBanner(tone: .warning,
                          message: "上传到匿名公共直链主机，无需账号；任何拿到链接的人都能下载。匿名主机可能随时删除文件：catbox 标注永久保存、litterbox 72 小时过期、filebin 6 天过期、uguu 约 3 小时过期（短时效 · 未验证国内可达）。",
                          title: "诚实说明")

            if model.shareUploading || !model.shareUploadStates.isEmpty {
                uploadProgressCard(asset)
            }

            if let error = model.shareUploadError {
                MessageBanner(tone: .error, message: error, title: "上传失败")
            }

            AppButton(title: "生成二维码分享",
                      icon: "qrcode",
                      tone: .accent,
                      filled: true,
                      disabled: model.shareUploading,
                      accessibilityLabel: "上传主题并生成二维码分享") {
                model.startShareUpload(asset: asset, route: routeSelection)
            }

            if let outcome = model.shareUploadResult, outcome.assetID == asset.id {
                successBanner(outcome)
                ThemeShareQRCard(model: cardModel(for: outcome))
                    .id("share-qr-anchor-\(outcome.url.absoluteString)")
                    .background(Color.clear.id("share-qr-anchor"))
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var routePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("上传线路")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            routeOptionRow(route: nil,
                           title: "自动",
                           subtitle: "catbox + litterbox 冗余上传互为备用，不足两条继续 filebin / uguu",
                           selected: routeSelection == nil)
            if routeSelection == nil {
                Toggle(isOn: $model.shareRedundantUpload) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("冗余上传（双链备用）")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text("同时上传 catbox 与 litterbox，二维码带主链 + 备用链；接收端任一链可用即可导入。不足两条成功时自动继续 filebin / uguu。关闭则按 catbox → litterbox → filebin → uguu 顺序回退。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.toneA)
                .padding(Layout.rowPadding)
                .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
                .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                .disabled(model.shareUploading)
                .accessibilityLabel("冗余上传开关")
            }
            ForEach(ShareRoute.autoOrder) { route in
                routeOptionRow(route: route,
                               title: route.title,
                               subtitle: "\(route.shortExpiryLabel) · \(route.expectedHost)",
                               selected: routeSelection == route)
            }
        }
    }

    private func routeOptionRow(route: ShareRoute?, title: String, subtitle: String, selected: Bool) -> some View {
        Button {
            guard !model.shareUploading else { return }
            routeSelection = route
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(selected ? Palette.toneA : Palette.textSecondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Layout.rowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(selected ? Palette.toneA.opacity(0.10) : Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(model.shareUploading)
        .accessibilityLabel("上传线路：\(title)")
    }

    private func uploadProgressCard(_ asset: ThemeShareAsset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("上传进度")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            let orderedRoutes = ShareRoute.autoOrder.filter { model.shareUploadStates[$0] != nil }
            ForEach(orderedRoutes) { route in
                if let state = model.shareUploadStates[route] {
                    routeStatusRow(route: route, state: state)
                }
            }
            if model.shareUploading {
                AppButton(title: "取消上传", icon: "stop.circle", tone: .danger, compact: true, expand: false) {
                    model.cancelShareUpload()
                }
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("share-upload-progress")
    }

    @ViewBuilder
    private func routeStatusRow(route: ShareRoute, state: ShareRouteUploadState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(route.title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                routeStatusLabel(route: route, state: state)
            }
            switch state {
            case .uploading(let fraction):
                ProgressView(value: min(1, max(0, fraction)))
                    .animation(Motion.standard, value: min(1, max(0, fraction)))
                    .tint(Palette.toneA)
                    .accessibilityLabel("\(route.title) 上传进度")
            case .success(let url):
                Text(url.absoluteString)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(Palette.green)
                    .lineLimit(1)
                    .truncationMode(.middle)
            case .failure(let message):
                Text(message)
                    .font(.caption2)
                    .foregroundColor(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .pending, .cancelled:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func routeStatusLabel(route: ShareRoute, state: ShareRouteUploadState) -> some View {
        switch state {
        case .pending:
            StatusBadge(text: "等待中", icon: "clock", color: Palette.textSecondary)
        case .uploading(let fraction):
            StatusBadge(text: "上传中 \(Int((fraction * 100).rounded()))%", icon: "arrow.up.circle", color: Palette.toneA, filled: true)
        case .success:
            StatusBadge(text: "成功", icon: "checkmark.circle.fill", color: Palette.green)
        case .failure:
            StatusBadge(text: "失败", icon: "xmark.octagon.fill", color: Palette.red)
        case .cancelled:
            StatusBadge(text: "已取消", icon: "slash.circle", color: Palette.textSecondary)
        }
    }

    private func successBanner(_ outcome: ShareUploadOutcome) -> some View {
        MessageBanner(tone: .success,
                      message: "已上传到 \(outcome.route.title) · \(outcome.routeNote)",
                      title: "二维码已生成")
    }

    private func cardModel(for outcome: ShareUploadOutcome) -> ThemeShareCardModel {
        ThemeShareCardModel(themeName: outcome.themeName,
                            sizeLabel: FileSizeText.format(outcome.size),
                            sha256: outcome.sha256,
                            directURL: outcome.url.absoluteString,
                            deepLink: outcome.deepLink ?? outcome.url.absoluteString,
                            routeNote: outcome.routeNote,
                            routeLabel: outcome.altLinks.isEmpty ? outcome.route.shortTitle : "\(outcome.route.shortTitle) + 备用")
    }

    private func cardModel(for entry: ShareHistoryEntry) -> ThemeShareCardModel {
        ThemeShareCardModel(themeName: entry.themeName,
                            sizeLabel: nil,
                            sha256: entry.sha256,
                            directURL: entry.url,
                            deepLink: entry.deepLink ?? entry.url,
                            routeNote: entry.altCount > 0 ? "\(entry.expiryNote) · 含 \(entry.altCount) 条备用链" : entry.expiryNote,
                            routeLabel: entry.routeLabel)
    }

    // MARK: - Paste link tab

    private var pasteTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: .info,
                          message: "粘贴模式不会上传文件，只把 HTTPS 直链编码进二维码；接收方仍需通过 HTTPS 下载并校验 NTM1 后手动确认导入。")
            VStack(alignment: .leading, spacing: 6) {
                Text("主题 HTTPS 直链")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                textField("https://example.com/theme.ntm", text: $pasteURLText, label: "主题 HTTPS 直链")
                Text("SHA-256（可选，64 位十六进制）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                textField("可选：接收方将强制校验", text: $pasteSHAText, label: "主题 SHA-256")
                Text("主题名（可选，显示在二维码与接收页）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                textField("可选：例如 EVA 战术蜂窝", text: $pasteNameText, label: "主题名")
            }
            if let pasteError = pasteError {
                MessageBanner(tone: .error, message: pasteError, title: "无法生成二维码")
            }
            AppButton(title: "生成二维码",
                      icon: "qrcode",
                      tone: .accent,
                      filled: true,
                      disabled: pasteURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                generatePasteCard()
            }
            if let card = pasteCard {
                ThemeShareQRCard(model: card)
                    .id(card.deepLink)
                    .background(Color.clear.id("share-qr-anchor"))
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func generatePasteCard() {
        pasteError = nil
        pasteCard = nil
        let rawURL = pasteURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: rawURL),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            pasteError = "链接格式不对：请粘贴以 https:// 开头的主题直链"
            return
        }
        var normalizedSHA: String?
        let rawSHA = pasteSHAText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawSHA.isEmpty {
            guard let normalized = ThemeShareDigest.normalize(rawSHA) else {
                pasteError = "校验码格式不对：请粘贴完整的 64 位校验码，或留空"
                return
            }
            normalizedSHA = normalized
        }
        let trimmedName = pasteNameText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = (url.lastPathComponent as NSString).deletingPathExtension
        let name = trimmedName.isEmpty ? (fallbackName.isEmpty ? "共享主题" : fallbackName) : trimmedName
        let mirror = JsDelivrMirror.convert(url)
        guard let link = ThemeShareLink.make(url: url, sha256: normalizedSHA, name: name,
                                             altURLs: mirror.map { [$0] } ?? []) else {
            pasteError = "没能生成分享链接：请检查直链和校验码是否完整"
            return
        }
        pasteCard = ThemeShareCardModel(themeName: name,
                                        sizeLabel: nil,
                                        sha256: normalizedSHA,
                                        directURL: url.absoluteString,
                                        deepLink: link,
                                        routeNote: mirror == nil ? ShareHistoryEntry.directExpiryNote
                                            : "粘贴直链（已附 jsDelivr 镜像备用链，接收端优先镜像下载）",
                                        routeLabel: "粘贴直链")
        model.recordPastedShare(themeName: name, url: url, sha256: normalizedSHA)
        model.log("已生成粘贴直链分享二维码: \(name) · \(url.absoluteString)")
    }

    // MARK: - History tab

    private var historyTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("最近分享（\(model.shareHistory.count) / \(ShareHistoryStore.maxEntries)）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                if !model.shareHistory.isEmpty {
                    Button {
                        historyCard = nil
                        model.clearShareHistory()
                    } label: {
                        Text("清空")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Palette.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("清空最近分享")
                }
            }
            Text("本地保存最近 50 条分享记录（主题名、线路、直链、SHA-256、时间与有效期说明）；匿名主机可能删除文件，请勿依赖长期有效。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            if let card = historyCard {
                ThemeShareQRCard(model: card)
                    .id(card.deepLink)
            }

            if model.shareHistory.isEmpty {
                Text("还没有分享记录。上传主题或粘贴直链生成二维码后会显示在这里。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .padding(Layout.panelPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
                    .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            } else {
                ForEach(model.shareHistory) { entry in
                    historyRow(entry)
                }
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("share-history-list")
    }

    private func historyRow(_ entry: ShareHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.themeName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                    Text("\(entry.routeLabel) · \(ThemeFileDateText.format(entry.createdAt))")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                }
                Spacer(minLength: 0)
                StatusBadge(text: entry.route?.shortExpiryLabel ?? "直链",
                            icon: entry.route == .filebin ? "timer" : "link",
                            color: entry.route == .filebin ? Palette.amber : Palette.toneB)
            }
            Text(entry.expiryNote)
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            KeyValueRow(key: "直链", value: entry.url, copyable: true)
            if let sha = entry.sha256 {
                KeyValueRow(key: "SHA-256", value: sha, copyable: true)
            }
            AdaptiveActionRow {
                AppButton(title: "显示二维码", icon: "qrcode", tone: .accent, filled: true, compact: true, expand: true) {
                    historyCard = cardModel(for: entry)
                }
                AppButton(title: "复制链接", icon: "link", tone: .secondary, compact: true, expand: true) {
                    UIPasteboard.general.string = entry.deepLink ?? entry.url
                    model.shareNotice = "已复制分享深链"
                }
                AppButton(title: "删除", icon: "trash", tone: .danger, compact: true, expand: false) {
                    if historyCard?.deepLink == (entry.deepLink ?? entry.url) { historyCard = nil }
                    model.deleteShareHistory(entry.id)
                }
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    // MARK: - Scan / receive tab

    private var scanContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let incoming = model.shareIncomingName, !incoming.isEmpty {
                InsetPanel(tint: Palette.toneB) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Palette.toneB)
                            Text("正在接收分享主题")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Palette.text)
                        }
                        KeyValueRow(key: "分享名称", value: incoming, monospaced: false)
                    }
                }
                .accessibilityIdentifier("share-receiving-header")
            }
            MessageBanner(tone: .info,
                          message: "扫描主题分享二维码（miosflasher://theme?url=<https-url>&sha256=<hex>&name=<enc>）。非 HTTPS 链接、超过 1088 KB 的下载与无效主题包会被拒绝；若链接带 sha256 则强制比对，不匹配直接拒绝。校验通过后展示 SHA-256 / 大小 / 主题名，只有你点「确认导入」才会保存到 Documents，绝不会自动启用或刷写。")
            AppButton(title: "打开相机扫码", icon: "qrcode.viewfinder", tone: .accent, filled: true) {
                if model.sharePreview != nil { model.dismissSharePreview() }
                model.shareError = nil
                model.shareNotice = nil
                model.shareIncomingName = nil
                showScanner = true
            }
            AppButton(title: photoDecodeBusy ? "正在识别图片中的二维码…" : "从相册选择二维码图片",
                      icon: "photo.on.rectangle",
                      tone: .secondary,
                      disabled: photoDecodeBusy) {
                if model.sharePreview != nil { model.dismissSharePreview() }
                model.shareError = nil
                model.shareNotice = nil
                model.shareIncomingName = nil
                showPhotoPicker = true
            }
            .accessibilityIdentifier("share-photo-picker-button")
            HStack(spacing: 8) {
                TextField("或粘贴 miosflasher://theme?url=https://…", text: $scanInputText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.text)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
                    .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                    .accessibilityLabel("粘贴主题分享深链")
            }
            AppButton(title: "解析链接", icon: "link", tone: .secondary, compact: true,
                      disabled: scanInputText.trimmingCharacters(in: .whitespaces).isEmpty) {
                model.handleIncomingThemeLink(scanInputText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if model.shareDownloading {
                HStack(spacing: 8) {
                    ProgressView().progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                    Text("正在通过 HTTPS 下载并校验分享主题…")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                }
                .padding(Layout.panelPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
                .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            }
            if let error = model.shareError {
                MessageBanner(tone: .error, message: error, title: "分享主题已拒绝")
                    .accessibilityIdentifier("share-receive-error")
            }
            if let notice = model.shareNotice {
                MessageBanner(tone: .success, message: notice, title: "提示")
            }
            if let preview = model.sharePreview {
                previewCard(preview)
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func previewCard(_ preview: ThemeSharePreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.green)
                Text("分享主题校验通过" + (model.shareIncomingName.map { " · \($0)" } ?? ""))
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            InsetPanel {
                VStack(alignment: .leading, spacing: 4) {
                    if let incoming = model.shareIncomingName, !incoming.isEmpty {
                        KeyValueRow(key: "分享名称", value: incoming, monospaced: false)
                    }
                    KeyValueRow(key: "主题名", value: preview.themeName, monospaced: false)
                    if let slug = preview.slug {
                        KeyValueRow(key: "slug", value: slug)
                    }
                    KeyValueRow(key: "大小", value: "\(preview.size) B · \(preview.sizeLabel)")
                    KeyValueRow(key: "SHA-256", value: preview.sha256, copyable: true)
                    KeyValueRow(key: "来源", value: preview.sourceURL.absoluteString, monospaced: false)
                }
            }
            MessageBanner(tone: .warning,
                          message: "导入只会保存到本机 Documents，不会自动启用或刷写；需要你之后在主题页手动「一键启用」。")
            AdaptiveActionRow {
                AppButton(title: "模拟器预览", icon: "play.fill", tone: .secondary, compact: true, expand: true) {
                    model.previewSharedTheme(preview)
                    dismiss()
                }
                AppButton(title: "确认导入", icon: "square.and.arrow.down", tone: .accent, filled: true, compact: true, expand: false) {
                    model.confirmImportSharedTheme(preview)
                }
            }
            AppButton(title: "取消", icon: "xmark", tone: .neutral, compact: true) {
                model.dismissSharePreview()
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.green.opacity(0.45), lineWidth: 1))
        .accessibilityIdentifier("theme-share-preview")
    }

    // MARK: - Shared field

    private func textField(_ placeholder: String, text: Binding<String>, label: String) -> some View {
        TextField(placeholder, text: text)
            .font(.system(.footnote, design: .monospaced))
            .foregroundColor(Palette.text)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .accessibilityLabel(label)
    }
    /// 相册选图导入：Vision 解码二维码后走与相机扫码相同的导入流程（深链解析 → HTTPS 下载 → SHA-256 校验 → 预览确认）。
    private func handlePickedPhoto(_ data: Data?) {
        guard let data else {
            model.shareError = "无法读取所选图片，请换一张二维码图片重试。"
            return
        }
        photoDecodeBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = ThemeQRCodeDecoder.decodePhoto(imageData: data)
            DispatchQueue.main.async {
                photoDecodeBusy = false
                switch outcome {
                case .themeLink(let payload):
                    model.handleIncomingThemeLink(payload)
                case .notThemeLink:
                    model.shareError = "图片中的二维码不是主题分享链接（需要 miosflasher://theme?…），已忽略。"
                case .noQRCode:
                    model.shareError = "未在图片中识别到二维码，请选择保存的主题分享二维码图片。"
                }
            }
        }
    }

}


/// 相册图片选择器（PHPicker，iOS 15 可用）：只读取所选图片数据做本地二维码解码，不上传任何图片。
struct ThemeQRPhotoPickerView: UIViewControllerRepresentable {
    var onPick: (Data?) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: (Data?) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping (Data?) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else {
                onCancel()
                return
            }
            let type = provider.registeredTypeIdentifiers.first ?? "public.image"
            provider.loadDataRepresentation(forTypeIdentifier: type) { [onPick] data, _ in
                DispatchQueue.main.async { onPick(data) }
            }
        }
    }
}

/// 相机二维码扫描器（仅供本地扫码，不上传任何画面）。
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        controller.onCancel = onCancel
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        var onCancel: (() -> Void)?
        private let session = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var handled = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            setup()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        private func setup() {
            let close = UIButton(type: .system)
            close.setTitle("关闭扫码", for: .normal)
            close.setTitleColor(.white, for: .normal)
            close.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
            close.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            close.layer.cornerRadius = 18
            close.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
            close.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(close)
            NSLayoutConstraint.activate([
                close.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
                close.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                close.widthAnchor.constraint(equalToConstant: 140),
                close.heightAnchor.constraint(equalToConstant: 40)
            ])
            guard AVCaptureDevice.default(for: .video) != nil else {
                let label = UILabel()
                label.text = "相机打不开：请到系统设置允许本 App 使用相机，或改用相册选图扫码"
                label.textColor = .white
                label.textAlignment = .center
                label.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(label)
                NSLayoutConstraint.activate([
                    label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                    label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
                ])
                return
            }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard granted, let self else { return }
                    self.configureSession()
                }
            }
        }

        private func configureSession() {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.beginConfiguration()
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }
            session.commitConfiguration()
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.insertSublayer(layer, at: 0)
            previewLayer = layer
            DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
        }

        @objc private func cancelTapped() {
            session.stopRunning()
            onCancel?()
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput,
                            didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard !handled,
                  let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject),
                  code.type == .qr,
                  let value = code.stringValue else { return }
            handled = true
            session.stopRunning()
            onCode?(value)
        }
    }
}

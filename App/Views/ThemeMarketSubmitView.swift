import SwiftUI
import UIKit
import MiOSFlasherCore

/// 主题市场投稿页（build60）：一键选本机主题 → 模拟器自动渲染854×480 预览图 → 填名称/作者/简介 + 原创声明 → multipart投稿到社区 Worker，合并进市场列表带「社区投稿」角标。
struct ThemeMarketSubmitView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var selectedEntry: ThemeFileEntry?
    @State private var themeData: Data?
    @State private var previewImage: UIImage?
    @State private var previewData: Data?
    @State private var renderingPreview = false
    @State private var name = ""
    @State private var author = UserDefaults.standard.string(
        forKey: "themeMarket.submitAuthor") ?? ""
    @State private var description = ""
    @State private var slug = ""
    @State private var version = "1.0"
    @State private var originalDeclared = false
    @State private var showFilePicker = false
    @State private var showAdvanced = false
    @State private var workerURLText = CommunityMarketConfig.storedBaseURLString
    @State private var manageTokenText = CommunityMarketTokenStore.load()
    @State private var submitting = false
    @State private var selectedPaths: Set<String> = []
    @State private var batchProgress = ""
    @State private var batchProgressFraction: Double = 0
    @State private var batchTask: Task<Void, Never>?
    @State private var resultMessage: String?
    @State private var errorMessage: String?
    private let renderer = ThemeThumbnailRenderer(
        cacheDirectory: ThemeThumbnailStore.cacheDirectory)

    private var validLocalThemes: [ThemeFileEntry] {
        model.localThemeFiles.filter(\.isValid)
    }

    private var submission: ThemeMarketSubmission {
        ThemeMarketSubmission(name: name, author: author,
                              description: description, slug: slug,
                              version: version,
                              firmware: AppModel.bundledAssetsManifest?
                                  .firmwareVersion ?? "",
                              originalDeclared: originalDeclared)
    }

    private var batchEntries: [ThemeFileEntry] {
        validLocalThemes.filter { selectedPaths.contains($0.path) }
    }
    private var isBatch: Bool { batchEntries.count > 1 }
    /// 同批 slug 重复项（投稿前就提示，不等服务端 409）。
    private var batchDuplicateSlugs: Set<String> {
        ThemeMarketSubmission.duplicateSlugs(in: batchEntries.map {
            ThemeMarketSubmission.derivedSlug(packageSlug: $0.slugSubtitle, fileName: $0.fileName)
        })
    }
    /// 批量共用字段校验（名称/slug 逐个主题各自校验）。
    private var batchValidationMessage: String? {
        if author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写作者" }
        if author.count > 64 { return "作者不能超过 64 字" }
        if description.count > 500 { return "简介不能超过 500 字" }
        if version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写版本号" }
        if version.count > 32 { return "版本号不能超过 32 字" }
        if !originalDeclared { return "请先勾选原创声明" }
        return nil
    }
    private var canSubmit: Bool {
        if isBatch {
            return !submitting && batchValidationMessage == nil
                && CommunityMarketConfig.isConfigured
        }
        return !submitting && themeData != nil && previewData != nil
            && (previewData?.count ?? 0) <= 1_048_576
            && submission.validationMessage == nil
            && CommunityMarketConfig.isConfigured
    }

    var body: some View {
        NavigationView {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        intro
                        themePicker
                            .disabled(submitting)
                        if selectedEntry != nil {
                            previewSection
                                .operationExpand(active: selectedEntry != nil)
                        }
                        formSection
                        advancedSection
                        if let resultMessage {
                            MessageBanner(tone: .success, message: resultMessage)
                                .operationExpand(active: true)
                        }
                        if let errorMessage {
                            MessageBanner(tone: .error, message: errorMessage)
                                .operationExpand(active: true)
                        }
                        guideLink
                    }
                    .padding(Layout.screenPadding)
                    .padding(.bottom, 8)
                }
                .appScrollDismissKeyboard()
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    submitButton
                        .padding(.horizontal, Layout.screenPadding)
                        .padding(.top, 10)
                        .padding(.bottom, 10)
                        .background(Palette.bg.opacity(0.97))
                        .overlay(alignment: .top) { DualToneRule(opacity: 0.28) }
                }
            }
            .navigationTitle("提交我的主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showFilePicker) {
                DocumentPicker(onPick: { url in
                    showFilePicker = false
                    pickFile(url)
                }, onCancel: { showFilePicker = false })
            }
        }
        .onAppear { model.refreshLocalThemeFiles() }
    }

    private var intro: some View {
        Text("可多选本机主题批量投稿，预览图由模拟器自动渲染；简介可不填。单个投稿可改名称/slug，批量时按各主题原名与包内 slug 投稿。")
            .font(.caption)
            .foregroundColor(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var themePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            ListSectionTitle(title: "选择本地主题",
                             subtitle: validLocalThemes.isEmpty
                                ? "主题库里还没有校验通过的主题，可从文件选择"
                                : "主题库中校验通过的主题",
                             icon: "doc.on.doc")
            if validLocalThemes.count > 1 {
                HStack(spacing: 8) {
                    Text("已选 \(batchEntries.count)/\(validLocalThemes.count) 个")
                        .font(.caption2).foregroundColor(Palette.textSecondary)
                    Spacer(minLength: 0)
                    Button("全选") {
                        withAnimation(Motion.standard) {
                            selectedPaths = Set(validLocalThemes.map(\.path))
                        }
                    }
                        .font(.caption.weight(.semibold))
                    Button("清空") {
                        selectedPaths.removeAll()
                        selectedEntry = nil; themeData = nil; previewData = nil; previewImage = nil
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(selectedPaths.isEmpty)
                }
                .foregroundColor(Palette.toneB)
            }
            LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(validLocalThemes) { entry in
                Button {
                    toggleSelection(entry)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: selectedPaths.contains(entry.path)
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(Palette.toneB)
                            .scaleEffect(selectedPaths.contains(entry.path) ? 1.12 : 1)
                            .animation(Motion.press,
                                       value: selectedPaths.contains(entry.path))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(Palette.text)
                                .lineLimit(1)
                            Text("\(entry.fileName) · \(FileSizeText.format(entry.size))")
                                .font(.caption2)
                                .foregroundColor(Palette.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(Layout.rowPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Layout.innerRadius,
                                                 style: .continuous)
                        .fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius,
                                              style: .continuous)
                        .stroke(selectedPaths.contains(entry.path)
                                ? Palette.toneB : Palette.border,
                                lineWidth: selectedPaths.contains(entry.path) ? 1.5 : 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("选择主题 \(entry.displayName) 投稿")
                .accessibilityAddTraits(selectedPaths.contains(entry.path) ? .isSelected : [])
            }
            }
            AppButton(title: "从文件选择 .ntm", icon: "folder",
                      tone: .secondary) {
                showFilePicker = true
            }
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ListSectionTitle(title: "预览图（模拟器自动渲染）",
                             subtitle: "854 × 480，随投稿一起上传",
                             icon: "photo")
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .aspectRatio(854.0 / 480.0, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(Palette.surfaceInset)
                    if renderingPreview {
                        ProgressView()
                    } else {
                        Text("预览渲染失败，可重新选择主题重试")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                .aspectRatio(854.0 / 480.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var formSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ListSectionTitle(title: "投稿信息", icon: "square.and.pencil")
            if !isBatch {
                field("主题名称", text: $name, placeholder: "如：极简橙蓝")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已选 \(batchEntries.count) 个主题，将逐个渲染预览并投稿（名称/slug 用各主题自己的）")
                        .font(.caption).foregroundColor(Palette.textSecondary)
                    if !batchDuplicateSlugs.isEmpty {
                        Text("同批 slug 重复：\(batchDuplicateSlugs.sorted().joined(separator: "、"))，重复项会被跳过，单个投稿可改 slug")
                            .font(.caption2).foregroundColor(Palette.amber)
                    }
                    if batchEntries.count > 5 {
                        Text("每日投稿上限 5 个，超出的大概率被服务端拒绝，失败项会保留勾选可次日重试")
                            .font(.caption2).foregroundColor(Palette.amber)
                    }
                }
            }
            field("作者", text: $author, placeholder: "你的署名")
            field("简介（可选）", text: $description, placeholder: "可不填")
            field("版本", text: $version, placeholder: "如 1.0")
            if !isBatch {
                field("slug（英文标识，可修改，≤19）", text: $slug,
                      placeholder: "大小写字母/数字/下划线/连字符")
            }
            Toggle(isOn: $originalDeclared) {
                Text("原创声明：这是我原创或已获授权的主题，同意在社区市场公开下载")
                    .font(.footnote)
                    .foregroundColor(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Palette.toneA)
            .accessibilityLabel("原创声明")
        }
    }

    private func field(_ label: String, text: Binding<String>,
                       placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundColor(Palette.textSecondary)
            TextField(placeholder, text: text)
                .font(.subheadline)
                .padding(Layout.rowPadding)
                .background(RoundedRectangle(cornerRadius: Layout.innerRadius,
                                             style: .continuous)
                    .fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius,
                                          style: .continuous)
                    .stroke(Palette.border, lineWidth: 1))
                .accessibilityLabel(label)
        }
    }

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(Motion.standard) { showAdvanced.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("高级设置（投稿服务地址 / 管理令牌）")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if !CommunityMarketConfig.isConfigured {
                        Text("未配置")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.amber)
                    }
                    Text(showAdvanced ? "收起" : "展开")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                    DisclosureChevron(expanded: showAdvanced)
                }
                .foregroundColor(Palette.textSecondary)
            }
            .accessibilityLabel("高级设置")
            if showAdvanced {
                field("投稿服务地址", text: $workerURLText,
                      placeholder: "留空用内置投稿服务地址")
                VStack(alignment: .leading, spacing: 3) {
                    Text("管理令牌（保存在本机钥匙串）")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.textSecondary)
                    SecureField("投稿返回或管理员给的令牌，可留空",
                                text: $manageTokenText)
                        .font(.subheadline)
                        .padding(Layout.rowPadding)
                        .background(RoundedRectangle(cornerRadius: Layout.innerRadius,
                                                     style: .continuous)
                            .fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius,
                                                  style: .continuous)
                            .stroke(Palette.border, lineWidth: 1))
                        .accessibilityLabel("管理令牌")
                }
                AppButton(title: "保存高级设置", icon: "checkmark",
                          tone: .secondary, compact: true) {
                    let trimmed = workerURLText
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty,
                       CommunityMarketEndpoint.normalizedBaseURL(trimmed) == nil {
                        resultMessage = nil
                        errorMessage = "投稿服务地址无效：请填写以 https:// 开头的地址，未保存"
                        return
                    }
                    CommunityMarketConfig.storedBaseURLString = workerURLText
                    let saved = CommunityMarketTokenStore.save(manageTokenText, slug: slug)
                    errorMessage = saved ? nil : "管理令牌没能保存到本机，未保存：请重试"
                    resultMessage = saved ? "已保存，投稿服务地址生效" : nil
                }
            } else if !CommunityMarketConfig.isConfigured {
                Text("投稿服务地址被清空且内置地址不可用时，可在高级设置里手动填写投稿服务地址。")
                    .font(.caption2)
                    .foregroundColor(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var submitButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            AppButton(title: submitting ? (batchProgress.isEmpty ? "投稿中…" : batchProgress) : (isBatch ? "批量投稿 \(batchEntries.count) 个主题" : "一键投稿到社区市场"),
                      icon: "paperplane.fill", tone: .accent, filled: true,
                      disabled: !canSubmit, showsProgress: submitting) {
                submit()
            }
            if submitting {
                VStack(alignment: .leading, spacing: 6) {
                    if batchTask != nil {
                        ProgressView(value: batchProgressFraction)
                            .animation(Motion.standard, value: batchProgressFraction)
                            .tint(Palette.toneB)
                        AppButton(title: "取消剩余投稿", icon: "xmark.circle",
                                  tone: .neutral, compact: true) {
                            batchTask?.cancel()
                        }
                    } else {
                        HStack(spacing: 7) {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                                .scaleEffect(0.75)
                            Text(batchProgress.isEmpty ? "正在投稿，请勿关闭页面…" : batchProgress)
                                .font(.caption)
                                .foregroundColor(Palette.textSecondary)
                        }
                    }
                }
                .operationExpand(active: submitting)
            }
            if let hint = submitHint {
                Text(hint)
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
            }
        }
    }

    private var submitHint: String? {
        if submitting { return nil }
        if isBatch {
            if let message = batchValidationMessage { return message }
            return "失败项保留勾选可直接重试；成功项自动取消勾选"
        }
        if selectedEntry == nil { return "先选择一个本地主题" }
        if let previewData, previewData.count > 1_048_576 {
            return "预览图超过 1 MiB 上限，无法投稿"
        }
        if renderingPreview { return "正在渲染预览图…" }
        if previewData == nil { return "预览图未就绪，重新选择主题重试" }
        if let message = submission.validationMessage { return message }
        if let packageSlug = selectedEntry?.slugSubtitle, packageSlug != slug {
            return "投稿时将同步改写包内 slug「\(packageSlug)」→「\(slug)」，本地文件不变"
        }
        if !CommunityMarketConfig.isConfigured {
            return "投稿服务地址未配置，展开高级设置填写投稿服务地址"
        }
        return nil
    }

    private var guideLink: some View {
        Button {
            openURL(ThemeMarketEndpoint.guideURL)
        } label: {
            HStack(spacing: 4) {
                Text("也可以走仓库 PR 投稿（投稿指南）")
                    .font(.caption)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundColor(Palette.toneB)
        }
        .accessibilityLabel("打开仓库 PR 投稿指南")
    }

    // MARK: - Actions

    private func pickFile(_ url: URL) {
        let entry = AppModel.probeThemeFile(url: url)
        guard entry.isValid else {
            selectedEntry = nil
            themeData = nil
            previewImage = nil
            previewData = nil
            errorMessage = "所选文件不是有效的 .ntm 主题包：\(entry.failureReason ?? "校验未通过")"
            return
        }
        // 文件选择器选的外部文件不在本机列表里，按单个投稿处理，不混进批量勾选集。
        selectedPaths = validLocalThemes.contains { $0.path == entry.path }
            ? selectedPaths.union([entry.path]) : [entry.path]
        select(entry)
    }

    /// 勾选/取消：只有落到单个时才走 select() 刷表单与预览；
    /// 批量增减不重置原创声明/作者/简介/版本，也不逐个渲染预览。
    private func toggleSelection(_ entry: ThemeFileEntry) {
        if selectedPaths.contains(entry.path) {
            selectedPaths.remove(entry.path)
            if batchEntries.count == 1, let remaining = batchEntries.first {
                select(remaining)
            } else if selectedEntry?.path == entry.path {
                selectedEntry = nil; themeData = nil; previewData = nil; previewImage = nil
            }
        } else {
            selectedPaths.insert(entry.path)
            if batchEntries.count == 1 { select(entry) }
        }
    }

    private func select(_ entry: ThemeFileEntry) {
        selectedEntry = entry
        errorMessage = nil
        resultMessage = nil
        // 每次切换都刷新名称/作者（build61）：包内标题为名称，作者按 slug/文件名匹配市场条目，无匹配回落上次署名；不再只在名称为空时填，避免旧主题信息残留。
        let prefill = ThemeMarketSubmitPrefill.resolve(
            selectedDisplayName: entry.displayName,
            selectedSlug: entry.slugSubtitle,
            selectedFileName: entry.fileName,
            marketEntries: model.marketIndex?.themes ?? [],
            rememberedAuthor: UserDefaults.standard.string(
                forKey: "themeMarket.submitAuthor") ?? "")
        name = prefill.name
        author = prefill.author
        if selectedPaths.count <= 1 {
            description = prefill.description; version = prefill.version
            // 原创声明针对单个主题，切换后必须重新勾选；批量勾选不走这里，不会误清声明。
            originalDeclared = false
        }
        manageTokenText = CommunityMarketTokenStore.load(
            slug: ThemeMarketSubmission.derivedSlug(
                packageSlug: entry.slugSubtitle, fileName: entry.fileName))
        slug = ThemeMarketSubmission.derivedSlug(
            packageSlug: entry.slugSubtitle, fileName: entry.fileName)
        themeData = nil
        previewImage = nil
        previewData = nil
        renderingPreview = true
        Task { @MainActor in
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: entry.url)
            }.value
            guard selectedEntry?.path == entry.path else { return }
            guard let data, !data.isEmpty else {
                renderingPreview = false
                errorMessage = "无法读取主题文件，无法投稿"
                return
            }
            themeData = data
            let key = ThemeShareDigest.sha256Hex(of: data)
            renderer.render(key: key, data: data) { image, pngData in
                guard selectedEntry?.path == entry.path else { return }
                renderingPreview = false
                previewImage = image
                previewData = pngData
                if pngData == nil {
                    errorMessage = "预览图渲染失败，可重新选择主题重试"
                }
            }
        }
    }

    private func submit() {
        if isBatch { batchSubmit(); return }
        guard let entry = selectedEntry, let themeData, let previewData else { return }
        // 高级设置未点保存也先生效（build61）：粘贴令牌/改地址后直接投稿是最自然的操作，不能用旧值投稿吃 409。
        let trimmedWorker = workerURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedWorker.isEmpty,
           CommunityMarketEndpoint.normalizedBaseURL(trimmedWorker) == nil {
            errorMessage = "投稿服务地址无效：请填写以 https:// 开头的地址，已取消投稿"
            return
        }
        CommunityMarketConfig.storedBaseURLString = workerURLText
        CommunityMarketTokenStore.save(manageTokenText, slug: slug)
        submitting = true
        errorMessage = nil
        resultMessage = nil
        UserDefaults.standard.set(author, forKey: "themeMarket.submitAuthor")
        BackgroundContinuationManager.shared.begin("主题投稿")
        Task { @MainActor in
            defer { BackgroundContinuationManager.shared.end("主题投稿") }
            let outcome = await model.submitCommunityTheme(
                submission: submission, themeFileName: entry.fileName,
                themeData: themeData, previewData: previewData)
            submitting = false
            switch outcome {
            case .success(let message):
                resultMessage = message
                manageTokenText = CommunityMarketTokenStore.load(slug: slug)
            case .failure(let failure):
                errorMessage = failure.message
            }
        }
    }

    private func renderPreview(data: Data) async -> Data? {
        await withCheckedContinuation { cont in
            renderer.render(key: ThemeShareDigest.sha256Hex(of: data), data: data) { _, png in
                cont.resume(returning: png)
            }
        }
    }

    private func batchSubmit() {
        let trimmedWorker = workerURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedWorker.isEmpty, CommunityMarketEndpoint.normalizedBaseURL(trimmedWorker) == nil {
            errorMessage = "投稿服务地址无效：请填写以 https:// 开头的地址，已取消投稿"; return
        }
        CommunityMarketConfig.storedBaseURLString = workerURLText
        submitting = true; errorMessage = nil; resultMessage = nil
        batchProgressFraction = 0
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(trimmedAuthor, forKey: "themeMarket.submitAuthor")
        let entries = batchEntries
        let duplicates = batchDuplicateSlugs
        BackgroundContinuationManager.shared.begin("主题投稿")
        batchTask = Task { @MainActor in
            defer { BackgroundContinuationManager.shared.end("主题投稿") }
            var okPaths: Set<String> = []
            var okNames: [String] = []
            var bad: [String] = []
            var attemptedSlugs: Set<String> = []
            var cancelledAt: Int?
            for (index, entry) in entries.enumerated() {
                if Task.isCancelled { cancelledAt = index; break }
                batchProgress = "批量投稿 \(index + 1)/\(entries.count)：\(entry.displayName)"
                batchProgressFraction = Double(index) / Double(entries.count)
                // 先校验/去重再读文件渲染预览，注定失败的项不白渲染。
                let itemSlug = ThemeMarketSubmission.derivedSlug(
                    packageSlug: entry.slugSubtitle, fileName: entry.fileName)
                if duplicates.contains(itemSlug.lowercased()),
                   attemptedSlugs.contains(itemSlug.lowercased()) {
                    bad.append("\(entry.displayName)：同批 slug「\(itemSlug)」重复，已跳过")
                    continue
                }
                attemptedSlugs.insert(itemSlug.lowercased())
                let item = ThemeMarketSubmission(
                    name: entry.displayName, author: trimmedAuthor,
                    description: trimmedDescription, slug: itemSlug,
                    version: trimmedVersion,
                    firmware: AppModel.bundledAssetsManifest?.firmwareVersion ?? "",
                    originalDeclared: originalDeclared)
                if let message = item.validationMessage {
                    bad.append("\(entry.displayName)：\(message)"); continue
                }
                let data = await Task.detached(priority: .userInitiated) {
                    try? Data(contentsOf: entry.url)
                }.value
                guard let data, !data.isEmpty else {
                    bad.append("\(entry.displayName)：读取失败"); continue
                }
                guard let preview = await renderPreview(data: data),
                      preview.count <= 1_048_576 else {
                    bad.append("\(entry.displayName)：预览渲染失败或超过 1 MiB"); continue
                }
                if Task.isCancelled { cancelledAt = index; break }
                let outcome = await model.submitCommunityTheme(
                    submission: item, themeFileName: entry.fileName,
                    themeData: data, previewData: preview)
                switch outcome {
                case .success:
                    okPaths.insert(entry.path); okNames.append(entry.displayName)
                case .failure(let failure):
                    bad.append("\(entry.displayName)：\(failure.message)")
                }
            }
            submitting = false; batchProgress = ""; batchProgressFraction = 0; batchTask = nil
            // 成功项取消勾选防重复投稿，失败/未投项保留勾选可直接重试。
            selectedPaths.subtract(okPaths)
            if batchEntries.count == 1, let remaining = batchEntries.first {
                select(remaining)
            } else if let current = selectedEntry, okPaths.contains(current.path) {
                selectedEntry = nil; themeData = nil; previewData = nil; previewImage = nil
            }
            var result = "批量投稿完成：成功 \(okNames.count) 个"
            if !okNames.isEmpty { result += "（\(okNames.joined(separator: "、"))）" }
            if let cancelledAt {
                result += "；已取消，剩余 \(entries.count - cancelledAt) 个未投稿"
            }
            resultMessage = result
            BackgroundContinuationManager.shared.deliverNotificationIfBackgrounded(
                title: "批量投稿完成", body: result)
            if !bad.isEmpty {
                errorMessage = "失败 \(bad.count) 个：\(bad.joined(separator: "；"))"
            }
        }
    }

}

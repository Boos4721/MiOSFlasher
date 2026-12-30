import SwiftUI
import UIKit
import MiOSFlasherCore

@MainActor
extension AppModel {
    /// 下拉刷新用：发起目录刷新并等待结束，让系统刷新指示器覆盖整个请求过程。
    func refreshCatalogAndWait() async {
        refreshCatalog()
        let deadline = Date().addingTimeInterval(15)
        while themeBusy && !Task.isCancelled && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

private enum PendingThemeDeletion: Identifiable {
    case slot(MthClient.SlotInfo)
    case file(ThemeFileEntry)

    var id: String {
        switch self {
        case .slot(let slot): return "slot-\(slot.slot)"
        case .file(let entry): return "file-\(entry.path)"
        }
    }
}

private struct ComparePickerRequest: Identifiable {
    let id = UUID()
    let source: ThemeCompareSource
}

private enum ThemeFileSheet: Identifiable {
    case detail(ThemeFileEntry)
    case share(ThemeFileEntry)

    var id: String {
        switch self {
        case .detail(let entry): return "detail-\(entry.path)"
        case .share(let entry): return "share-\(entry.path)"
        }
    }
}

struct ThemeManagerView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showThemePicker: Bool
    var onGoConnect: () -> Void = {}

    @State private var searchText = ""
    @State private var localSearchText = ""
    @State private var localSortOrder: ThemeFileSortOrder = .date
    @StateObject private var thumbnailStore = ThemeThumbnailStore()
    @State private var pendingDeletion: PendingThemeDeletion?
    @State private var renameTarget: ThemeFileEntry?
    @State private var fileSheet: ThemeFileSheet?
    @State private var validatingFileID: String?
    @State private var comparePickerRequest: ComparePickerRequest?
    @State private var showThemeMarket = UIDemo.marketDemoOpen
    @State private var showCleanOrphansConfirm = false
    @State private var batchSelecting = false
    @State private var batchSelectedPaths: Set<String> = []
    @State private var showBatchDeleteConfirm = false

    private var hasHost: Bool {
        !model.tftIP.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var usedCount: Int {
        model.catalog?.slots.filter { $0.used }.count ?? 0
    }

    private var filteredSlots: [MthClient.SlotInfo] {
        guard let catalog = model.catalog else { return [] }
        let used = catalog.slots.filter { $0.used }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return used }
        return used.filter { slot in
            slot.title.lowercased().contains(query)
                || slot.slug.lowercased().contains(query)
                || "#\(slot.slot)".contains(query)
                || "槽位 \(slot.slot)".contains(query)
        }
    }

    /// 批量已选且仍存在的条目（文件被删/刷新后选择集不留幽灵路径）。
    private var batchSelectedEntries: [ThemeFileEntry] {
        model.localThemeFiles.filter { batchSelectedPaths.contains($0.path) }
    }
    private var allFilteredBatchSelected: Bool {
        !filteredLocalThemeFiles.isEmpty
            && filteredLocalThemeFiles.allSatisfy { batchSelectedPaths.contains($0.path) }
    }

    private var filteredLocalThemeFiles: [ThemeFileEntry] {
        let filtered = ThemeFileList.filter(model.localThemeFiles, query: localSearchText)
        return ThemeFileList.sort(filtered, by: localSortOrder)
    }

    private var deletionTitle: String {
        switch pendingDeletion {
        case .slot(let slot):
            return "删除槽位 #\(slot.slot) 的主题？"
        case .file(let entry):
            return "删除本机主题文件「\(entry.fileName)」？"
        case nil:
            return "确认删除？"
        }
    }

    private var deletionMessage: Text {
        switch pendingDeletion {
        case .slot(let slot):
            return Text("将删除「\(slot.title)」(\(slot.slug), \(FileSizeText.format(slot.size)))。此操作不可撤销；如正在使用该主题，请先切回内置默认主题。")
        case .file(let entry):
            return Text("将删除 Documents/Inbox 中的 \(entry.fileName)（\(FileSizeText.format(entry.size))）。此操作不可撤销；如该文件已载入内存也会一并清除。")
        case nil:
            return Text("")
        }
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            listContent
            if let target = renameTarget {
                RenameThemeFileDialog(entry: target,
                                      existingFileNames: Set(model.localThemeFiles.map { $0.fileName }),
                                      onCancel: { renameTarget = nil },
                                      onConfirm: { newName in
                                          model.renameThemeFile(target, to: newName)
                                          renameTarget = nil
                                      })
                    .id(target.path)
                    .operationPopIn(active: renameTarget != nil)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if batchSelecting || model.batchThemeOperation != nil {
                    batchFloatingBar
                        .operationPopIn(active: batchSelecting || model.batchThemeOperation != nil)
                }
                if model.themeBusy {
                    ThemeTransferBanner()
                        .operationPopIn(active: model.themeBusy)
                }
            }
            .animation(reduceMotion ? Motion.fade
                       : Motion.standard,
                       value: batchSelecting)
            .animation(reduceMotion ? Motion.fade
                       : Motion.standard,
                       value: model.themeBusy)
            .animation(reduceMotion ? Motion.fade
                       : Motion.standard,
                       value: model.batchThemeOperation != nil)
        }
        .confirmationDialog(deletionTitle,
                            isPresented: Binding(get: { pendingDeletion != nil },
                                                 set: { if !$0 { pendingDeletion = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                Haptics.warning()
                guard let target = pendingDeletion else { return }
                switch target {
                case .slot(let slot): model.deleteSlot(slot.slot)
                case .file(let entry): model.deleteThemeFile(entry)
                }
                pendingDeletion = nil
            }
            Button("取消", role: .cancel) { pendingDeletion = nil }
        } message: {
            deletionMessage
        }
        .confirmationDialog("确认清理 MiOS 残留文件？",
                            isPresented: $showCleanOrphansConfirm,
                            titleVisibility: .visible) {
            Button("一键清理残留", role: .destructive) {
                Haptics.warning()
                model.cleanDataOrphans()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let stat = model.dataStat {
                Text("将回收未被主题槽位引用的旧 A/B 主题与 stage.tmp 残留（约 \(FileSizeText.format(stat.orphanBytes))，\(stat.orphanFiles) 项）。已安装和正在使用的主题不受影响。")
            } else {
                Text("将回收未被主题槽位引用的旧 A/B 主题与 stage.tmp 残留。已安装和正在使用的主题不受影响。")
            }
        }
        .confirmationDialog("批量删除 \(batchSelectedEntries.count) 个本机主题文件？",
                            isPresented: $showBatchDeleteConfirm, titleVisibility: .visible) {
            Button("批量删除", role: .destructive) {
                model.deleteThemeFiles(batchSelectedEntries)
                batchSelectedPaths.removeAll(); batchSelecting = false
            }
            Button("取消", role: .cancel) {}
        } message: { Text("此操作不可撤销；已载入内存的主题也会清除。") }
        .sheet(item: $comparePickerRequest) { request in
            ThemeComparePickerView(themeATitle: request.source.displayName,
                                   excludedKey: request.source.key) { picked in
                comparePickerRequest = nil
                model.openCompareSimulator(themeA: request.source, themeB: picked)
            }
            .appSheetPresentation()
        }
        .sheet(isPresented: $showThemeMarket) {
            ThemeMarketView()
                .appSheetPresentation()
        }
        .onChange(of: model.localThemeFiles) { files in
            batchSelectedPaths.formIntersection(Set(files.map(\.path)))
        }
        .sheet(isPresented: $showThemePicker) {
            DocumentPicker(
                onPick: { url in
                    showThemePicker = false
                    model.pickThemeFile(url: url)
                },
                onCancel: {
                    showThemePicker = false
                    model.log("已取消选择主题")
                },
                allowsMultipleSelection: true,
                onPickMultiple: { urls in
                    showThemePicker = false
                    model.pickThemeFiles(urls: urls)
                }
            )
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var operationAnimation: Animation {
        reduceMotion ? Motion.fade
            : Motion.expand
    }

    private func toggleBatchSelecting() {
        Haptics.selection()
        withAnimation(operationAnimation) {
            batchSelecting.toggle()
            if !batchSelecting { batchSelectedPaths.removeAll() }
        }
    }

    /// 批量浮动条：贴 tab 上方安全区；与主题传输横幅同时出现时上下堆叠，互不遮挡。
    private var batchFloatingBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: model.batchThemeOperation == nil ? "checklist" : "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.batchThemeOperation ?? "批量管理 · 已选 \(batchSelectedEntries.count) 个")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(batchFloatingSubtitle)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if model.batchThemeOperation != nil {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                        .scaleEffect(0.75)
                } else {
                    Button("完成") { toggleBatchSelecting() }
                        .font(.caption.weight(.bold))
                        .foregroundColor(Palette.toneB)
                        .frame(minWidth: 44, minHeight: 36)
                        .contentShape(Rectangle())
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("完成批量管理")
                }
            }
            if model.batchThemeOperation == nil {
                HStack(spacing: 8) {
                    AppButton(title: allFilteredBatchSelected ? "取消全选" : "全选当前列表",
                              icon: "checkmark.circle", tone: .secondary, compact: true) {
                        let filtered = Set(filteredLocalThemeFiles.map(\.path))
                        withAnimation(operationAnimation) {
                            if allFilteredBatchSelected { batchSelectedPaths.subtract(filtered) }
                            else { batchSelectedPaths.formUnion(filtered) }
                        }
                    }
                    AppButton(title: "批量删除（\(batchSelectedEntries.count)）", icon: "trash",
                              tone: .danger, filled: true, compact: true,
                              disabled: batchSelectedEntries.isEmpty) {
                        showBatchDeleteConfirm = true
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .fill(Palette.surface)
                .appCardShadow(elevated: true)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .stroke(Palette.toneB.opacity(0.38), lineWidth: 1)
        )
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }

    private var batchFloatingSubtitle: String {
        if model.batchThemeOperation != nil {
            return "操作进行中，完成后会弹出结果；可继续浏览主题"
        }
        if batchSelectedEntries.isEmpty {
            return "点任意主题卡片即可勾选，卡片按钮不会误触"
        }
        return "共 \(FileSizeText.format(batchSelectedEntries.reduce(0) { $0 + $1.size })) · 删除前会二次确认"
    }

    private var searchBar: some View {
        AppSearchField(placeholder: "搜索主题名称、slug 或槽位",
                       text: $searchText,
                       accessibilityLabel: "搜索已安装主题")
            .padding(.horizontal, Layout.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 3)
    }

    private var emptyCatalogMessage: String {
        if !hasHost {
            return "连接后看 8 个槽位与当前主题；下方市场、内置与本机主题离线也能用。"
        }
        return "当前目标 \(model.tftIP)。点「读取目录」或下拉刷新；请确认手机已加入车机热点。"
    }

    /// 未连接空状态横幅：保留足够点击区与说明，不再占整张大卡。
    private var emptyCatalogBanner: some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                Circle()
                    .fill(Palette.amber.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: hasHost ? "tray" : "antenna.radiowaves.left.and.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.amber)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("尚未读取车机主题目录")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Palette.text)
                Text(emptyCatalogMessage)
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.light()
                if hasHost { model.refreshCatalog() } else { onGoConnect() }
            } label: {
                Text(hasHost ? "读取目录" : "去连接")
                    .font(.caption.weight(.bold))
                    .foregroundColor(Palette.toneA)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .background(Capsule().fill(Palette.toneA.opacity(0.14)))
                    .overlay(Capsule().stroke(Palette.toneA.opacity(0.40), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(model.themeBusy || model.themeConflictReason != nil)
            .opacity(model.themeBusy || model.themeConflictReason != nil ? 0.45 : 1)
            .accessibilityLabel(hasHost ? "读取车机主题目录" : "前往连接车机")
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(Palette.amber.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(Palette.amber.opacity(0.34), lineWidth: 1)
        )
        .operationExpand(active: model.catalog == nil)
    }

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("主题")
                    .font(.title2.weight(.bold))
                    .foregroundColor(Palette.text)
                Text("市场、内置与本机主题")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.light()
                model.shareSheetRequest = .scan
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.caption.weight(.semibold))
                    Text("扫码导入")
                        .font(.caption.weight(.bold))
                }
                .foregroundColor(Palette.toneB)
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .background(Capsule().fill(Palette.toneB.opacity(0.12)))
                .overlay(Capsule().stroke(Palette.toneB.opacity(0.36), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("主题分享扫码导入")
            .accessibilityHint("打开后查看二维码与 HTTPS 直链说明")
        }
    }

    private var listContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                FlashGuardBanner()
                    .cardStackRow(top: 10, bottom: 2)
                    .operationExpand(active: model.flashGuardBannerText != nil
                                     || model.flashGuardResumeMessage != nil)

                pageHeader
                    .cardStackRow(top: 8, bottom: 4)

                MessageBanner(tone: .info,
                              message: FlashTransportPolicy.themeBluetoothUnsupportedMessage)
                    .cardStackRow(top: 2, bottom: 5)

                ThemeOverviewCard(showThemePicker: $showThemePicker)
                    .cardStackRow(top: 6, bottom: 5)

                ThemeMarketEntryCard { showThemeMarket = true }
                    .cardStackRow()

                if let reason = model.themeConflictReason {
                    MessageBanner(tone: .warning, message: reason)
                        .cardStackRow()
                        .operationExpand(active: model.themeConflictReason != nil)
                }

                if model.catalog != nil || model.themeFailed {
                    ThemeTransferCard()
                        .cardStackRow()
                        .id("theme-status")
                        .operationExpand(active: model.themeBusy || model.themeFailed
                                         || model.themeProgress >= 1)
                }

                if model.catalog == nil {
                    if model.themeBusy {
                        LoadingStateCard(title: "正在读取主题目录…",
                                         message: "通过 UDP/TCP 16869 查询 /data/mios，请确认已加入车机热点。")
                            .cardStackRow(top: 8, bottom: 5)
                            .operationExpand(active: model.themeBusy)
                    } else {
                        emptyCatalogBanner
                            .cardStackRow(top: 8, bottom: 5)
                    }
                }

                if let catalog = model.catalog {
                    Section {
                        searchBar

                        BuiltinSlotCard(isActive: catalog.activeSlot == MthClient.builtinSlot)
                            .cardStackRow()

                        DataCapacityCard(stat: model.dataStat,
                                         unsupported: model.dataStatUnsupported,
                                         busy: model.themeBusy || !hasHost || model.themeConflictReason != nil,
                                         onClean: { showCleanOrphansConfirm = true },
                                         onBrowse: { model.openDataFileManager() })
                            .cardStackRow()

                        if filteredSlots.isEmpty {
                            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                EmptyStateCard(icon: "tray",
                                               title: "还没有已安装的主题",
                                               message: "车机 8 个槽位均为空。可从下方「一键内置主题」上传，或导入本地 .ntm 主题包。")
                                    .cardStackRow()
                            } else {
                                EmptyStateCard(icon: "magnifyingglass",
                                               title: "没有匹配的主题",
                                               message: "未找到包含「\(searchText)」的已安装主题，请更换关键词。")
                                    .cardStackRow()
                            }
                        } else {
                            ForEach(filteredSlots) { slot in
                                ThemeSlotCard(slot: slot,
                                              isActive: catalog.activeSlot == slot.slot,
                                              busy: model.themeBusy || !hasHost || model.themeConflictReason != nil,
                                              onActivate: { model.selectSlot(slot.slot) },
                                              onDelete: { pendingDeletion = .slot(slot) })
                                    .cardStackRow()
                            }
                        }
                    } header: {
                        StickySectionHeader(title: "已安装主题",
                                            subtitle: "车机槽位 · 整卡查看状态，按钮启用或删除",
                                            icon: "list.bullet.rectangle",
                                            countText: "\(usedCount)/8") {
                            StatusBadge(text: catalog.activeSlot == MthClient.builtinSlot
                                        ? "当前内置" : "当前 #\(catalog.activeSlot)",
                                        icon: "checkmark.circle.fill", color: Palette.toneA)
                        }
                    }
                }

                Section {
                    if AppModel.availableBuiltinThemes.isEmpty {
                        EmptyStateCard(icon: "paintpalette",
                                       title: "内置主题未提供",
                                       message: "当前构建未内置 EVA / BMW / KTM 主题包，请使用本地 .ntm 导入。")
                            .cardStackRow()
                    } else {
                        ForEach(AppModel.availableBuiltinThemes) { theme in
                            BuiltinThemeCard(theme: theme,
                                             hostReady: hasHost,
                                             onCompare: {
                                                 comparePickerRequest = ComparePickerRequest(source: .builtin(theme))
                                             })
                                .cardStackRow()
                        }
                    }
                } header: {
                    StickySectionHeader(title: "一键内置主题",
                                        subtitle: "点卡片预览，按钮刷入；上传写入空槽位，不覆盖旧槽位",
                                        icon: "paintbrush.fill",
                                        countText: "\(AppModel.availableBuiltinThemes.count) 个")
                        .id("theme-builtin")
                }

                Section {
                    LocalThemeFilesToolbarCard(searchText: $localSearchText,
                                               sortOrder: $localSortOrder)
                        .cardStackRow()

                    if model.localThemeFilesLoading && model.localThemeFiles.isEmpty {
                        LoadingStateCard(title: "正在扫描本机主题文件…",
                                         message: "后台读取 Documents（含 Inbox）并校验 NTM1 包头与 CRC32。")
                            .cardStackRow()
                            .operationExpand(active: model.localThemeFilesLoading)
                    } else if model.localThemeFiles.isEmpty {
                        EmptyStateCard(icon: "doc.badge.plus",
                                       title: "还没有本机 .ntm 主题",
                                       message: "点页面上方主题管理卡里的「导入 .ntm 文件」从「文件」App 导入（可多选）；也可以把 .ntm 通过 AirDrop 或「文件」App 放入「我的 iPhone → MIOS Flasher」（含 Inbox），再点刷新。导入后会立即显示在这里并给出校验结果。",
                                       tint: Palette.toneB)
                            .cardStackRow()
                    } else if filteredLocalThemeFiles.isEmpty {
                        EmptyStateCard(icon: "magnifyingglass",
                                       title: "没有匹配的主题文件",
                                       message: "未找到包含「\(localSearchText)」的 .ntm 文件，请更换名称或 slug 关键词。")
                            .cardStackRow()
                    } else {
                        ForEach(filteredLocalThemeFiles) { entry in
                          ZStack(alignment: .topTrailing) {
                            LocalThemeFileCard(entry: entry,
                                               thumbnailStore: thumbnailStore,
                                               busy: model.themeBusy,
                                               uploadDisabled: !hasHost || model.themeBusy || model.themeConflictReason != nil,
                                               validating: validatingFileID == entry.path,
                                               onOneTap: { model.enableThemeOneTap(file: entry) },
                                               onUpload: { model.uploadThemeFile(entry) },
                                               onPreview: { model.openSimulator(file: entry, autoPlayTour: true) },
                                               onSimulate: { model.openSimulator(file: entry) },
                                               onCompare: { comparePickerRequest = ComparePickerRequest(source: .file(entry)) },
                                               onValidate: { validateThemeFile(entry) },
                                               onHealthCheck: { model.runHealthCheck(file: entry) },
                                               onExportVideo: { model.exportTourVideo(file: entry) },
                                               onShareLink: { model.openThemeShare(entry: entry) },
                                               onRename: { renameTarget = entry },
                                               onShare: { fileSheet = .share(entry) },
                                               onDelete: { pendingDeletion = .file(entry) })
                            if batchSelecting {
                                Color.clear
                                    .contentShape(RoundedRectangle(cornerRadius: Layout.slotRadius,
                                                                   style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Layout.slotRadius,
                                                         style: .continuous)
                                            .stroke(batchSelectedPaths.contains(entry.path)
                                                    ? Palette.toneB : Color.clear, lineWidth: 2))
                                    .onTapGesture {
                                        Haptics.selection()
                                        withAnimation(operationAnimation) {
                                            if batchSelectedPaths.contains(entry.path) {
                                                batchSelectedPaths.remove(entry.path)
                                            } else {
                                                batchSelectedPaths.insert(entry.path)
                                            }
                                        }
                                    }
                                    .accessibilityLabel("批量管理选择 \(entry.fileName)")
                                    .accessibilityValue(batchSelectedPaths.contains(entry.path)
                                                        ? "已选" : "未选")
                                Image(systemName: batchSelectedPaths.contains(entry.path)
                                      ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundColor(batchSelectedPaths.contains(entry.path)
                                                     ? Palette.toneB : Palette.muted)
                                    .padding(Layout.rowPadding)
                                    .scaleEffect(batchSelectedPaths.contains(entry.path) && !reduceMotion ? 1.08 : 1)
                                    .animation(operationAnimation,
                                               value: batchSelectedPaths.contains(entry.path))
                                    .allowsHitTesting(false)
                            }
                          }
                                .cardStackRow()
                        }
                    }
                } header: {
                    StickySectionHeader(title: "本机主题文件",
                                        subtitle: "点卡片预览，按钮刷入，⋯ 更多操作",
                                        icon: "folder.fill",
                                        countText: "\(model.localThemeFiles.count) 个") {
                        if !model.localThemeFiles.isEmpty {
                            Button(action: toggleBatchSelecting) {
                                HStack(spacing: 4) {
                                    Image(systemName: batchSelecting ? "checkmark" : "checklist")
                                        .font(.caption2.weight(.bold))
                                    Text(batchSelecting ? "完成" : "批量管理")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundColor(Palette.toneB)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(Capsule().fill(Palette.toneB.opacity(0.12)))
                                .overlay(Capsule().stroke(Palette.toneB.opacity(0.36), lineWidth: 1))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PressableButtonStyle())
                            .disabled(model.batchThemeOperation != nil)
                            .opacity(model.batchThemeOperation != nil ? 0.45 : 1)
                            .accessibilityLabel(batchSelecting ? "完成批量管理" : "批量管理本机主题，可多选删除")
                        }
                    }
                    .id("local-theme-files")
                }

                Color.clear
                    .frame(height: 1)
                    .cardStackRow(top: 0, bottom: 0)
                    .accessibilityHidden(true)
                    .id("theme-end")

                Color.clear
                    .frame(height: Layout.tabBarClearance + (batchSelecting ? 72 : 0))
                    .cardStackRow(top: 0, bottom: 0)
                    .accessibilityHidden(true)
                    .id("theme-end-spacer")
                    .animation(operationAnimation, value: batchSelecting)
              }
              // 搜索/筛选/增删时列表平滑重排，不整页跳变。
              .animation(reduceMotion ? Motion.fade
                         : Motion.standard,
                         value: filteredSlots.map(\.slot))
              .animation(reduceMotion ? Motion.fade
                         : Motion.standard,
                         value: filteredLocalThemeFiles.map(\.path))
            }
            .background(Palette.bg)
            .appScrollDismissKeyboard()
            .refreshable {
                await model.refreshCatalogAndWait()
                Haptics.success()
            }
            .sheet(item: $fileSheet) { sheet in
                switch sheet {
                case .detail(let entry):
                    ThemeValidationDetailView(entry: entry)
                        .appSheetPresentation()
                case .share(let entry):
                    ShareSheet(items: [entry.url])
                }
            }
            .onChange(of: model.themeFailed) { failed in
                guard failed else { return }
                withAnimation(operationAnimation) {
                    proxy.scrollTo("theme-status", anchor: .top)
                }
            }
            .onAppear {
                model.preloadThemeMarketCache()
                if let anchor = UIDemo.initialThemeScrollAnchor {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        proxy.scrollTo(anchor, anchor: .top)
                    }
                }
                if let detailMode = UIDemo.initialValidationDetail {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        let candidates = model.localThemeFiles
                        let entry: ThemeFileEntry?
                        switch detailMode {
                        case "invalid": entry = candidates.first { !$0.isValid }
                        case "valid": entry = candidates.first { $0.isValid }
                        default: entry = candidates.first
                        }
                        if let entry = entry {
                            fileSheet = .detail(entry)
                        }
                    }
                }
            }
        }
    }

    private func validateThemeFile(_ entry: ThemeFileEntry) {
        guard validatingFileID == nil else { return }
        validatingFileID = entry.path
        Task { @MainActor in
            let updated = await model.revalidateThemeFile(entry)
            validatingFileID = nil
            fileSheet = .detail(updated)
        }
    }
}

// MARK: - Theme market entry

/// 主题市场入口：沿用原版 IPA 的浅青卡面、深青图标与描边，置于分享卡之前；
/// 主题数/新上架角标来自预载的落盘缓存索引，进主题页即可见，不等打开市场。
private struct ThemeMarketEntryCard: View {
    @EnvironmentObject private var model: AppModel
    var onOpen: () -> Void

    private var freshCount: Int {
        model.marketNewEntryIDs.count + model.marketUpdatedEntryIDs.count
    }

    private var subtitle: String {
        guard let index = model.marketIndex else {
            return "浏览社区主题，模拟器预览后导入或一键刷入"
        }
        if let updatedAt = index.updatedAt, !updatedAt.isEmpty {
            return "更新于 \(updatedAt) · 点按浏览"
        }
        return "点按浏览全部社区主题"
    }

    var body: some View {
        Button {
            Haptics.light()
            onOpen()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "storefront.fill")
                    .font(.headline.weight(.bold))
                    .foregroundColor(Palette.onFill)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(LinearGradient(colors: [Palette.toneA, Palette.toneB],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("主题市场")
                            .font(.headline.weight(.bold))
                            .foregroundColor(Palette.text)
                        if freshCount > 0 {
                            Text("\(freshCount) 新")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(Palette.toneA)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Palette.toneA.opacity(0.16)))
                        }
                    }
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                if model.marketLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Palette.toneB)
                } else if let index = model.marketIndex {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(index.themes.count)")
                            .font(.headline.weight(.bold))
                            .foregroundColor(Palette.toneA)
                        Text("个主题")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(Palette.toneB)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.toneA.opacity(0.18), Palette.surface,
                                                  Palette.toneB.opacity(0.18)],
                                         startPoint: .leading, endPoint: .trailing))
            )
            .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .stroke(LinearGradient(colors: [Palette.toneA.opacity(0.55),
                                                Palette.toneB.opacity(0.55)],
                                       startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1.5))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var text = "主题市场"
        if let index = model.marketIndex {
            text += "，共 \(index.themes.count) 个社区主题"
        }
        if freshCount > 0 {
            text += "，\(freshCount) 个新上架或更新"
        }
        return text + "，点按打开"
    }
}

// MARK: - Overview

struct ThemeOverviewCard: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showThemePicker: Bool

    private var hasHost: Bool {
        !model.tftIP.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var activeLabel: String {
        guard let catalog = model.catalog else { return "—" }
        return catalog.activeSlot == MthClient.builtinSlot ? "内置" : "#\(catalog.activeSlot)"
    }

    private var usedCount: Int {
        model.catalog?.slots.filter { $0.used }.count ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(Palette.toneA.opacity(0.16))
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.toneA)
                }
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        DualToneMark(height: 18)
                        Text("主题管理")
                            .font(.headline)
                            .foregroundColor(Palette.text)
                    }
                    Text("MTH1 / NTM1 · TCP 或 UDP 16869 · 8 槽位 · 单包上限 1 MB")
                        .font(.footnote)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if let catalog = model.catalog {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        StatusBadge(text: "激活: \(activeLabel)", icon: "checkmark.circle.fill", color: Palette.toneA, filled: true)
                        StatusBadge(text: "已用 \(usedCount)/8", icon: "square.grid.2x2", color: Palette.toneB)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) {
                        StatusBadge(text: "seq \(catalog.seq)", icon: "number", color: Palette.textSecondary)
                        StatusBadge(text: "上限 \(catalog.maxThemeBytes / 1024) KB", icon: "internaldrive", color: Palette.textSecondary)
                        Spacer(minLength: 0)
                    }
                }

                AdaptiveActionRow {
                    AppButton(title: model.themeBusy ? "通信中..." : "刷新目录",
                              icon: "arrow.clockwise", tone: .accent, filled: true,
                              disabled: model.themeBusy || model.themeConflictReason != nil) {
                        model.refreshCatalog()
                    }
                    AppButton(title: "导入 .ntm 文件", icon: "square.and.arrow.down", tone: .neutral) {
                        model.log("正在打开系统文件选择器…")
                        showThemePicker = true
                    }
                }

                AppButton(title: catalog.activeSlot == MthClient.builtinSlot ? "当前已是内置默认主题" : "切回内置默认主题",
                          icon: "arrow.uturn.backward",
                          tone: .warning,
                          filled: catalog.activeSlot != MthClient.builtinSlot,
                          disabled: model.themeBusy || catalog.activeSlot == MthClient.builtinSlot || model.themeConflictReason != nil) {
                    model.selectBuiltinTheme()
                }
            } else if hasHost {
                AdaptiveActionRow {
                    AppButton(title: model.themeBusy ? "通信中..." : "刷新目录",
                              icon: "arrow.clockwise", tone: .accent, filled: true,
                              disabled: model.themeBusy || model.themeConflictReason != nil) {
                        model.refreshCatalog()
                    }
                    AppButton(title: "导入 .ntm 文件", icon: "square.and.arrow.down", tone: .neutral) {
                        model.log("正在打开系统文件选择器…")
                        showThemePicker = true
                    }
                }
            } else {
                // 未连接：离线可用的导入为主按钮；刷新置灰并写明原因，不让人猜。
                AdaptiveActionRow {
                    AppButton(title: "导入 .ntm 文件", icon: "square.and.arrow.down",
                              tone: .accent, filled: true) {
                        model.log("正在打开系统文件选择器…")
                        showThemePicker = true
                    }
                    AppButton(title: "刷新目录\n连接后可用",
                              icon: "arrow.clockwise", tone: .neutral,
                              disabled: true,
                              accessibilityLabel: "刷新目录，连接车辆后可用") {
                        model.refreshCatalog()
                    }
                }
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .fill(Palette.surface)
                .appCardShadow()
        )
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }
}

// MARK: - Transfer status

struct ThemeTransferCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if model.themeFailed {
                let unverified = model.themeStage.contains("核验不一致")
                    || model.themeStage.contains("已上传到槽位")
                    || model.themeStage.contains("已上传但未确认")
                    || model.themeStage.contains("试跑未转正")
                MessageBanner(tone: unverified ? .warning : .error,
                              message: model.themeStage,
                              title: unverified ? "[试跑未转正] 主题已上传但未确认启用" : "主题操作未完成",
                              guidance: guidance)
            } else if model.themeBusy {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                            .scaleEffect(0.8)
                        Text(model.themeStage)
                            .font(.footnote.weight(.medium))
                            .foregroundColor(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    ProgressView(value: min(max(model.themeProgress, 0), 1))
                        .animation(Motion.standard, value: min(max(model.themeProgress, 0), 1))
                        .tint(Palette.toneB)
                    Text("\(Int((model.themeProgress * 100).rounded()))%")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                }
                .padding(Layout.panelPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.toneB.opacity(0.09)))
                .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.toneB.opacity(0.30), lineWidth: 1))
            } else if model.themeProgress >= 1 && model.themeStage.contains("成功") {
                MessageBanner(tone: .success, message: model.themeStage)
            } else {
                StatusRow(text: model.themeStage, color: Palette.toneB, icon: "arrow.left.arrow.right")
            }
        }
        .operationExpand(active: model.themeBusy || model.themeFailed || model.themeProgress >= 1)
    }

    private var guidance: String {
        let stage = model.themeStage
        if stage.contains("超过") || stage.contains("上限") {
            return "下一步：请选择不超过车机单包上限的 .ntm 主题包后重试。"
        }
        if stage.contains("核验不一致") || stage.contains("已上传到槽位") || stage.contains("已上传但未确认") || stage.contains("试跑未转正") {
            return "下一步：[试跑未转正] 主题可能已写入槽位但尚未确认启用。点「刷新目录」核对当前槽位并手动启用，或重新点「一键启用」。"
        }
        if stage.contains("连接") || stage.contains("16869") || stage.contains("UDP") || stage.contains("TCP") {
            return "下一步：确认已加入车机热点，并在「刷机」页点「测试连通」确认 IP/端口可达；若刚刷完固件，请重新读取 Wi-Fi 参数后再试。"
        }
        return "下一步：检查车机热点连接是否稳定后重试；详细错误可在「日志」页查看。"
    }
}

struct ThemeTransferBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                    .scaleEffect(0.8)
                Text(model.themeStage)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(Palette.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("\(Int((model.themeProgress * 100).rounded()))%")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundColor(Palette.toneB)
                    .smoothPercentText()
                    .animation(Motion.standard, value: model.themeProgress)
            }
            ProgressView(value: min(max(model.themeProgress, 0), 1))
                .tint(Palette.toneB)
                .animation(Motion.standard, value: model.themeProgress)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Layout.floatingRadius, style: .continuous)
                .fill(Palette.surface)
                .appCardShadow(elevated: true)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.floatingRadius, style: .continuous)
                .stroke(Palette.toneB.opacity(0.40), lineWidth: 1)
        )
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - /data capacity

private struct DataCapacityCard: View {
    let stat: MthClient.FsStat?
    let unsupported: Bool
    let busy: Bool
    var onClean: () -> Void
    var onBrowse: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.toneA)
                Text("/data 分区容量")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                if let stat {
                    Text("剩余 \(FileSizeText.format(stat.freeBytes))")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.textSecondary)
                }
            }
            if let stat {
                ProgressView(value: stat.usedFraction)
                    .animation(Motion.standard, value: stat.usedFraction)
                    .tint(stat.usedFraction > 0.9 ? Palette.red : Palette.toneA)
                Text("总容量 \(FileSizeText.format(stat.totalBytes)) · 已用 \(FileSizeText.format(stat.usedBytes)) (\(Int((stat.usedFraction * 100).rounded()))%) · MiOS 占用 \(FileSizeText.format(stat.miosBytes)) (\(stat.miosFiles) 项)")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if stat.orphanFiles > 0 || stat.orphanBytes > 0 {
                    HStack(spacing: 8) {
                        Text("可清理残留 \(FileSizeText.format(stat.orphanBytes)) (\(stat.orphanFiles) 项)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Spacer(minLength: 0)
                        Button("一键清理") { onClean() }
                            .font(.caption.weight(.semibold))
                            .disabled(busy)
                    }
                } else {
                    Text("无旧 A/B 主题或 stage.tmp 残留")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                }
            } else if unsupported {
                Text("当前车机固件不支持 /data 容量统计与残留清理，升级至 v\(FirmwareCatalog.bundledVersion) 后可用。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("刷新主题目录后显示容量。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            }
            AppButton(title: "文件管理（浏览 /data）", icon: "folder.fill",
                      tone: .secondary, compact: true, expand: false,
                      disabled: busy) {
                onBrowse()
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .fill(Palette.surface)
                .appCardShadow()
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
    }
}

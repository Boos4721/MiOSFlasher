import SwiftUI
import MiOSFlasherCore

/// 主题市场：搜索、筛选/排序、双列网格；详情可预览、导入、一键刷入。
struct ThemeMarketView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var selectedEntry: ThemeMarketEntry?
    /// 长按卡片放大预览：只看图不进详情，点任意处/关闭按钮收起。
    @State private var enlargedPreview: EnlargedMarketPreview?
    @State private var showSubmit = false
    @State private var filter: MarketFilter = .all
    @State private var sort: MarketSort = .recommended

    private enum MarketFilter: String, CaseIterable {
        case all = "全部"
        case new = "新上架"
        case updated = "已更新"
        case installed = "已导入"
    }

    private enum MarketSort: String, CaseIterable {
        case recommended = "推荐"
        case name = "名称"
        case sizeAsc = "体积小→大"
        case sizeDesc = "体积大→小"
    }

    private var searchedEntries: [ThemeMarketEntry] {
        ThemeMarketSearch.filter(model.marketIndex?.themes ?? [], query: searchText)
    }

    private func matches(_ entry: ThemeMarketEntry, _ filter: MarketFilter) -> Bool {
        switch filter {
        case .all: return true
        case .new: return model.marketNewEntryIDs.contains(entry.id)
        case .updated: return model.marketUpdatedEntryIDs.contains(entry.id)
        case .installed: return model.marketEntryInstalled(entry) != nil
        }
    }

    private var displayedEntries: [ThemeMarketEntry] {
        let filtered = searchedEntries.filter { matches($0, filter) }
        switch sort {
        case .recommended: return filtered
        case .name: return filtered.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .sizeAsc: return filtered.sorted { $0.size < $1.size }
        case .sizeDesc: return filtered.sorted { $0.size > $1.size }
        }
    }

    private func count(for filter: MarketFilter) -> Int {
        searchedEntries.filter { matches($0, filter) }.count
    }

    var body: some View {
        NavigationView {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    LazyVStack(spacing: 12, pinnedViews: [.sectionHeaders]) {
                        heroCard
                            .padding(.horizontal, Layout.screenPadding)
                        VStack(spacing: 8) { banners }
                            .padding(.horizontal, Layout.screenPadding)
                        Section {
                            content
                                .padding(.horizontal, Layout.screenPadding)
                        } header: {
                            VStack(spacing: 8) {
                                searchBar
                                filterBar
                            }
                            .padding(.horizontal, Layout.screenPadding)
                            .padding(.top, 8)
                            .padding(.bottom, 8)
                            .background(Palette.bg.opacity(0.96))
                            .overlay(alignment: .bottom) { DualToneRule(opacity: 0.28) }
                        }
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                    .animation(Motion.standard,
                               value: model.marketLoading)
                }
                .appScrollDismissKeyboard()
                .refreshable {
                    Haptics.light()
                    model.refreshThemeMarketIndex(force: true)
                }
                if let enlargedPreview {
                    enlargedPreviewOverlay(enlargedPreview)
                        .transition(reduceMotion ? .opacity
                                    : .opacity.combined(with: .scale(scale: 0.92)))
                        .zIndex(10)
                }
            }
            .animation(reduceMotion ? Motion.fade : Motion.expand,
                       value: enlargedPreview?.id)
            .navigationTitle("主题市场")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { Haptics.selection(); dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Haptics.light()
                        model.refreshThemeMarketIndex(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.marketLoading)
                    .accessibilityLabel("刷新市场索引")
                }
            }
            .sheet(item: $selectedEntry) { entry in
                ThemeMarketDetailView(entry: entry)
                    .appSheetPresentation()
            }
            .sheet(isPresented: $showSubmit) {
                ThemeMarketSubmitView()
                    .appSheetPresentation()
            }
        }
        .onAppear { model.openThemeMarket() }
    }

    // MARK: 长按放大预览

    private func enlargedPreviewOverlay(_ preview: EnlargedMarketPreview) -> some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture { closeEnlargedPreview() }
                .accessibilityLabel("关闭放大预览")
                .accessibilityAddTraits(.isButton)
            VStack(spacing: 12) {
                Group {
                    if let image = preview.image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(854.0 / 480.0, contentMode: .fit)
                    } else {
                        ZStack {
                            SkeletonBlock(cornerRadius: 0)
                            VStack(spacing: 6) {
                                Image(systemName: "photo")
                                    .font(.title3)
                                Text("预览图加载中")
                                    .font(.caption)
                            }
                            .foregroundColor(Palette.textSecondary)
                        }
                        .aspectRatio(854.0 / 480.0, contentMode: .fit)
                    }
                }
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.25), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.45), radius: 18, x: 0, y: 8)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview.entry.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                        Text("\(preview.entry.author) · 固件 \(preview.entry.firmware) · \(preview.entry.sizeLabel)")
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.75))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        closeEnlargedPreview()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(Color.white.opacity(0.9))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("关闭放大预览")
                }
                Text("点任意处关闭 · 点按卡片进详情")
                    .font(.caption2)
                    .foregroundColor(Color.white.opacity(0.6))
            }
            .padding(Layout.screenPadding)
            .onTapGesture { closeEnlargedPreview() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("放大预览 \(preview.entry.name)，作者 \(preview.entry.author)")
    }

    private func closeEnlargedPreview() {
        Haptics.selection()
        withAnimation(reduceMotion ? Motion.fade : Motion.expand) {
            enlargedPreview = nil
        }
    }

    // MARK: 头图 + 投稿

    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 150, height: 150)
                .offset(x: 46, y: -64)
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 86, height: 86)
                .offset(x: -6, y: -30)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "storefront.fill")
                        .font(.title3.weight(.bold))
                    Text("社区主题市场")
                        .font(.title3.weight(.bold))
                    Spacer()
                    if model.marketLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Palette.onFill)
                    }
                }
                Text(heroSubtitle)
                    .font(.subheadline)
                    .opacity(0.88)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.light()
                    showSubmit = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "paperplane.fill")
                            .font(.footnote.weight(.semibold))
                        Text("提交我的主题")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundColor(Palette.toneB)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.white))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("提交我的主题，打开一键投稿")
            }
            .foregroundColor(Palette.onFill)
            .padding(Layout.screenPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .fill(LinearGradient(colors: [Palette.toneB, Palette.toneB.opacity(0.72), Palette.toneA.opacity(0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous))
        .shadow(color: Palette.toneB.opacity(0.35), radius: 14, x: 0, y: 6)
    }

    private var heroSubtitle: String {
        guard let index = model.marketIndex else {
            return "浏览社区主题，模拟器预览后导入或一键刷入；也可投稿你的主题上架。"
        }
        var text = "共 \(index.themes.count) 个主题 · 索引更新于 \(index.updatedAt)"
        let fresh = model.marketNewEntryIDs.count + model.marketUpdatedEntryIDs.count
        if fresh > 0 { text += " · \(fresh) 个新上架/更新" }
        return text
    }

    // MARK: 搜索 + 筛选/排序

    private var searchBar: some View {
        AppSearchField(placeholder: "搜索主题名称、作者或简介",
                       text: $searchText,
                       accessibilityLabel: "搜索市场主题")
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MarketFilter.allCases, id: \.self) { item in
                        filterChip(item)
                    }
                }
                .padding(.vertical, 2)
            }
            Menu {
                ForEach(MarketSort.allCases, id: \.self) { item in
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.standard) { sort = item }
                    } label: {
                        if sort == item {
                            Label(item.rawValue, systemImage: "checkmark")
                        } else {
                            Text(item.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption.weight(.semibold))
                    Text(sort.rawValue)
                        .font(.caption.weight(.semibold))
                }
                .foregroundColor(Palette.toneB)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Capsule().fill(Palette.toneB.opacity(0.12)))
            }
            .accessibilityLabel("排序方式，当前\(sort.rawValue)")
        }
    }

    private func filterChip(_ item: MarketFilter) -> some View {
        let selected = filter == item
        return Button {
            Haptics.selection()
            withAnimation(Motion.standard) { filter = item }
        } label: {
            Text("\(item.rawValue) \(count(for: item))")
                .font(.caption.weight(.semibold))
                .foregroundColor(selected ? Palette.onFill : Palette.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? Palette.toneB : Palette.surface))
                .overlay(Capsule().stroke(selected ? Color.clear : Palette.border, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("筛选\(item.rawValue)，共\(count(for: item))个")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 状态横幅

    @ViewBuilder
    private var banners: some View {
        if model.marketLoading && model.marketIndex != nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在刷新市场索引…")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                Spacer()
            }
        }
        if model.marketOffline {
            MessageBanner(tone: .warning,
                          message: "当前离线或刷新失败，显示的是缓存索引\(fetchedAtSuffix)。联网后下拉刷新。")
                .operationExpand(active: model.marketOffline)
        }
        if let notice = model.marketNotice {
            MessageBanner(tone: .success, message: notice)
                .operationExpand(active: model.marketNotice != nil)
        }
        if !model.remoteConfig.market.notice.isEmpty {
            MessageBanner(tone: .info, message: model.remoteConfig.market.notice)
        }
        if let error = model.marketError {
            MessageBanner(tone: .error, message: error)
                .operationExpand(active: model.marketError != nil)
        }
    }

    private var fetchedAtSuffix: String {
        guard let date = model.marketFetchedAt else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return "（更新于 \(formatter.string(from: date))）"
    }

    // MARK: 主题网格

    @ViewBuilder
    private var content: some View {
        if model.marketIndex == nil && model.marketLoading {
            VStack(spacing: 12) {
                LoadingStateCard(title: "正在加载主题市场…",
                                 message: "多域名并行拉取索引，任一成功即显示。")
                // 骨架网格与真实双列卡同尺寸，索引到达时不跳变。
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)],
                          spacing: 12) {
                    ForEach(0..<6, id: \.self) { _ in
                        ThemeMarketCardSkeleton()
                    }
                }
                .accessibilityHidden(true)
            }
        } else if model.marketIndex == nil {
            EmptyStateCard(icon: "storefront",
                           title: "市场索引未加载",
                           message: "首次使用主题市场需联网拉取主题列表：索引拉取失败且本机没有缓存。请联网后重试；主题也可通过分享二维码或本机文件导入。",
                           tint: Palette.toneB,
                           actionTitle: "重新加载",
                           actionIcon: "arrow.clockwise",
                           actionDisabled: model.marketLoading,
                           action: { model.refreshThemeMarketIndex(force: true) })
        } else if displayedEntries.isEmpty {
            EmptyStateCard(icon: "magnifyingglass",
                           title: "没有匹配的主题",
                           message: emptyMessage,
                           actionTitle: filter == .all && searchText.isEmpty ? nil : "清除筛选",
                           actionIcon: "xmark.circle",
                           action: {
                               searchText = ""
                               filter = .all
                           })
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                GridItem(.flexible(), spacing: 12)],
                      spacing: 12) {
                ForEach(displayedEntries) { entry in
                    ThemeMarketCard(entry: entry,
                                    installed: model.marketEntryInstalled(entry) != nil,
                                    downloading: model.marketDownloadingID == entry.id,
                                    badge: model.marketNewEntryIDs.contains(entry.id) ? "新"
                                        : (model.marketUpdatedEntryIDs.contains(entry.id) ? "已更新" : nil),
                                    onOpen: {
                                        // 长按放大后松手的点按不进详情，避免误触。
                                        guard enlargedPreview == nil else { return }
                                        selectedEntry = entry
                                    },
                                    onLongPress: { image in
                                        Haptics.light()
                                        withAnimation(reduceMotion ? Motion.fade : Motion.expand) {
                                            enlargedPreview = EnlargedMarketPreview(entry: entry,
                                                                                    image: image)
                                        }
                                    })
                }
            }
            .animation(Motion.expand, value: displayedEntries.map(\.id))
        }
    }

    private var emptyMessage: String {
        if !searchText.isEmpty {
            return "未找到包含「\(searchText)」的\(filter == .all ? "" : filter.rawValue)主题，请更换关键词或清除筛选。"
        }
        return "当前筛选下暂无主题。"
    }
}

private struct EnlargedMarketPreview: Identifiable {
    let entry: ThemeMarketEntry
    let image: UIImage?
    var id: String { entry.id }
}

private struct ThemeMarketCard: View {
    let entry: ThemeMarketEntry
    let installed: Bool
    let downloading: Bool
    var badge: String? = nil
    var onOpen: () -> Void
    var onLongPress: (UIImage?) -> Void = { _ in }
    @StateObject private var previewLoader = MarketPreviewImageLoader()

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                preview
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 38, alignment: .topLeading)
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle")
                            .font(.caption2)
                        Text(entry.author)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    HStack(spacing: 5) {
                        MarketMetaChip(text: "固件 \(entry.firmware)", compact: true)
                        MarketMetaChip(text: entry.sizeLabel, compact: true)
                        if let sourceBadge = entry.source.badgeText {
                            MarketMetaChip(text: sourceBadge, tone: Palette.toneB, compact: true)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .appCardShadow()
        }
        .buttonStyle(CardPressableButtonStyle())
        .onLongPressGesture(minimumDuration: 0.45) {
            onLongPress(previewLoader.image)
        }
        .accessibilityLabel("市场主题 \(entry.name)，作者 \(entry.author)\(installed ? "，已导入" : "")，长按放大预览")
        .accessibilityAction(named: "放大预览") {
            onLongPress(previewLoader.image)
        }
        .animation(Motion.fade, value: previewLoader.image == nil)
        .onAppear { previewLoader.load(entry: entry) }
        .onDisappear { previewLoader.cancel() }
    }

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let image = previewLoader.image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(854.0 / 480.0, contentMode: .fill)
                        .transition(.opacity)
                } else {
                    ZStack {
                        SkeletonBlock(cornerRadius: 0)
                        Image(systemName: "photo")
                            .foregroundColor(Palette.textSecondary)
                    }
                    .aspectRatio(854.0 / 480.0, contentMode: .fit)
                }
            }
            .frame(maxWidth: .infinity)
            .clipped()

            HStack(spacing: 5) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Palette.toneA))
                }
                Spacer()
                if downloading {
                    ProgressView()
                        .controlSize(.small)
                        .padding(5)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                        .tint(.white)
                } else if installed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white, Palette.green)
                        .shadow(color: Color.black.opacity(0.35), radius: 3, x: 0, y: 1)
                }
            }
            .padding(7)
        }
        .clipShape(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous))
    }
}


/// 市场卡骨架：与真实卡同布局（预览图 + 标题两行 + 作者 + chips），加载完成不跳变。
private struct ThemeMarketCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonBlock(cornerRadius: 0)
                .aspectRatio(854.0 / 480.0, contentMode: .fit)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock().frame(height: 14)
                SkeletonBlock().frame(width: 72, height: 14)
                SkeletonBlock().frame(width: 88, height: 11)
                HStack(spacing: 5) {
                    SkeletonBlock(cornerRadius: Layout.microRadius).frame(width: 52, height: 16)
                    SkeletonBlock(cornerRadius: Layout.microRadius).frame(width: 44, height: 16)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous))
    }
}

private struct ThemeMarketDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let entry: ThemeMarketEntry
    @StateObject private var previewLoader = MarketPreviewImageLoader()

    private var downloading: Bool { model.marketDownloadingID == entry.id }
    private var installed: Bool { model.marketEntryInstalled(entry) != nil }

    var body: some View {
        NavigationView {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        preview
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(entry.name)
                                    .font(.title3.weight(.bold))
                                    .foregroundColor(Palette.text)
                                if let sourceBadge = entry.source.badgeText {
                                    MarketBadge(text: sourceBadge, tone: Palette.toneB)
                                }
                                if installed {
                                    MarketBadge(text: "已导入", tone: Palette.green)
                                }
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    MarketMetaChip(icon: "person.crop.circle", text: entry.author)
                                    MarketMetaChip(icon: "tag", text: "v\(entry.version)")
                                    MarketMetaChip(icon: "cpu", text: "固件 \(entry.firmware)")
                                    MarketMetaChip(icon: "internaldrive", text: entry.sizeLabel)
                                    MarketMetaChip(icon: "doc.text", text: entry.license)
                                }
                                .padding(.vertical, 1)
                            }
                        }
                        if !entry.description.isEmpty {
                            Text(entry.description)
                                .font(.subheadline)
                                .foregroundColor(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let notice = model.marketNotice {
                            MessageBanner(tone: .success, message: notice)
                                .operationExpand(active: model.marketNotice != nil)
                        }
                        if let error = model.marketError {
                            MessageBanner(tone: .error, message: error)
                                .operationExpand(active: model.marketError != nil)
                        }

                        VStack(spacing: 9) {
                            primaryButton(title: model.vehicleConnectedForOneTap ? "一键刷入车机" : "连接后一键刷入",
                                          icon: "bolt.horizontal.circle.fill",
                                          disabled: !model.vehicleConnectedForOneTap,
                                          action: { model.downloadMarketTheme(entry, action: .flash) })
                            HStack(spacing: 9) {
                                secondaryButton(title: "模拟器预览",
                                                icon: "play.rectangle.fill",
                                                action: { model.downloadMarketTheme(entry, action: .preview) })
                                secondaryButton(title: installed ? "已导入主题库" : "导入主题库",
                                                icon: "square.and.arrow.down.fill",
                                                disabled: installed,
                                                action: { model.downloadMarketTheme(entry, action: .import) })
                            }
                        }

                        if downloading {
                            VStack(alignment: .leading, spacing: 5) {
                                ProgressView(value: model.marketDownloadProgress ?? 0)
                                    .progressViewStyle(.linear)
                                    .tint(Palette.toneB)
                                    .animation(Motion.standard, value: model.marketDownloadProgress ?? 0)
                                Text("多域名竞速下载中 \(Int(((model.marketDownloadProgress ?? 0) * 100).rounded()))%\(model.marketDownloadSpeedLabel.map { " · \($0)" } ?? "") · 先到且校验通过的链胜出")
                                    .font(.caption)
                                    .foregroundColor(Palette.textSecondary)
                            }
                            .padding(Layout.panelPadding)
                            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
                            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                            .operationExpand(active: downloading)
                        }

                        if !model.vehicleConnectedForOneTap {
                            Text("还没连接车辆：一键刷入需先在刷机页连接车机；现在可先模拟器预览或导入主题库。")
                                .font(.caption)
                                .foregroundColor(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("下载后先校验 SHA-256 / CRC32 / NTM 包结构，校验不过不会导入。一键刷入会先做只读车辆体检，确认后才上传启用。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.sha256.isEmpty
                                 ? "SHA-256 社区索引未提供（下载后仍校验 NTM 包结构）"
                                 : "SHA-256 \(String(entry.sha256.prefix(16)))…")
                            Text(entry.crc32.isEmpty
                                 ? "\(entry.size) B"
                                 : "CRC32 \(entry.crc32) · \(entry.size) B")
                        }
                        .font(.caption2.monospaced())
                        .foregroundColor(Palette.muted)
                    }
                    .padding(Layout.screenPadding)
                }
            }
            .navigationTitle("主题详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .onAppear { previewLoader.load(entry: entry) }
        .onDisappear { previewLoader.cancel() }
    }

    @ViewBuilder
    private var preview: some View {
        Group {
            if let image = previewLoader.image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(854.0 / 480.0, contentMode: .fit)
            } else {
                ZStack {
                    SkeletonBlock(cornerRadius: 0)
                    ProgressView()
                }
                .aspectRatio(854.0 / 480.0, contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .appCardShadow()
    }

    private func primaryButton(title: String,
                               icon: String,
                               disabled: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if downloading {
                    ProgressView().controlSize(.small).tint(Palette.onFill)
                } else {
                    Image(systemName: icon).font(.subheadline.weight(.semibold))
                }
                Text(downloading ? "下载中 \(Int(((model.marketDownloadProgress ?? 0) * 100).rounded()))%…" : title)
                    .font(.subheadline.weight(.bold))
            }
            .foregroundColor(Palette.onFill)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(LinearGradient(colors: [Palette.toneA, Palette.toneB],
                                     startPoint: .leading, endPoint: .trailing)))
            .shadow(color: Palette.toneB.opacity(disabled ? 0 : 0.35), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled || downloading)
        .opacity(disabled ? 0.5 : 1)
    }

    private func secondaryButton(title: String,
                                 icon: String,
                                 disabled: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.footnote.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundColor(Palette.toneB)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.toneB.opacity(0.45), lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled || downloading)
        .opacity(disabled ? 0.55 : 1)
    }
}

private struct MarketBadge: View {
    let text: String
    let tone: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(tone)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tone.opacity(0.14)))
    }
}

private struct MarketMetaChip: View {
    var icon: String? = nil
    let text: String
    var tone: Color = Palette.textSecondary
    var compact = false

    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.caption2) }
            Text(text).lineLimit(1)
        }
        .font((compact ? Font.caption2 : Font.caption).weight(.medium))
        .foregroundColor(tone)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 4)
        .background(Capsule().fill(compact ? tone.opacity(0.10) : Palette.surfaceInset))
    }
}

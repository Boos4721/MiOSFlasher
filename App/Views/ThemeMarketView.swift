import SwiftUI
import MiOSFlasherCore

/// 主题市场页（build44）：索引缓存秒开 + 竞速刷新；列表展示预览图/名称/
/// 作者/体积，详情可模拟器预览、导入主题库、一键刷入；「提交我的主题」
/// 打开 App 内一键投稿页（build60，社区投稿合并展示带角标，
/// 仓库 PR 投稿与旧分享节点保留备用）。
struct ThemeMarketView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var searchText = ""
    @State private var selectedEntry: ThemeMarketEntry?
    @State private var showSubmit = false

    private var filteredEntries: [ThemeMarketEntry] {
        ThemeMarketSearch.filter(model.marketIndex?.themes ?? [], query: searchText)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Palette.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    searchBar
                    content
                }
            }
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

    private var searchBar: some View {
        AppSearchField(placeholder: "搜索主题名称、作者或简介",
                       text: $searchText,
                       accessibilityLabel: "搜索市场主题")
            .padding(.horizontal, Layout.screenPadding)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    @ViewBuilder
    private var content: some View {
        List {
            submitCard
                .cardRow(top: 10, bottom: 5)

            if model.marketLoading && model.marketIndex != nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在刷新市场索引…")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                    Spacer()
                }
                .cardRow()
            }
            if model.marketOffline {
                MessageBanner(tone: .warning,
                              message: "当前离线或刷新失败，显示的是缓存索引\(fetchedAtSuffix)。联网后点右上角刷新。")
                    .cardRow()
            }
            if let notice = model.marketNotice {
                MessageBanner(tone: .success, message: notice)
                    .cardRow()
            }
            if !model.remoteConfig.market.notice.isEmpty {
                MessageBanner(tone: .info, message: model.remoteConfig.market.notice)
                    .cardRow()
            }
            if let error = model.marketError {
                MessageBanner(tone: .error, message: error)
                    .cardRow()
            }

            if model.marketIndex == nil && model.marketLoading {
                LoadingStateCard(title: "正在加载主题市场…",
                                 message: "经 jsDelivr 镜像与 GitHub 并行拉取索引，任一成功即显示。")
                    .cardRow(top: 10, bottom: 5)
            } else if model.marketIndex == nil {
                EmptyStateCard(icon: "storefront",
                               title: "市场索引未加载",
                               message: "首次使用主题市场需联网拉取主题列表：索引拉取失败且本机没有缓存。请联网后重试；主题也可通过分享二维码或本机文件导入。",
                               tint: Palette.toneB,
                               actionTitle: "重新加载",
                               actionIcon: "arrow.clockwise",
                               actionDisabled: model.marketLoading,
                               action: { model.refreshThemeMarketIndex(force: true) })
                    .cardRow(top: 10, bottom: 5)
            } else if filteredEntries.isEmpty {
                EmptyStateCard(icon: "magnifyingglass",
                               title: "没有匹配的主题",
                               message: "未找到包含「\(searchText)」的市场主题，请更换关键词。")
                    .cardRow(top: 10, bottom: 5)
            } else {
                ListSectionTitle(title: "社区主题",
                                 subtitle: "共 \(filteredEntries.count) 个 · 索引更新于 \(model.marketIndex?.updatedAt ?? "—")",
                                 icon: "storefront.fill")
                    .cardRow(top: 10, bottom: 2)
                ForEach(filteredEntries) { entry in
                    ThemeMarketCard(entry: entry,
                                    installed: model.marketEntryInstalled(entry) != nil,
                                    downloading: model.marketDownloadingID == entry.id,
                                    badge: model.marketNewEntryIDs.contains(entry.id) ? "新"
                                        : (model.marketUpdatedEntryIDs.contains(entry.id) ? "已更新" : nil),
                                    onOpen: { selectedEntry = entry })
                        .cardRow()
                }
            }
        }
        .listStyle(.plain)
        .appScrollDismissKeyboard()
        .animation(.easeInOut(duration: 0.22), value: filteredEntries.map(\.id))
        .refreshable {
            Haptics.light()
            model.refreshThemeMarketIndex(force: true)
        }
    }

    private var fetchedAtSuffix: String {
        guard let date = model.marketFetchedAt else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return "（更新于 \(formatter.string(from: date))）"
    }

    private var submitCard: some View {
        Button {
            Haptics.light()
            showSubmit = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "paperplane.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                VStack(alignment: .leading, spacing: 2) {
                    Text("提交我的主题")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text("选本地主题一键投稿到社区市场，预览图自动渲染；仓库 PR 投稿保留备用")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("提交我的主题，打开一键投稿")
    }
}

private struct ThemeMarketCard: View {
    let entry: ThemeMarketEntry
    let installed: Bool
    let downloading: Bool
    var badge: String? = nil
    var onOpen: () -> Void
    @StateObject private var previewLoader = MarketPreviewImageLoader()

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                preview
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(1)
                        Text("\(entry.author) · 固件 \(entry.firmware) · \(entry.sizeLabel)")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.toneA)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Palette.toneA.opacity(0.14)))
                    }
                    if let sourceBadge = entry.source.badgeText {
                        Text(sourceBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.toneB)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Palette.toneB.opacity(0.14)))
                    }
                    if downloading {
                        ProgressView()
                            .controlSize(.small)
                    } else if installed {
                        Text("已导入")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Palette.green.opacity(0.14)))
                    }
                }
                Text(entry.description)
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("市场主题 \(entry.name)，作者 \(entry.author)")
        .onAppear { previewLoader.load(entry: entry) }
        .onDisappear { previewLoader.cancel() }
    }

    @ViewBuilder
    private var preview: some View {
        if let image = previewLoader.image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(854.0 / 480.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Palette.surfaceInset)
                Image(systemName: "photo")
                    .foregroundColor(Palette.textSecondary)
            }
            .aspectRatio(854.0 / 480.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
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
                    VStack(alignment: .leading, spacing: 12) {
                        preview
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(entry.name)
                                    .font(.title3.weight(.bold))
                                    .foregroundColor(Palette.text)
                                if let sourceBadge = entry.source.badgeText {
                                    Text(sourceBadge)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(Palette.toneB)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Palette.toneB.opacity(0.14)))
                                }
                            }
                            Text("\(entry.author) · 版本 \(entry.version) · 固件 \(entry.firmware) · \(entry.sizeLabel) · \(entry.license)")
                                .font(.caption)
                                .foregroundColor(Palette.textSecondary)
                        }
                        Text(entry.description)
                            .font(.subheadline)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let notice = model.marketNotice {
                            MessageBanner(tone: .success, message: notice)
                        }
                        if let error = model.marketError {
                            MessageBanner(tone: .error, message: error)
                        }

                        VStack(spacing: 8) {
                            actionButton(title: "模拟器预览",
                                         icon: "play.rectangle.fill",
                                         tone: Palette.toneB,
                                         action: { model.downloadMarketTheme(entry, action: .preview) })
                            actionButton(title: installed ? "已导入主题库" : "导入主题库",
                                         icon: "square.and.arrow.down.fill",
                                         tone: Palette.toneA,
                                         disabled: installed,
                                         action: { model.downloadMarketTheme(entry, action: .import) })
                            actionButton(title: model.vehicleConnectedForOneTap ? "一键刷入车机" : "未连接车辆，无法一键刷入",
                                         icon: "bolt.horizontal.circle.fill",
                                         tone: Palette.toneA,
                                         disabled: !model.vehicleConnectedForOneTap,
                                         action: { model.downloadMarketTheme(entry, action: .flash) })
                        }

                        if downloading {
                            VStack(alignment: .leading, spacing: 4) {
                                ProgressView(value: model.marketDownloadProgress ?? 0)
                                    .progressViewStyle(.linear)
                                Text("多镜像竞速下载中 \(Int(((model.marketDownloadProgress ?? 0) * 100).rounded()))%\(model.marketDownloadSpeedLabel.map { " · \($0)" } ?? "") · 先到且校验通过的链胜出")
                                    .font(.caption)
                                    .foregroundColor(Palette.textSecondary)
                            }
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
        if let image = previewLoader.image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(854.0 / 480.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Palette.surfaceInset)
                ProgressView()
            }
            .aspectRatio(854.0 / 480.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }

    private func actionButton(title: String,
                              icon: String,
                              tone: Color,
                              disabled: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if downloading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: icon)
                        .font(.footnote.weight(.semibold))
                }
                Text(downloading ? "下载中 \(Int(((model.marketDownloadProgress ?? 0) * 100).rounded()))%…" : title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            .foregroundColor(tone)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled || downloading)
        .opacity(disabled ? 0.55 : 1)
    }
}

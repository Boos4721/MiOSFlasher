import SwiftUI
import UIKit
import MiOSFlasherCore

enum ThemeFileDateText {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func format(_ date: Date) -> String {
        if date == .distantPast { return "未知" }
        return formatter.string(from: date)
    }
}

// MARK: - Management toolbar

struct LocalThemeFilesToolbarCard: View {
    @EnvironmentObject private var model: AppModel
    @Binding var searchText: String
    @Binding var sortOrder: ThemeFileSortOrder

    private var summary: ThemeFileSummary {
        ThemeFileList.summary(model.localThemeFiles)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    StatusBadge(text: "\(summary.count) 个文件", icon: "doc.on.doc", color: Palette.toneB)
                    StatusBadge(text: "共 \(FileSizeText.format(summary.totalBytes))",
                                icon: "internaldrive",
                                color: Palette.textSecondary)
                }
                Spacer(minLength: 4)
                Button {
                    model.refreshLocalThemeFiles()
                } label: {
                    HStack(spacing: 4) {
                        if model.localThemeFilesLoading {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                                .scaleEffect(0.65)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        Text(model.localThemeFilesLoading ? "扫描中" : "刷新")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundColor(Palette.toneB)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(model.localThemeFilesLoading)
                .accessibilityLabel("刷新本机主题文件列表")
            }

            HStack(spacing: 7) {
                Image(systemName: "square.and.arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("导入入口在页面上方「导入 .ntm 文件」（可多选）；这里负责搜索、排序与批量管理删除。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(Palette.toneB.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(Palette.toneB.opacity(0.24), lineWidth: 1))

            if !model.localThemeFiles.isEmpty {
                searchField
                sortRow
            }

            Text("导入会复制到 Documents；重名时保留两份并追加时间戳后缀（如 name-20261220-1507.ntm）。")
                .font(.caption)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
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

    private var searchField: some View {
        AppSearchField(placeholder: "搜索名称、文件名或 slug",
                       text: $searchText,
                       accessibilityLabel: "搜索本机主题文件",
                       inset: true)
    }

    private var sortRow: some View {
        HStack(spacing: 8) {
            Text("排序")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
            Menu {
                ForEach(ThemeFileSortOrder.allCases) { order in
                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) { sortOrder = order }
                    } label: {
                        Label(order.title, systemImage: sortOrder == order ? "checkmark" : order.systemImage)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: sortOrder.systemImage)
                        .font(.caption2.weight(.semibold))
                    Text(sortOrder.title)
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundColor(Palette.toneB)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Palette.toneB.opacity(0.12)))
                .overlay(Capsule().stroke(Palette.toneB.opacity(0.35), lineWidth: 1))
            }
            .accessibilityLabel("排序方式，当前按\(sortOrder.title)")
            Text(sortDirectionText)
                .font(.caption2)
                .foregroundColor(Palette.muted)
            Spacer(minLength: 0)
        }
    }

    private var sortDirectionText: String {
        switch sortOrder {
        case .date: return "新 → 旧"
        case .name: return "A → Z"
        case .size: return "大 → 小"
        }
    }
}

// MARK: - File row card

struct LocalThemeFileCard: View {
    @EnvironmentObject private var model: AppModel
    let entry: ThemeFileEntry
    @ObservedObject var thumbnailStore: ThemeThumbnailStore
    let busy: Bool
    let uploadDisabled: Bool
    let validating: Bool
    let onOneTap: () -> Void
    let onUpload: () -> Void
    let onPreview: () -> Void
    let onSimulate: () -> Void
    let onCompare: () -> Void
    let onValidate: () -> Void
    let onHealthCheck: () -> Void
    let onExportVideo: () -> Void
    let onShareLink: () -> Void
    let onRename: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void

    private var statusColor: Color {
        entry.isValid ? Palette.green : Palette.red
    }

    private var uploadBlocked: Bool {
        busy || uploadDisabled || !entry.isValid || validating
    }

    /// 没连车禁用一键启用（build61），手动上传保持原门槛。
    private var oneTapBlocked: Bool {
        uploadBlocked || !model.vehicleConnectedForOneTap
    }

    private var thumbnailTaskID: String {
        "\(entry.path)|\(entry.size)|\(entry.modifiedAt.timeIntervalSince1970)|\(entry.isValid ? "v" : "i")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if entry.isValid {
                thumbnailArea
                    .task(id: thumbnailTaskID) {
                        thumbnailStore.request(entry)
                    }
            }
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(statusColor.opacity(0.14))
                    Image(systemName: entry.isValid ? "doc.text.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(statusColor)
                }
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        StatusBadge(text: entry.statusBadgeText,
                                    icon: entry.isValid ? "checkmark.shield.fill" : "xmark.octagon.fill",
                                    color: statusColor)
                            .layoutPriority(1)
                    }
                    if let slug = entry.slugSubtitle {
                        Text(slug)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if entry.displayName != entry.fileName {
                        Text(entry.fileName)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack(spacing: 6) {
                        Text(FileSizeText.format(entry.size))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                        Text("·")
                            .font(.caption2)
                            .foregroundColor(Palette.muted)
                        Text("导入 \(ThemeFileDateText.format(entry.modifiedAt))")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let reason = entry.failureReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundColor(Palette.red)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if validating {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                        .scaleEffect(0.75)
                        .frame(width: 36, height: 36)
                        .accessibilityLabel("正在校验 \(entry.fileName)")
                } else {
                    actionMenu
                }
            }

            AppButton(title: "预览演示",
                      icon: "play.fill",
                      tone: .secondary,
                      filled: false,
                      accessibilityLabel: "预览演示 \(entry.displayName) 并自动播放场景") {
                onPreview()
            }
            AdaptiveActionRow {
                AppButton(title: entry.isValid && !model.vehicleConnectedForOneTap ? "连接后刷入" : "一键刷入",
                          icon: "bolt.fill",
                          tone: entry.isValid ? .accent : .danger,
                          filled: entry.isValid,
                          compact: true,
                          expand: true,
                          disabled: oneTapBlocked,
                          accessibilityLabel: entry.isValid && !model.vehicleConnectedForOneTap
                              ? "连接车辆后刷入 \(entry.displayName)"
                              : "一键刷入 \(entry.displayName)") {
                    onOneTap()
                }
                AppButton(title: model.tftIP.trimmingCharacters(in: .whitespaces).isEmpty ? "连接后上传" : "手动上传",
                          icon: "arrow.up.circle",
                          tone: .secondary,
                          compact: true,
                          expand: false,
                          disabled: uploadBlocked,
                          accessibilityLabel: "手动上传并启用 \(entry.displayName)") {
                    onUpload()
                }
                AppButton(title: "手动模拟",
                          icon: "play.rectangle",
                          tone: .neutral,
                          compact: true,
                          expand: false,
                          accessibilityLabel: "在模拟器中打开 \(entry.displayName)") {
                    onSimulate()
                }
            }
            AdaptiveActionRow {
                AppButton(title: "主题体检",
                          icon: "stethoscope",
                          tone: .secondary,
                          compact: true,
                          expand: true,
                          accessibilityLabel: "对 \(entry.displayName) 运行主题体检矩阵") {
                    onHealthCheck()
                }
                AppButton(title: "导出演示视频",
                          icon: "video.fill",
                          tone: .secondary,
                          compact: true,
                          expand: false,
                          accessibilityLabel: "导出 \(entry.displayName) 演示视频 MP4") {
                    onExportVideo()
                }
            }
            Text("点卡片预览，按钮刷入，⋯ 更多操作。一键刷入：切回内置槽位 → 上传 → 激活新槽位 → 刷新目录确认。模拟器完全离线。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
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
                .stroke(entry.isValid ? Palette.border : Palette.red.opacity(0.42), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Layout.slotRadius, style: .continuous))
        .onTapGesture {
            guard entry.isValid else { return }
            Haptics.light()
            onPreview()
        }
        .accessibilityElement(children: .contain)
        .accessibilityHint(entry.isValid ? "点卡片预览演示，按钮刷入，更多操作在右上角菜单" : "主题包校验未通过")
    }

    private var thumbnailArea: some View {
        Color.clear
            .aspectRatio(ThemeSimulatorEngine.canvasWidth / ThemeSimulatorEngine.canvasHeight, contentMode: .fit)
            .overlay(
                Group {
                    if let image = thumbnailStore.images[entry.path] {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Palette.surfaceInset
                            if thumbnailStore.failedPaths.contains(entry.path) {
                                VStack(spacing: 4) {
                                    Image(systemName: "photo.badge.exclamationmark")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundColor(Palette.muted)
                                    Text("暂无预览")
                                        .font(.caption2)
                                        .foregroundColor(Palette.muted)
                                }
                            } else {
                                VStack(spacing: 6) {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneB))
                                        .scaleEffect(0.75)
                                    Text("正在生成驾驶舱预览…")
                                        .font(.caption2)
                                        .foregroundColor(Palette.textSecondary)
                                }
                            }
                        }
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .overlay(alignment: .bottomLeading) {
                if thumbnailStore.images[entry.path] != nil {
                    Text("D · 42 km/h · 86% · 白天")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.58)))
                        .padding(8)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous))
            .onTapGesture {
                Haptics.light()
                onPreview()
            }
            .accessibilityLabel("\(entry.displayName) 主题驾驶舱缩略图，点按预览演示")
            .accessibilityAddTraits(.isButton)
    }

    private var actionMenu: some View {
        Menu {
            Button {
                onOneTap()
            } label: {
                Label("一键启用", systemImage: "bolt.fill")
            }
            .disabled(oneTapBlocked)

            Button {
                onUpload()
            } label: {
                Label("手动上传并启用", systemImage: "arrow.up.circle.fill")
            }
            .disabled(uploadBlocked)

            Button {
                onPreview()
            } label: {
                Label("演示视频", systemImage: "play.fill")
            }

            Button {
                onSimulate()
            } label: {
                Label("手动模拟", systemImage: "play.rectangle")
            }

            Button {
                onCompare()
            } label: {
                Label("与…对比", systemImage: "rectangle.split.2x1")
            }

            Button {
                onValidate()
            } label: {
                Label("校验", systemImage: "checkmark.shield")
            }

            Button {
                onHealthCheck()
            } label: {
                Label("主题体检", systemImage: "stethoscope")
            }

            Button {
                onExportVideo()
            } label: {
                Label("导出演示视频", systemImage: "video.fill")
            }

            Button {
                onShareLink()
            } label: {
                Label("分享主题", systemImage: "square.and.arrow.up.on.square")
            }

            Button {
                onRename()
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            .disabled(busy)

            Button {
                onShare()
            } label: {
                Label("分享/导出", systemImage: "square.and.arrow.up")
            }

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("删除", systemImage: "trash")
            }
            .disabled(busy)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundColor(Palette.textSecondary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(entry.fileName) 操作菜单")
    }
}

// MARK: - Rename dialog

struct RenameThemeFileDialog: View {
    let entry: ThemeFileEntry
    let existingFileNames: Set<String>
    let onCancel: () -> Void
    let onConfirm: (String) -> Void

    @State private var text: String
    @State private var attemptedSubmit = false
    @FocusState private var focused: Bool

    init(entry: ThemeFileEntry,
         existingFileNames: Set<String>,
         onCancel: @escaping () -> Void,
         onConfirm: @escaping (String) -> Void) {
        self.entry = entry
        self.existingFileNames = existingFileNames
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _text = State(initialValue: entry.fileName)
    }

    private var validation: ThemeRenameValidation {
        ThemeFileNaming.validateRename(text, currentFileName: entry.fileName, existing: existingFileNames)
    }

    private var errorText: String? {
        switch validation {
        case .valid:
            return nil
        case .unchanged where !attemptedSubmit:
            return nil
        default:
            return validation.errorMessage
        }
    }

    var body: some View {
        ZStack {
            Palette.scrim
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "pencil")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                    Text("重命名主题文件")
                        .font(.headline)
                        .foregroundColor(Palette.text)
                    Spacer(minLength: 0)
                }
                Text("原文件名：\(entry.fileName)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                TextField("新文件名.ntm", text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundColor(Palette.text)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(Palette.surfaceInset))
                    .overlay(
                        RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                            .stroke(errorText == nil ? Palette.border : Palette.red.opacity(0.6), lineWidth: 1)
                    )
                    .accessibilityLabel("新文件名")
                if let error = errorText {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(Palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("保留 .ntm 后缀；不能包含 / \\ : * ? \" < > | 等非法字符，且不能与现有文件重名。")
                        .font(.caption)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                AdaptiveActionRow {
                    AppButton(title: "取消", tone: .neutral) {
                        onCancel()
                    }
                    AppButton(title: "保存",
                              icon: "checkmark",
                              tone: .accent,
                              filled: true,
                              disabled: validation.validName == nil,
                              accessibilityLabel: "保存新文件名") {
                        submit()
                    }
                }
            }
            .padding(Layout.cardPadding)
            .frame(maxWidth: 360)
            .background(
                RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                    .fill(Palette.surface)
                    .appCardShadow(elevated: true)
            )
            .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .padding(.horizontal, 24)
            .operationPopIn(active: true)
            .onAppear { focused = true }
        }
    }

    private func submit() {
        attemptedSubmit = true
        guard let name = validation.validName else { return }
        onConfirm(name)
    }
}

// MARK: - Validation detail

struct ThemeValidationDetailView: View {
    let entry: ThemeFileEntry
    @Environment(\.dismiss) private var dismiss

    private var info: ThemePackageInfo? { entry.packageInfo }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if let info = info {
                        validDetail(info)
                    } else {
                        invalidDetail
                    }
                    AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                        dismiss()
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("主题包校验详情")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text(entry.fileName)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("关闭校验详情")
        }
    }

    private func validDetail(_ info: ThemePackageInfo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MessageBanner(tone: .success, message: "校验通过：\(info.displayLabel)", title: "NTM1 有效")

            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    KeyValueRow(key: "标题", value: info.title, monospaced: false)
                    KeyValueRow(key: "slug", value: info.slug)
                    KeyValueRow(key: "文件大小", value: "\(entry.size) B · \(FileSizeText.format(entry.size))")
                    KeyValueRow(key: "CRC32 全包", value: info.crcLabel, copyable: true)
                    KeyValueRow(key: "画布尺寸", value: info.canvasLabel)
                    KeyValueRow(key: "flags", value: info.flags.hexLabel, copyable: true)
                }
            }

            InsetPanel {
                VStack(alignment: .leading, spacing: 6) {
                    Label("flags 解码", systemImage: "flag.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                    Text(info.flags.bitSummary)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundColor(Palette.text)
                    Text(info.flags.meaning)
                        .font(.footnote)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    KeyValueRow(key: "导入日期", value: ThemeFileDateText.format(entry.modifiedAt), monospaced: false)
                    KeyValueRow(key: "文件路径", value: entry.path, copyable: true)
                }
            }
        }
    }

    private var invalidDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            MessageBanner(tone: .error,
                          message: "文件可能已损坏或不是本仪表可用的主题包，无法刷入。请重新下载/导入完整的 .ntm 文件。",
                          title: "这个主题包无效")
            InsetPanel {
                VStack(alignment: .leading, spacing: 8) {
                    KeyValueRow(key: "文件大小", value: "\(entry.size) B · \(FileSizeText.format(entry.size))")
                    KeyValueRow(key: "导入日期", value: ThemeFileDateText.format(entry.modifiedAt), monospaced: false)
                    KeyValueRow(key: "文件路径", value: entry.path, copyable: true)
                }
            }
        }
    }
}

// MARK: - Share sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

import SwiftUI
import MiOSFlasherCore

/// /data 文件管理器（build59）：从主题页 /data 容量卡进入，浏览 /data 与 /data/mios（FS_LIST 分页由 Core 完成）、进子目录/返回上级、删除文件（二次确认 + 保护名单，见…
struct DataFileManagerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: MthClient.FsEntry?

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    header
                    breadcrumbBar
                    if let notice = model.dataFileNotice {
                        MessageBanner(tone: .success, message: notice)
                            .operationExpand(active: model.dataFileNotice != nil)
                    }
                    if model.dataFileUnsupported {
                        MessageBanner(tone: .warning,
                                      message: DataFilePolicy.unsupportedMessage,
                                      title: "旧固件不支持文件管理",
                                      guidance: "升级车机固件后重新打开本页即可；主题槽位管理与残留清理口径不变。")
                    } else if let error = model.dataFileError {
                        MessageBanner(tone: .error, message: error, title: "文件管理未完成",
                                      guidance: "确认已加入车机热点、16869 可达后点「刷新」重试；连不上可先到刷机页跑「连接自查」。")
                    }
                    if model.dataFileLoading && model.dataFileEntries.isEmpty {
                        LoadingStateCard(title: "正在读取 \(model.dataFilePath)…",
                                         message: "通过 UDP/TCP 16869 分页列目录，请确认已加入车机热点。")
                    } else if model.dataFileEntries.isEmpty && !model.dataFileUnsupported {
                        EmptyStateCard(icon: "folder",
                                       title: "此目录为空或尚未读取",
                                       message: "点「刷新」重新读取 \(model.dataFilePath)；若还没加入车机热点，请先到刷机页完成连接。",
                                       actionTitle: "刷新",
                                       actionIcon: "arrow.clockwise",
                                       actionDisabled: model.dataFileLoading,
                                       action: { model.refreshDataFiles() })
                    } else {
                        ForEach(Array(model.dataFileEntries.enumerated()), id: \.element.id) { index, entry in
                            entryRow(entry)
                                .cardEntrance(index: min(index, 6))
                        }
                    }
                    Text("保护规则：/data 与 /data/mios 根目录、/data/mios 之外的系统路径、正在使用的主题槽位文件禁止删除；已安装槽位/配置文件/目录删除前会强警告。删除不可撤销。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Color.clear.frame(height: 8)
                }
                .padding(Layout.screenPadding)
            }
            .refreshable {
                model.refreshDataFiles()
                while model.dataFileLoading && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
        .confirmationDialog(deleteTitle,
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                Haptics.warning()
                if let entry = pendingDelete {
                    model.deleteDataFile(entry)
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(deleteMessage)
        }
    }

    private var deleteTitle: String {
        guard let entry = pendingDelete else { return "确认删除？" }
        if case .strongWarning = model.dataFileDeleteDecision(entry) {
            return "强警告：删除「\(entry.name)」？"
        }
        return "删除「\(entry.name)」？"
    }

    private var deleteMessage: String {
        guard let entry = pendingDelete else { return "" }
        let base = "\(entry.path)（\(entry.isDirectory ? "目录" : FileSizeText.format(entry.size))）。删除不可撤销。"
        if let reason = model.dataFileDeleteDecision(entry).reason {
            return reason + "\n" + base
        }
        return base
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    DualToneMark(height: 18)
                    Text("/data 文件管理")
                        .font(.headline)
                        .foregroundColor(Palette.text)
                }
                Text("浏览车机 /data 分区，清理残留文件；系统路径与正在使用的主题受保护。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let stat = model.dataStat {
                    Text("剩余 \(FileSizeText.format(stat.freeBytes)) / 总容量 \(FileSizeText.format(stat.totalBytes)) · MiOS 占用 \(FileSizeText.format(stat.miosBytes))")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }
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
            .accessibilityLabel("关闭文件管理")
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 8) {
            AppButton(title: "上级", icon: "chevron.up",
                      tone: .neutral, compact: true, expand: false,
                      disabled: model.dataFileLoading
                          || DataFilePolicy.parentPath(of: model.dataFilePath) == nil) {
                model.goUpDataDirectory()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(DataFilePolicy.breadcrumbs(of: model.dataFilePath).enumerated()),
                            id: \.offset) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(Palette.muted)
                        }
                        Button {
                            model.loadDataFiles(path: crumb)
                        } label: {
                            Text(crumb == "/data" ? "/data" : (crumb as NSString).lastPathComponent)
                                .font(.system(.caption, design: .monospaced).weight(
                                    crumb == model.dataFilePath ? .bold : .regular))
                                .foregroundColor(crumb == model.dataFilePath
                                                 ? Palette.toneA : Palette.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Palette.surfaceInset))
                                .overlay(Capsule().stroke(Palette.border, lineWidth: 1))
                        }
                        .buttonStyle(PressableButtonStyle())
                        .disabled(model.dataFileLoading || crumb == model.dataFilePath)
                        .accessibilityLabel("进入 \(crumb)")
                    }
                }
            }
            AppButton(title: model.dataFileLoading ? "读取中" : "刷新",
                      icon: "arrow.clockwise",
                      tone: .secondary, compact: true, expand: false,
                      disabled: model.dataFileLoading,
                      showsProgress: model.dataFileLoading) {
                model.refreshDataFiles()
            }
        }
    }

    private func entryIcon(_ entry: MthClient.FsEntry) -> String {
        switch DataFilePolicy.classify(name: entry.name, isDirectory: entry.isDirectory) {
        case .directory: return "folder.fill"
        case .themePackage: return "paintpalette.fill"
        case .temporary: return "clock.arrow.circlepath"
        case .config: return "gearshape.fill"
        case .slotFile: return "square.grid.2x2.fill"
        case .file: return "doc.fill"
        }
    }

    private func entryRow(_ entry: MthClient.FsEntry) -> some View {
        let kind = DataFilePolicy.classify(name: entry.name, isDirectory: entry.isDirectory)
        let decision = model.dataFileDeleteDecision(entry)
        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: entryIcon(entry))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(entry.isDirectory ? Palette.toneB : Palette.toneA)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    StatusBadge(text: kind.label,
                                color: decision.isForbidden ? Palette.red : Palette.textSecondary)
                    Text(entry.isDirectory ? "目录" : FileSizeText.format(entry.size))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                    if decision.isForbidden {
                        Text("受保护")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.red)
                    }
                }
            }
            Spacer(minLength: 4)
            if entry.isDirectory {
                AppButton(title: "进入", icon: "chevron.right",
                          tone: .secondary, compact: true, expand: false,
                          disabled: model.dataFileLoading) {
                    model.openDataDirectory(entry)
                }
            }
            AppButton(title: "删除", icon: "trash",
                      tone: .danger, compact: true, expand: false,
                      disabled: model.dataFileLoading || decision.isForbidden,
                      accessibilityLabel: decision.isForbidden
                          ? "\(entry.name) 受保护，禁止删除"
                          : "删除 \(entry.name)") {
                pendingDelete = entry
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .stroke(Palette.border, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

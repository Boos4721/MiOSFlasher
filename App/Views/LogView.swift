import SwiftUI
import UIKit
import Combine
import MiOSFlasherCore

private struct LogExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

enum LogSection: String, CaseIterable, Identifiable {
    case logs
    case about

    var id: String { rawValue }
    var title: String { self == .logs ? "运行日志" : "关于与更新" }
}

private enum LogFilter: String, CaseIterable {
    case all = "全部"
    case error = "错误"
    case warn = "警告"

    func matches(_ text: String) -> Bool {
        switch self {
        case .all: return true
        case .error: return text.contains("[ERR]")
        case .warn: return text.contains("[WARN]")
        }
    }
}

struct LogScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var exportItem: LogExportItem?
    @State private var section: LogSection = UIDemo.initialLogSection
    @State private var copiedAll = false
    @State private var confirmClear = false
    @State private var logFilter: LogFilter = .all
    @State private var searchText = ""
    /// 错误一键定位：当前定位到的错误行与滚动触发器。
    @State private var focusedErrorID: LogEntry.ID?
    @State private var errorScrollTrigger = 0

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matchesSearch(_ text: String) -> Bool {
        trimmedSearch.isEmpty
            || text.localizedCaseInsensitiveContains(trimmedSearch)
    }

    private var filteredLogs: [LogEntry] {
        model.logs.filter { logFilter.matches($0.text) && matchesSearch($0.text) }
    }

    /// 当前搜索范围内（不受全部/错误/警告筛选限制）的错误行，定位时自动切回可见。
    private var searchableErrors: [LogEntry] {
        model.logs.filter { $0.text.contains("[ERR]") && matchesSearch($0.text) }
    }

    private var focusedErrorIndex: Int? {
        guard let focusedErrorID else { return nil }
        return searchableErrors.firstIndex { $0.id == focusedErrorID }
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 12) {
                sectionPicker
                Group {
                    switch section {
                    case .logs:
                        VStack(spacing: 12) {
                            header
                            searchBar
                            filterBar
                            logPanel
                            footer
                        }
                    case .about:
                        aboutContent
                    }
                }
                .transition(reduceMotion ? .opacity
                            : .opacity.combined(with: .move(edge: .trailing)))
                .animation(reduceMotion ? Motion.fade
                           : Motion.standard,
                           value: section)
            }
            .padding(.horizontal, Layout.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, Layout.tabBarClearance)
        }
        .onChange(of: section) { _ in Haptics.selection() }
        .confirmationDialog("清空全部运行日志？",
                            isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                Haptics.warning()
                model.clearLog()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("共 \(model.logs.count) 条，清空后不可恢复；需要留存请先导出。")
        }
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.url])
        }
    }

    private var sectionPicker: some View {
        Picker("日志页分区", selection: $section) {
            ForEach(LogSection.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("log-section-picker")
    }

    private var aboutContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                AppUpdateCard()
                footer
                    .padding(.top, 4)
            }
            .padding(.bottom, 8)
        }
        .accessibilityIdentifier("about-scroll")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerTitle
            AdaptiveActionRow {
                copyButton(expand: true)
                exportButton(expand: true)
                clearButton(expand: true)
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(LogFilter.allCases, id: \.self) { item in
                let count = model.logs.filter { item.matches($0.text) }.count
                let selected = logFilter == item
                Button {
                    Haptics.selection()
                    withAnimation(reduceMotion ? Motion.quickFade
                                  : Motion.standard) {
                        logFilter = item
                    }
                } label: {
                    Text("\(item.rawValue) \(count)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(selected ? Palette.onFill
                                         : (item == .error ? Palette.red
                                            : (item == .warn ? Palette.amber : Palette.textSecondary)))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(selected
                            ? (item == .error ? Palette.red
                               : (item == .warn ? Palette.amber : Palette.toneB))
                            : Palette.surface))
                        .overlay(Capsule().stroke(selected ? Color.clear : Palette.border, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("筛选\(item.rawValue)日志，共\(count)条")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            if let index = focusedErrorIndex {
                Text("错误 \(index + 1)/\(searchableErrors.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(Palette.red)
                    .monospacedDigit()
            } else if logFilter != .all || !trimmedSearch.isEmpty {
                Text("复制/导出仍为全部")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            AppSearchField(placeholder: "搜索日志关键词",
                           text: $searchText,
                           accessibilityLabel: "搜索日志关键词")
            errorNavButton(systemImage: "chevron.up", label: "上一条错误") {
                locateError(step: -1)
            }
            errorNavButton(systemImage: "chevron.down", label: "下一条错误") {
                locateError(step: 1)
            }
        }
        .onChange(of: searchText) { _ in
            focusedErrorID = nil
        }
    }

    private func errorNavButton(systemImage: String, label: String,
                                action: @escaping () -> Void) -> some View {
        let total = searchableErrors.count
        return Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.bold))
                Image(systemName: systemImage)
                    .font(.caption2.weight(.bold))
            }
            .foregroundColor(total == 0 ? Palette.muted : Palette.red)
            .frame(width: 44, height: 38)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(total == 0 ? Palette.surface : Palette.red.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(total == 0 ? Palette.border : Palette.red.opacity(0.35), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(total == 0)
        .accessibilityLabel(total == 0 ? "\(label)，当前没有错误日志"
                            : "\(label)，共 \(total) 条错误\(focusedErrorIndex.map { "，当前第 \($0 + 1) 条" } ?? "")")
    }

    /// 一键定位上一条/下一条错误：循环跳转，当前筛选看不到错误时先切回「全部」。
    private func locateError(step: Int) {
        let errors = searchableErrors
        guard !errors.isEmpty else { return }
        let current = focusedErrorIndex
        let nextIndex: Int
        if let current {
            nextIndex = (current + step + errors.count) % errors.count
        } else {
            nextIndex = step > 0 ? 0 : errors.count - 1
        }
        if logFilter == .warn {
            withAnimation(reduceMotion ? Motion.quickFade : Motion.standard) {
                logFilter = .all
            }
        }
        focusedErrorID = errors[nextIndex].id
        errorScrollTrigger += 1
    }

    private var headerTitle: some View {
        HStack(alignment: .center, spacing: 8) {
            DualToneMark(height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("运行日志")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text(trimmedSearch.isEmpty
                     ? "共 \(model.logs.count) 条 · 自动滚动"
                     : "搜索命中 \(filteredLogs.count) 条 · 共 \(model.logs.count) 条")
                    .animation(Motion.fade, value: model.logs.count)
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            }
        }
    }

    private func copyButton(expand: Bool) -> some View {
        AppButton(title: copiedAll ? "已复制" : "复制全部",
                  icon: copiedAll ? "checkmark" : "doc.on.doc",
                  tone: copiedAll ? .success : .neutral, compact: true, expand: expand,
                  disabled: model.logs.isEmpty) {
            UIPasteboard.general.string = model.logExportText()
            Haptics.success()
            withAnimation(Motion.press) { copiedAll = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(Motion.fade) { copiedAll = false }
            }
        }
    }

    private func exportButton(expand: Bool) -> some View {
        AppButton(title: "导出", icon: "square.and.arrow.up", tone: .secondary, compact: true, expand: expand,
                  disabled: model.logs.isEmpty,
                  accessibilityLabel: "导出日志为 .txt 文件") {
            if let url = model.writeLogExportFile() {
                exportItem = LogExportItem(url: url)
            }
        }
    }

    private func clearButton(expand: Bool) -> some View {
        AppButton(title: "清空", icon: "trash", tone: .danger, compact: true, expand: expand,
                  disabled: model.logs.isEmpty) {
            confirmClear = true
        }
    }

    private var logPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.logs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title3)
                            .foregroundColor(Palette.toneB)
                        Text("暂无日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text("连接、刷机与主题操作后，记录会实时出现在这里。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 36)
                    .padding(.horizontal, 16)
                } else if filteredLogs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: trimmedSearch.isEmpty ? "checkmark.circle" : "magnifyingglass")
                            .font(.title3)
                            .foregroundColor(trimmedSearch.isEmpty ? Palette.green : Palette.toneB)
                        Text(trimmedSearch.isEmpty
                             ? "没有\(logFilter.rawValue)日志"
                             : "没有包含「\(trimmedSearch)」的日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                            .multilineTextAlignment(.center)
                        Text(trimmedSearch.isEmpty
                             ? "切回「全部」可查看完整记录。"
                             : "换个关键词，或清除搜索查看全部记录。复制/导出不受搜索影响。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                        if !trimmedSearch.isEmpty {
                            Button("清除搜索") {
                                Haptics.selection()
                                withAnimation(reduceMotion ? Motion.quickFade : Motion.standard) {
                                    searchText = ""
                                }
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(Palette.toneB)
                            .accessibilityLabel("清除日志搜索关键词")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 36)
                    .padding(.horizontal, 16)
                } else {
                    LogRowsView(logs: filteredLogs,
                                query: trimmedSearch,
                                focusedID: focusedErrorID).equatable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(reduceMotion ? Motion.quickFade
                       : Motion.standard, value: logFilter)
            .animation(reduceMotion ? Motion.quickFade
                       : Motion.standard, value: model.logs.isEmpty)
            .padding(Layout.rowPadding)
            .background(RoundedRectangle(cornerRadius: Layout.floatingRadius, style: .continuous).fill(Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: Layout.floatingRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .onAppear { scrollToLatest(proxy) }
            .onChange(of: errorScrollTrigger) { _ in
                guard let focusedErrorID else { return }
                // 等筛选切换后的列表布局完成再滚动，避免定位到旧位置。
                DispatchQueue.main.async {
                    withAnimation(reduceMotion ? Motion.quickFade : Motion.standard) {
                        proxy.scrollTo(focusedErrorID, anchor: .center)
                    }
                }
            }
            .onReceive(model.$logs) { logs in
                // 搜索/定位错误时不自动滚到底部打扰查看；平时跟随最新日志。
                guard trimmedSearch.isEmpty, focusedErrorID == nil,
                      let last = logs.filter({ logFilter.matches($0.text) }).last else { return }
                withAnimation(Motion.quickFade) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 3) {
            (Text("MIOS Flasher · ").foregroundColor(Palette.textSecondary)
             + Text("Boos4721").foregroundColor(Palette.textSecondary)
             + Text(" · v\(AppModel.appVersion) · \(model.buildLabel)").foregroundColor(Palette.textSecondary))
                .font(.caption2.weight(.semibold))
            Text("协议移植自 \(AppModel.bundledAssetsManifest?.upstream.apkAsset ?? "miosflasher.apk") (com.mios.flasher) · 仅用于自车仪表固件/主题维护")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        guard let last = filteredLogs.last else { return }
        withAnimation(Motion.quickFade) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

/// 日志行只在 `logs` 真正变化时重建；其它 @Published 高频刷新（进度/状态）不再触发全量重绘。
private struct LogRowsView: View, Equatable {
    let logs: [LogEntry]
    var query: String = ""
    var focusedID: LogEntry.ID?

    static func == (lhs: LogRowsView, rhs: LogRowsView) -> Bool {
        lhs.logs == rhs.logs && lhs.query == rhs.query && lhs.focusedID == rhs.focusedID
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(logs) { entry in
                Text(highlighted(entry.text))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(color(for: entry.text))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, entry.id == focusedID ? 6 : 0)
                    .padding(.vertical, entry.id == focusedID ? 4 : 0)
                    .background(
                        RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous)
                            .fill(entry.id == focusedID ? Palette.red.opacity(0.12) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous)
                            .stroke(entry.id == focusedID ? Palette.red.opacity(0.45) : Color.clear,
                                    lineWidth: 1)
                    )
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(entry.id)
            }
        }
    }

    /// 搜索关键词高亮（不分大小写）；无关键词时原文直出，避免大日志逐行构建开销。
    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard !query.isEmpty else { return result }
        var searchStart = text.startIndex
        while let range = text.range(of: query,
                                     options: .caseInsensitive,
                                     range: searchStart..<text.endIndex) {
            if let attrRange = Range(range, in: result) {
                result[attrRange].backgroundColor = Palette.toneA.opacity(0.38)
                result[attrRange].foregroundColor = Palette.text
            }
            searchStart = range.upperBound
            if searchStart >= text.endIndex { break }
        }
        return result
    }

    private func color(for line: String) -> Color {
        if line.contains("[ERR]") { return Palette.red }
        if line.contains("[WARN]") { return Palette.amber }
        if line.contains("[热点]") || line.contains("[Wi-Fi 信息]") { return Palette.toneB }
        return Palette.textSecondary
    }
}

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

    private var filteredLogs: [LogEntry] {
        model.logs.filter { logFilter.matches($0.text) }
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
                .animation(reduceMotion ? .easeOut(duration: 0.18)
                           : .spring(response: 0.40, dampingFraction: 0.86),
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
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15)
                                  : .spring(response: 0.36, dampingFraction: 0.82)) {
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
            if logFilter != .all {
                Text("复制/导出仍为全部")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
            }
        }
    }

    private var headerTitle: some View {
        HStack(alignment: .center, spacing: 8) {
            DualToneMark(height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("运行日志")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("共 \(model.logs.count) 条 · 自动滚动")
                    .animation(.easeOut(duration: 0.2), value: model.logs.count)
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
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copiedAll = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(.easeOut(duration: 0.2)) { copiedAll = false }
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
                        Image(systemName: "checkmark.circle")
                            .font(.title3)
                            .foregroundColor(Palette.green)
                        Text("没有\(logFilter.rawValue)日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text("切回「全部」可查看完整记录。")
                            .font(.caption)
                            .foregroundColor(Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 36)
                } else {
                    LogRowsView(logs: filteredLogs).equatable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(reduceMotion ? .easeOut(duration: 0.15)
                       : .spring(response: 0.36, dampingFraction: 0.88), value: logFilter)
            .animation(reduceMotion ? .easeOut(duration: 0.15)
                       : .spring(response: 0.36, dampingFraction: 0.88), value: model.logs.isEmpty)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .onAppear { scrollToLatest(proxy) }
            .onReceive(model.$logs) { logs in
                guard let last = logs.filter({ logFilter.matches($0.text) }).last else { return }
                withAnimation(.easeOut(duration: 0.15)) {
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
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

/// 日志行只在 `logs` 真正变化时重建；其它 @Published 高频刷新（进度/状态）不再触发全量重绘。
private struct LogRowsView: View, Equatable {
    let logs: [LogEntry]

    static func == (lhs: LogRowsView, rhs: LogRowsView) -> Bool {
        lhs.logs == rhs.logs
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(logs) { entry in
                Text(entry.text)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(color(for: entry.text))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(entry.id)
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.contains("[ERR]") { return Palette.red }
        if line.contains("[WARN]") { return Palette.amber }
        if line.contains("[热点]") || line.contains("[Wi-Fi 信息]") { return Palette.toneB }
        return Palette.textSecondary
    }
}

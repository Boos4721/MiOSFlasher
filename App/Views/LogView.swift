import SwiftUI
import UIKit
import Combine

struct LogScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 12) {
                header
                logPanel
                footer
            }
            .padding(.horizontal, Layout.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, Layout.tabBarClearance)
        }
    }

    @ViewBuilder
    private var header: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                headerTitle
                AdaptiveActionRow {
                    copyButton(expand: true)
                    clearButton(expand: true)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                headerTitle
                Spacer(minLength: 4)
                copyButton(expand: false)
                clearButton(expand: false)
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
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            }
        }
    }

    private func copyButton(expand: Bool) -> some View {
        AppButton(title: "复制全部", icon: "doc.on.doc", tone: .neutral, compact: true, expand: expand) {
            UIPasteboard.general.string = model.logs.joined(separator: "\n")
        }
    }

    private func clearButton(expand: Bool) -> some View {
        AppButton(title: "清空", icon: "trash", tone: .danger, compact: true, expand: expand,
                  disabled: model.logs.isEmpty) {
            model.clearLog()
        }
    }

    private var logPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.logs.isEmpty {
                    Text("暂无日志")
                        .font(.footnote)
                        .foregroundColor(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 24)
                } else {
                    LogRowsView(logs: model.logs).equatable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .onAppear { scrollToLatest(proxy) }
            .onReceive(model.$logs) { logs in
                guard let last = logs.indices.last else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 3) {
            (Text("MIOS Flasher · ").foregroundColor(Palette.textSecondary)
             + Text("Boos").foregroundColor(Palette.toneA)
             + Text("4721").foregroundColor(Palette.toneB)
             + Text(" · v1.6.1 · \(model.buildLabel)").foregroundColor(Palette.textSecondary))
                .font(.caption2.weight(.semibold))
            Text("协议移植自 miosflasher_v1.6.1.apk (com.mios.flasher) · 仅用于自车仪表固件/主题维护")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        guard let last = model.logs.indices.last else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(last, anchor: .bottom)
        }
    }
}

/// 日志行只在 `logs` 真正变化时重建；其它 @Published 高频刷新（进度/状态）不再触发全量重绘。
private struct LogRowsView: View, Equatable {
    let logs: [String]

    static func == (lhs: LogRowsView, rhs: LogRowsView) -> Bool {
        lhs.logs == rhs.logs
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(Array(logs.enumerated()), id: \.offset) { item in
                Text(item.element)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(color(for: item.element))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(item.offset)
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

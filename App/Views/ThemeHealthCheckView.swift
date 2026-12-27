import SwiftUI
import UIKit
import MiOSFlasherCore

/// 体检请求：携带主题名与字节（bundled / local / watched 通用）。
struct ThemeHealthCheckRequest: Identifiable {
    let id = UUID()
    let themeName: String
    let data: Data?
    let failureMessage: String?
}

struct ThemeHealthCheckView: View {
    let request: ThemeHealthCheckRequest
    @StateObject private var checker = ThemeHealthChecker()
    @Environment(\.dismiss) private var dismiss
    @State private var showPassed = false
    @State private var previewFinding: HealthCheckFinding?

    private var findings: [HealthCheckFinding] {
        checker.report?.findings ?? []
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if checker.running {
                        runningCard
                    } else if let message = checker.errorMessage {
                        MessageBanner(tone: .error, message: message, title: "无法体检")
                    } else if let report = checker.report {
                        summaryCard(report)
                        if !findings.isEmpty {
                            issuesSection
                        }
                        passedSection
                    } else {
                        MessageBanner(tone: .info, message: "准备中…")
                    }
                    AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                        dismiss()
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
        }
        .sheet(item: $previewFinding) { finding in
            framePreview(finding)
        }
        .onAppear {
            if checker.report == nil && !checker.running {
                if let demo = UIDemo.healthCheckDemoReport {
                    checker.applyDemoReport(demo)
                } else if let data = request.data {
                    checker.run(themeData: data, title: request.themeName)
                } else if let failure = request.failureMessage {
                    checker.applyDemoReport(HealthCheckReport(total: 0, passed: 0, findings: [
                        HealthCheckFinding(vectorID: "load", vectorTitle: request.themeName,
                                           issue: .frameCaptureFailed, detail: failure)
                    ], durationMs: 0))
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("主题体检 · \(request.themeName)")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .lineLimit(2)
                Text("VM 矩阵：电量 / 车速 / 档位 / 天气 / 信号 / 充电 / 来电 / 底栏页面")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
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
            .accessibilityLabel("关闭体检")
        }
    }

    private var runningCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                Text("正在渲染体检矩阵 \(checker.completed) / \(max(checker.total, 1))…")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            ProgressView(value: checker.total > 0 ? Double(checker.completed) / Double(checker.total) : 0)
                .animation(Motion.standard, value: checker.total > 0 ? Double(checker.completed) / Double(checker.total) : 0)
                .tint(Palette.toneA)
            AdaptiveActionRow {
                AppButton(title: "取消体检", icon: "stop.circle", tone: .danger, compact: true, expand: false) {
                    checker.cancel()
                }
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func summaryCard(_ report: HealthCheckReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                summaryPill(title: "通过", value: "\(report.passed)", color: Palette.green)
                summaryPill(title: "警告", value: "\(report.findings.count)", color: report.findings.isEmpty ? Palette.green : Palette.amber)
                summaryPill(title: "总项", value: "\(report.total)", color: Palette.toneB)
            }
            Text(String(format: "总耗时 %.1f 秒 · 仅为启发式警告，不会阻止导入/刷写", report.durationMs / 1000))
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func summaryPill(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .monospaced).weight(.bold))
                .foregroundColor(color)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundColor(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous).stroke(color.opacity(0.35), lineWidth: 1))
    }

    private var issuesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("问题列表（\(findings.count)）")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            ForEach(Array(findings.enumerated()), id: \.offset) { _, finding in
                findingRow(finding)
            }
        }
    }

    private func findingRow(_ finding: HealthCheckFinding) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                if finding.frameDataURL != nil {
                    previewFinding = finding
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous)
                        .fill(Palette.surfaceInset)
                    if let dataURL = finding.frameDataURL, let data = ThemeHealthChecker.decodeDataURL(dataURL),
                       let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .foregroundColor(Palette.muted)
                    }
                }
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Layout.microRadius, style: .continuous).stroke(Palette.amber.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(finding.frameDataURL == nil)
            .accessibilityLabel("查看 \(finding.vectorTitle) 完整帧")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    StatusBadge(text: finding.issue.title, icon: "exclamationmark.triangle.fill", color: Palette.amber)
                    if let duration = finding.durationMs {
                        Text(String(format: "%.0f ms", duration))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                Text(finding.vectorTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.text)
                Text(finding.detail)
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Layout.rowPadding)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.amber.opacity(0.30), lineWidth: 1))
    }

    private var passedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(Motion.standard) { showPassed.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("通过项（\(checker.report?.passed ?? 0)）")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer(minLength: 4)
                    Text(showPassed ? "收起" : "展开")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Palette.toneB)
                    DisclosureChevron(expanded: showPassed)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(showPassed ? "收起通过项" : "展开通过项")

            if showPassed, let report = checker.report {
                let failing = report.failedVectorIDs
                let all = HealthMatrixCatalog.loadBundled()
                let passed = all.filter { !failing.contains($0.id) }
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(passed, id: \.id) { vector in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundColor(Palette.green)
                            Text(vector.title)
                                .font(.caption2)
                                .foregroundColor(Palette.textSecondary)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .padding(Layout.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func framePreview(_ finding: HealthCheckFinding) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                if let dataURL = finding.frameDataURL, let data = ThemeHealthChecker.decodeDataURL(dataURL),
                   let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous))
                }
                Text("\(finding.vectorTitle) · \(finding.issue.title)")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.white)
                Text(finding.detail)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                AppButton(title: "关闭预览", icon: "xmark", tone: .neutral, compact: true, expand: false) {
                    previewFinding = nil
                }
            }
            .padding(Layout.cardPadding)
        }
    }
}

import SwiftUI
import Combine
import MiOSFlasherCore

/// 路测合成视频导出请求（录制 + 主题数据）。
private struct CompositeExportRequest: Identifiable {
    let id = UUID()
    let recording: TelemetryRecording
    let themeName: String
    let themeData: Data
}

/// 路测数据看板打开请求（录制 + 其历史对比上下文）。
private struct RoadTestDashboardSelection: Identifiable {
    let recording: TelemetryRecording
    let comparison: RoadTestComparison
    var id: UUID { recording.id }
}

/// F6 + W1 + W2 录制 / 回放 / 副仪表 / 路测 GPS 管理页。
struct TelemetryRecordingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var pipeline: TelemetryPipeline
    @StateObject private var locationRecorder = LocationTrackRecorder()
    @State private var recordWithGPS = true
    @State private var selectedRecording: TelemetryRecording?
    @State private var compositeRecording: TelemetryRecording?
    @State private var compositeExport: CompositeExportRequest?
    @State private var dashboardSelection: RoadTestDashboardSelection?
    /// 1 s ticker for the "最近采样 Xs 前" age label.
    @State private var ageTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @State private var now = Date()

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        honestCopyCard
                        liveSessionCard
                        liveCoPilotCard
                        discoveryScanCard
                            .id("telemetry-discovery-scan")
                        gpsCard
                        recordingsSection
                            .id("telemetry-recordings")
                        AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                            dismiss()
                        }
                    }
                    .padding(Layout.screenPadding)
                    .padding(.bottom, 12)
                }
                .onAppear {
                    #if DEBUG
                    // DEBUG-only: bring the discovery scan card into view for demo screenshots.
                    let demo = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_TELEMETRY_DEMO"] ?? ""
                    if demo.hasPrefix("scan") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            withAnimation(nil) {
                                proxy.scrollTo("telemetry-discovery-scan", anchor: .top)
                            }
                        }
                    }
                    if demo.hasPrefix("dashboard") || demo == "export" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            withAnimation(nil) {
                                proxy.scrollTo("telemetry-recordings", anchor: .top)
                            }
                        }
                    }
                    if demo == "dashboard" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                            let comparisons = RoadTestAnalytics.comparisons(for: model.telemetryRecordings)
                            if let comparison = comparisons.first(where: { $0.summary.isSynthetic }) ?? comparisons.first {
                                openDashboard(comparison: comparison)
                            }
                        }
                    }
                    if demo == "export" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                            guard let recording = model.telemetryRecordings.first(where: { $0.isSynthetic }),
                                  let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                                  let data = try? Data(contentsOf: docs.appendingPathComponent("roadtest_probe_theme.ntm")) else { return }
                            compositeExport = CompositeExportRequest(recording: recording,
                                                                     themeName: "简约 · pure_minimal",
                                                                     themeData: data)
                        }
                    }
                    #endif
                }
            }
        }
        .onAppear {
            model.refreshTelemetryRecordings()
            #if DEBUG
            // DEBUG-only demo state for screenshots (never present in Release/Hotspot).
            if let demo = ProcessInfo.processInfo.environment["MIOS_UI_DEMO_TELEMETRY_DEMO"], !demo.isEmpty {
                pipeline.applyDemoState(demo)
                now = Date()
            }
            #endif
        }
        .onReceive(ageTicker) { _ in
            if pipeline.mode != .idle || model.liveCoPilotActive {
                now = Date()
            }
        }
        .onChange(of: locationRecorder.points.count) { _ in
            // Live GPS feed: push the growing track into the pipeline while recording.
            guard pipeline.mode == .recording || pipeline.mode == .live else { return }
            pipeline.updateGPSTrack(TelemetryGPSTrack(points: locationRecorder.points))
        }
        .onDisappear {
            // Do not stop an active recording on dismiss; user controls it explicitly.
        }
        .sheet(item: $selectedRecording) { recording in
            replayThemePicker(recording)
        }
        .sheet(item: $compositeRecording) { recording in
            compositeThemePicker(recording)
        }
        .sheet(item: $dashboardSelection) { selection in
            RoadTestDashboardDetailView(recording: selection.recording,
                                        comparison: selection.comparison)
        }
        .sheet(item: $compositeExport) { request in
            RoadTestCompositeExportView(recording: request.recording,
                                        themeName: request.themeName,
                                        themeData: request.themeData) {
                compositeExport = nil
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("遥测录制 · 回放 · 副仪表")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("只读 BLE 遥测：先探测可用寄存器再轮询，绝不写入寄存器")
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
            .accessibilityLabel("关闭遥测管理")
        }
    }

    private var honestCopyCard: some View {
        MessageBanner(tone: .warning,
                      message: "驻车演示 / 录制：请在车辆静止时操作，骑行中请勿操作手机。录制与实时副仪表只读取车辆遥测，不会写入任何寄存器、不会改变车辆状态。",
                      title: "安全提示")
    }

    private var liveSessionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "record.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                Text("录制会话")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                StatusBadge(text: pipelineStatusLabel,
                            icon: pipeline.mode == .idle ? "stop.circle" : "dot.radiowaves.left.and.right",
                            color: pipeline.mode == .idle ? Palette.textSecondary : Palette.red,
                            filled: pipeline.mode != .idle)
            }
            Text(pipeline.statusText)
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = pipeline.errorMessage, error != pipeline.statusText {
                MessageBanner(tone: .error, message: error, title: "遥测提示")
            }
            if let notice = model.telemetryNotice {
                MessageBanner(tone: .warning, message: notice)
            }
            if let probe = pipeline.probeResult {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已验证寄存器（\(probe.verified.count)）：\(probe.verified.map { "\($0.board) \(String(format: "0x%02X", $0.register)) \($0.field.rawValue)" }.joined(separator: " · "))")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !probe.missing.isEmpty {
                        Text("未应答（不轮询）：\(probe.missing.map(\.rawValue).joined(separator: ", "))")
                            .font(.caption2)
                            .foregroundColor(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
            }
            if pipeline.mode == .recording || pipeline.mode == .live {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if pipeline.mode == .recording {
                            StatusBadge(text: "已录制 \(pipeline.recordedSampleCount) 采样", icon: "waveform", color: Palette.green, filled: true)
                        } else {
                            StatusBadge(text: "实时采样", icon: "dot.radiowaves.left.and.right", color: Palette.toneA, filled: true)
                        }
                        if let sample = pipeline.latestSample {
                            Text("\(Int((sample.speedKmh ?? 0).rounded())) km/h · \(sample.gear ?? "-") · \(Int((sample.batteryPercent ?? 0).rounded()))%")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(Palette.textSecondary)
                        }
                    }
                    Text(lastSampleAgeText)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                }
            }
            AdaptiveActionRow {
                if pipeline.mode == .idle {
                    AppButton(title: "开始录制（只读）", icon: "record.circle", tone: .accent, filled: true,
                              compact: true, expand: true, disabled: !model.authenticated) {
                        // Shared zero for telemetry t and GPS t.
                        let start = Date()
                        now = start
                        if recordWithGPS && locationRecorder.points.isEmpty {
                            locationRecorder.start(referenceDate: start)
                        }
                        model.startTelemetryRecording(sessionStart: start)
                    }
                } else {
                    AppButton(title: "停止并保存", icon: "stop.circle", tone: .accent, filled: true,
                              compact: true, expand: true) {
                        let track = locationRecorder.stop()
                        if recordWithGPS && !track.points.isEmpty {
                            // GPS points share the pipeline's sessionStart zero.
                            model.telemetryPipeline.updateGPSTrack(track)
                        }
                        model.stopTelemetryRecording()
                        locationRecorder.reset()
                    }
                    AppButton(title: "取消", icon: "xmark.circle", tone: .danger, compact: true, expand: false) {
                        model.cancelTelemetryRecording()
                        locationRecorder.reset()
                    }
                }
            }
            if !model.authenticated {
                Text("需要先连接并认证车辆；未认证时无法读取 BLE 寄存器。可先使用下方合成示例回放。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var lastSampleAgeText: String {
        guard let last = pipeline.lastSampleAt else { return "最近采样：等待首个采样…" }
        let age = max(0, now.timeIntervalSince(last))
        return "最近采样 \(String(format: "%.0f", age))s 前"
    }

    private var discoveryScanCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("寄存器变化扫描（只读，两遍对比）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                StatusBadge(text: discoveryPhaseLabel,
                            icon: pipeline.isDiscoveryScanActive ? "dot.radiowaves.left.and.right" : "list.number",
                            color: pipeline.isDiscoveryScanActive ? Palette.toneA : Palette.textSecondary)
            }
            Text("依次只读 DIS / BMS / TFT 三块板的 0x00–0xFF 寄存器各 4 字节（单次超时 0.2s，连续超时 48 次跳过该板剩余寄存器），绝不写入任何寄存器。第一遍记录基线，随后请切换档位或转动车轮，再点「第二遍扫描」对比变化；结果同时写入运行日志。")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if pipeline.scanPhase != .idle {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: pipeline.scanProgress)
                        .tint(Palette.toneA)
                    Text("进度 \(Int((pipeline.scanProgress * 100).rounded()))% · \(pipeline.scanStatusText)")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !pipeline.scanSkippedBoards.isEmpty {
                        Text("连续超时已跳过: \(pipeline.scanSkippedBoards.joined(separator: ", "))")
                            .font(.caption2)
                            .foregroundColor(Palette.amber)
                    }
                }
            }
            if pipeline.scanPhase == .awaitingSecondPass {
                MessageBanner(tone: .info, message: "基线已记录。请切换档位或转动车轮，然后点「第二遍扫描」查找变化的寄存器。")
            }
            if pipeline.scanPhase == .completed {
                if pipeline.scanChangedRegisters.isEmpty {
                    Text("未发现变化的寄存器（结果已写入运行日志）。")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(pipeline.scanChangedRegisters.enumerated()), id: \.offset) { _, entry in
                            Text("\(entry.board) \(String(format: "0x%02X", entry.register)): \(entry.beforeHex ?? "—") → \(entry.afterHex)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(Palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("结果已写入运行日志。")
                            .font(.caption2)
                            .foregroundColor(Palette.muted)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                }
            }
            AdaptiveActionRow {
                if pipeline.scanPhase == .idle || pipeline.scanPhase == .completed || pipeline.scanPhase == .cancelled {
                    AppButton(title: "开始扫描（第一遍）", icon: "magnifyingglass", tone: .accent, filled: true,
                              compact: true, expand: true, disabled: !model.authenticated) {
                        model.startTelemetryDiscoveryScan()
                    }
                }
                if pipeline.scanPhase == .awaitingSecondPass {
                    AppButton(title: "第二遍扫描", icon: "arrow.triangle.2.circlepath", tone: .accent, filled: true,
                              compact: true, expand: true) {
                        model.runTelemetryDiscoverySecondPass()
                    }
                }
                if pipeline.isDiscoveryScanActive {
                    AppButton(title: "取消扫描", icon: "xmark.circle", tone: .danger, compact: true, expand: false) {
                        model.cancelTelemetryDiscoveryScan()
                    }
                }
            }
            if !model.authenticated {
                Text("需要先连接并认证车辆；未认证时无法扫描 BLE 寄存器。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var discoveryPhaseLabel: String {
        switch pipeline.scanPhase {
        case .idle: return "未开始"
        case .baseline: return "第一遍基线"
        case .awaitingSecondPass: return "等待第二遍"
        case .secondPass: return "第二遍对比"
        case .completed: return "已完成"
        case .cancelled: return "已取消"
        }
    }

    private var pipelineStatusLabel: String {
        switch pipeline.mode {
        case .idle: return "空闲"
        case .probing: return "探测中"
        case .recording: return "录制中"
        case .live: return "实时"
        }
    }

    private var liveCoPilotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.landscape.rotate")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("实时副仪表（驻车演示）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            Text("横屏全屏模拟器，由实时只读 BLE 遥测驱动当前主题；画面带「驻车演示」水印，请勿在骑行中观看。需要已连接并认证车辆。")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            AppButton(title: "打开副仪表（驻车演示）", icon: "play.rectangle.fill", tone: .accent, filled: true,
                      compact: true, disabled: !model.authenticated) {
                model.startLiveCoPilot()
                model.openLiveCoPilotSimulator()
                dismiss()
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var gpsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "location.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.green)
                Text("路测 GPS 轨迹（W2）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            Text("录制时同步记录 GPS 轨迹，回放页可在地图浮层中看到路线与移动标记。前台定位使用期间授权；后台记录仅在您主动开启并授予「始终」定位后才会运行，会明显增加耗电。")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $recordWithGPS) {
                Text("录制时同时记录 GPS 轨迹")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            .tint(Palette.green)
            Toggle(isOn: $locationRecorder.backgroundEnabled) {
                Text("允许后台记录 GPS（更耗电，需「始终」定位权限）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            .tint(Palette.amber)
            HStack(spacing: 8) {
                StatusBadge(text: locationRecorder.statusText,
                            icon: locationRecorder.isAuthorized ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                            color: locationRecorder.isAuthorized ? Palette.green : Palette.amber)
                if !locationRecorder.isAuthorized {
                    AppButton(title: "授权定位", icon: "location", tone: .secondary, compact: true, expand: false) {
                        locationRecorder.requestPermission()
                    }
                }
            }
            if let error = locationRecorder.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundColor(Palette.red)
            }
            if !locationRecorder.points.isEmpty {
                Text("已记录 \(locationRecorder.points.count) 个轨迹点")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var recordingsSection: some View {
        let comparisons = RoadTestAnalytics.comparisons(for: model.telemetryRecordings)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                Text("路测数据看板 · 录制（\(model.telemetryRecordings.count)）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                AppButton(title: "刷新", icon: "arrow.clockwise", tone: .neutral, compact: true, expand: false) {
                    model.refreshTelemetryRecordings()
                }
            }
            if model.telemetryRecordings.isEmpty {
                Text("暂无录制。完成一次带 GPS 的路测录制后，这里会出现里程、速度、电量与档位统计。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            } else {
                RoadTestDashboardOverview(comparisons: comparisons)
                Text("历史对比（最新在前，点按打开单次看板）")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
                ForEach(comparisons, id: \.summary.recordingID) { comparison in
                    RoadTestHistoryRow(comparison: comparison) {
                        openDashboard(comparison: comparison)
                    }
                }
                Text("录制管理（回放 / 导出 / 删除）")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
                ForEach(model.telemetryRecordings) { recording in
                    recordingRow(recording, comparisons: comparisons)
                }
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func openDashboard(comparison: RoadTestComparison) {
        guard let recording = model.telemetryRecordings.first(where: { $0.id == comparison.summary.recordingID }) else { return }
        dashboardSelection = RoadTestDashboardSelection(recording: recording, comparison: comparison)
    }

    private func recordingRow(_ recording: TelemetryRecording,
                              comparisons: [RoadTestComparison]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                    Text("\(recording.samples.count) 采样 · \(String(format: "%.1f", recording.durationSeconds)) 秒 · SN \(recording.vehicleSN ?? "—")")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if recording.isSynthetic {
                    StatusBadge(text: "合成示例", icon: "sparkles", color: Palette.toneB)
                }
                if recording.hasGPS {
                    StatusBadge(text: "含 GPS", icon: "location.fill", color: Palette.green)
                }
            }
            VStack(spacing: 6) {
                AdaptiveActionRow {
                    AppButton(title: "数据看板", icon: "chart.bar.xaxis", tone: .accent, filled: true,
                              compact: true, expand: true) {
                        if let comparison = comparisons.first(where: { $0.summary.recordingID == recording.id }) {
                            openDashboard(comparison: comparison)
                        }
                    }
                    AppButton(title: "在模拟器回放", icon: "play.fill", tone: .secondary,
                              compact: true, expand: true) {
                        selectedRecording = recording
                    }
                }
                if recording.hasGPS || !recording.isSynthetic {
                    AdaptiveActionRow {
                        if recording.hasGPS {
                            AppButton(title: "导出路测合成视频", icon: "film.stack", tone: .secondary,
                                      compact: true, expand: true) {
                                compositeRecording = recording
                            }
                        }
                        if !recording.isSynthetic {
                            AppButton(title: "删除", icon: "trash", tone: .danger, compact: true, expand: false) {
                                model.deleteTelemetryRecording(recording)
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func compositeThemePicker(_ recording: TelemetryRecording) -> some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("选择合成视频所用主题")
                        .font(.headline)
                        .foregroundColor(Palette.text)
                    Text("地图轨迹 + 仪表帧合成 1280×720 · \(recording.name)")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                    if AppModel.availableBuiltinThemes.isEmpty && model.localThemeFiles.filter({ $0.isValid }).isEmpty {
                        MessageBanner(tone: .warning, message: "没有可用主题，请先导入 .ntm 或确认内置主题。")
                    }
                    ForEach(AppModel.availableBuiltinThemes) { theme in
                        AppButton(title: "\(theme.title)（内置）", icon: "film.stack", tone: .accent, filled: true, compact: true) {
                            openCompositeExport(recording: recording, builtinTheme: theme)
                        }
                    }
                    ForEach(model.localThemeFiles.filter { $0.isValid }) { entry in
                        AppButton(title: "\(entry.displayName)（本机）", icon: "film.stack", tone: .secondary, compact: true) {
                            openCompositeExport(recording: recording, file: entry)
                        }
                    }
                    AppButton(title: "取消", icon: "xmark", tone: .neutral) {
                        compositeRecording = nil
                    }
                }
                .padding(Layout.screenPadding)
            }
        }
    }

    private func openCompositeExport(recording: TelemetryRecording, builtinTheme theme: BuiltinTheme) {
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            model.telemetryNotice = "内置 \(theme.title) 主题缺失，无法导出合成视频。"
            compositeRecording = nil
            return
        }
        loadCompositeTheme(recording: recording, themeName: theme.title, url: url)
    }

    private func openCompositeExport(recording: TelemetryRecording, file entry: ThemeFileEntry) {
        loadCompositeTheme(recording: recording, themeName: entry.displayName, url: entry.url)
    }

    private func loadCompositeTheme(recording: TelemetryRecording, themeName: String, url: URL) {
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            compositeRecording = nil
            if let data {
                compositeExport = CompositeExportRequest(recording: recording,
                                                         themeName: themeName,
                                                         themeData: data)
            } else {
                model.telemetryNotice = "无法读取主题文件，无法导出合成视频。"
            }
        }
    }

    private func replayThemePicker(_ recording: TelemetryRecording) -> some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("选择回放所用主题")
                        .font(.headline)
                        .foregroundColor(Palette.text)
                    Text("回放 \(recording.name) · 1x/2x/4x + 拖动 + 循环")
                        .font(.caption)
                        .foregroundColor(Palette.textSecondary)
                    if AppModel.availableBuiltinThemes.isEmpty && model.localThemeFiles.filter({ $0.isValid }).isEmpty {
                        MessageBanner(tone: .warning, message: "没有可用主题，请先导入 .ntm 或确认内置主题。")
                    }
                    ForEach(AppModel.availableBuiltinThemes) { theme in
                        AppButton(title: "\(theme.title)（内置）", icon: "play.fill", tone: .accent, filled: true, compact: true) {
                            model.openSimulatorReplay(recording: recording, builtinTheme: theme)
                            selectedRecording = nil
                            dismiss()
                        }
                    }
                    ForEach(model.localThemeFiles.filter { $0.isValid }) { entry in
                        AppButton(title: "\(entry.displayName)（本机）", icon: "play.fill", tone: .secondary, compact: true) {
                            model.openSimulatorReplay(recording: recording, file: entry)
                            selectedRecording = nil
                            dismiss()
                        }
                    }
                    AppButton(title: "取消", icon: "xmark", tone: .neutral) {
                        selectedRecording = nil
                    }
                }
                .padding(Layout.screenPadding)
            }
        }
    }
}

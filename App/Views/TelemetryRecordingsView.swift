import SwiftUI
import MiOSFlasherCore

/// F6 + W1 + W2 录制 / 回放 / 副仪表 / 路测 GPS 管理页。
struct TelemetryRecordingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var pipeline: TelemetryPipeline
    @StateObject private var locationRecorder = LocationTrackRecorder()
    @State private var recordWithGPS = true
    @State private var selectedRecording: TelemetryRecording?

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    honestCopyCard
                    liveSessionCard
                    liveCoPilotCard
                    gpsCard
                    recordingsSection
                    AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                        dismiss()
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
        }
        .onAppear {
            model.refreshTelemetryRecordings()
        }
        .onDisappear {
            // Do not stop an active recording on dismiss; user controls it explicitly.
        }
        .sheet(item: $selectedRecording) { recording in
            replayThemePicker(recording)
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
            if pipeline.mode == .recording {
                HStack(spacing: 8) {
                    StatusBadge(text: "已录制 \(pipeline.recordedSampleCount) 采样", icon: "waveform", color: Palette.green, filled: true)
                    if let sample = pipeline.latestSample {
                        Text("\(Int((sample.speedKmh ?? 0).rounded())) km/h · \(sample.gear ?? "-") · \(Int((sample.batteryPercent ?? 0).rounded()))%")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(Palette.textSecondary)
                    }
                }
            }
            AdaptiveActionRow {
                if pipeline.mode == .idle {
                    AppButton(title: "开始录制（只读）", icon: "record.circle", tone: .accent, filled: true,
                              compact: true, expand: true, disabled: !model.authenticated) {
                        if recordWithGPS && locationRecorder.points.isEmpty {
                            locationRecorder.start()
                        }
                        model.startTelemetryRecording()
                    }
                } else {
                    AppButton(title: "停止并保存", icon: "stop.circle", tone: .accent, filled: true,
                              compact: true, expand: true) {
                        let track = locationRecorder.stop()
                        if recordWithGPS && !track.points.isEmpty {
                            // Samples are stamped relative to pipeline start; GPS relative to its own start,
                            // both start ~together in this flow.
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                Text("录制列表（\(model.telemetryRecordings.count)）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                AppButton(title: "刷新", icon: "arrow.clockwise", tone: .neutral, compact: true, expand: false) {
                    model.refreshTelemetryRecordings()
                }
            }
            if model.telemetryRecordings.isEmpty {
                Text("暂无录制。开始录制或使用下方合成示例。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            } else {
                ForEach(model.telemetryRecordings) { recording in
                    recordingRow(recording)
                }
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func recordingRow(_ recording: TelemetryRecording) -> some View {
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
            AdaptiveActionRow {
                AppButton(title: "在模拟器回放", icon: "play.fill", tone: .accent, filled: true,
                          compact: true, expand: true) {
                    selectedRecording = recording
                }
                if !recording.isSynthetic {
                    AppButton(title: "删除", icon: "trash", tone: .danger, compact: true, expand: false) {
                        model.deleteTelemetryRecording(recording)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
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

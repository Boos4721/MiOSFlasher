import SwiftUI
import MiOSFlasherCore

private struct RoadTestShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// 路测合成视频导出面板：地图轨迹 + 仪表帧合成 1280×720，帧率 30/60（默认 60，
/// 与演示视频共用偏好），进度/取消，完成后保存到相册或分享，并读回验证帧率。
struct RoadTestCompositeExportView: View {
    let recording: TelemetryRecording
    let themeName: String
    let themeData: Data
    let onCancel: () -> Void

    @StateObject private var exporter = RoadTestCompositeExporter()
    @AppStorage(VideoExportFPSPreference.storageKey) private var fpsRaw = TourVideoFPS.defaultValue.rawValue
    @State private var includeDataPage = true
    @State private var shareItem: RoadTestShareItem?
    @State private var savingToPhotos = false
    @State private var savedToPhotos = false
    @State private var saveToast: String?
    @State private var saveToastIsError = false
    @State private var saveToastTask: Task<Void, Never>?
    @State private var photoAlert: PhotoSaveAlert?
    @Environment(\.dismiss) private var dismiss

    private var fps: TourVideoFPS { TourVideoFPS.normalized(fpsRaw) }

    private var plan: RoadTestVideoPlan? {
        try? RoadTestVideoPlan(recording: recording, fps: fps.rawValue,
                               includeDataPage: includeDataPage)
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if let preview = exporter.previewImage {
                        Image(uiImage: preview)
                            .resizable()
                            .aspectRatio(1280.0 / 720.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                            .accessibilityIdentifier("roadtest-export-preview")
                    }
                    if exporter.isExporting, let progress = exporter.progress {
                        exportingCard(progress)
                    } else if let url = exporter.outputURL {
                        doneCard(url)
                    } else if let error = exporter.errorMessage {
                        MessageBanner(tone: .error, message: error, title: "导出失败")
                    } else {
                        optionsCard
                    }
                    if !exporter.isExporting && exporter.outputURL == nil {
                        AppButton(title: "开始导出合成视频", icon: "film.stack",
                                  tone: .accent, filled: true) {
                            exporter.export(recording: recording,
                                            themeData: themeData,
                                            themeTitle: themeName,
                                            fps: fps.rawValue,
                                            includeDataPage: includeDataPage)
                        }
                    }
                    AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                        close()
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
        }
        .onDisappear {
            if exporter.isExporting { exporter.cancel() }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .photoSaveAlert($photoAlert)
        .onAppear {
            #if DEBUG
            if UIDemo.roadTestExportDemo {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("MiOSFlasher-RoadTest-demo.mp4")
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: Data([0, 0, 0, 0]))
                }
                exporter.applyDemoOutput(url: url, preview: UIDemo.roadTestPreviewImage())
                savedToPhotos = true
                saveToast = "已保存到相册"
                saveToastIsError = false
            }
            #endif
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("路测合成视频 · \(themeName)")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .lineLimit(2)
                Text("地图轨迹 + 仪表帧 · 1280×720 @ \(fps.rawValue)fps · \(recording.name)")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            }
            Spacer(minLength: 0)
            Button {
                close()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("关闭合成视频导出面板")
        }
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            fpsPicker
            dataPageToggle
            if let plan {
                InsetPanel {
                    VStack(alignment: .leading, spacing: 4) {
                        KeyValueRow(key: "帧率", value: "\(plan.fps) fps（固定步长 dt = 1/\(plan.fps) 秒）")
                        KeyValueRow(key: "录制段", value: "\(plan.recordingFrameCount) 帧 · \(String(format: "%.1f", plan.recordingDuration)) 秒")
                        KeyValueRow(key: "数据页", value: plan.includeDataPage
                                    ? "片尾 \(plan.dataPageFrameCount) 帧 · \(String(format: "%.0f", plan.dataPageDuration)) 秒"
                                    : "关闭")
                        KeyValueRow(key: "总帧数", value: "\(plan.frameCount) 帧")
                        KeyValueRow(key: "总时长", value: String(format: "%.1f 秒", plan.duration))
                        KeyValueRow(key: "分辨率", value: "1280 × 720（地图 426 + 仪表 854×480）")
                        KeyValueRow(key: "GPS 点", value: "\(recording.gpsTrack?.points.count ?? 0) 个")
                    }
                }
                .accessibilityIdentifier("roadtest-export-plan-summary")
            }
            Text("地图底图需要网络加载；离线时自动回退为网格面板，轨迹与标记照常绘制。导出在本地完成，不会连接车辆。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var dataPageToggle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $includeDataPage) {
                Text("附加数据图表页（片尾 4 秒）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            .tint(Palette.toneA)
            .accessibilityIdentifier("roadtest-export-datapage-toggle")
            Text("片尾停留一页路测汇总：里程、最高/平均速度、速度与电量曲线、档位分布。只用真实录制值，无数据处标「无数据」。")
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fpsPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("导出帧率")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            HStack(spacing: 8) {
                ForEach(TourVideoFPS.allCases) { option in
                    fpsOptionButton(option)
                }
            }
            Text(fps == .fps60
                 ? "默认 60 fps：动作更流畅，文件更大、导出稍慢；导出后读回视频轨道验证帧率。"
                 : "30 fps：文件更小、导出更快；动作流畅度略低于 60 fps。")
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("roadtest-export-fps-picker")
    }

    private func fpsOptionButton(_ option: TourVideoFPS) -> some View {
        let selected = fps == option
        return Button {
            fpsRaw = option.rawValue
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.footnote)
                    .foregroundColor(selected ? Palette.toneA : Palette.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text(option.detail)
                        .font(.caption2)
                        .foregroundColor(option == .fps30 ? Palette.green : Palette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("roadtest-export-fps-\(option.rawValue)")
        .accessibilityLabel("\(option.title)，\(option.detail)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func exportingCard(_ progress: RoadTestExportProgress) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                Text("正在合成 \(progress.completedFrames) / \(progress.plan.frameCount) 帧")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Text("\(Int((progress.fraction * 100).rounded()))%")
                    .font(.system(.footnote, design: .monospaced).weight(.bold))
                    .foregroundColor(Palette.toneA)
            }
            ProgressView(value: progress.fraction)
                .tint(Palette.toneA)
            if progress.isDataPagePhase {
                Text("正在生成片尾数据图表页（\(progress.dataPageCompletedFrames) / \(progress.plan.dataPageFrameCount) 帧）")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneA)
            } else {
                Text("录制时间 \(RoadTestOverlayFormatter.elapsedText(progress.currentTime)) / \(RoadTestOverlayFormatter.elapsedText(progress.plan.recordingDuration))")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            }
            AppButton(title: "取消导出", icon: "stop.circle", tone: .danger, compact: true, expand: false) {
                exporter.cancel()
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("roadtest-export-progress")
    }

    private func doneCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: .success, message: "导出完成：\(url.lastPathComponent)", title: "路测合成视频已生成")
            if let info = exporter.outputInfo {
                InsetPanel {
                    VStack(alignment: .leading, spacing: 4) {
                        KeyValueRow(key: "读回帧率", value: String(format: "%.1f fps", info.nominalFrameRate))
                        KeyValueRow(key: "读回帧数", value: "\(info.frameCount) 帧")
                        KeyValueRow(key: "读回分辨率", value: "\(Int(info.naturalWidth)) × \(Int(info.naturalHeight))")
                        KeyValueRow(key: "读回时长", value: String(format: "%.2f 秒", info.durationSeconds))
                    }
                }
                .accessibilityIdentifier("roadtest-export-readback")
            }
            AdaptiveActionRow {
                AppButton(title: savedToPhotos ? "已保存到相册" : "保存到相册",
                          icon: savedToPhotos ? "checkmark.circle.fill" : "photo.badge.arrow.down",
                          tone: .accent,
                          filled: true,
                          compact: true,
                          expand: true,
                          disabled: savingToPhotos,
                          accessibilityLabel: "将合成视频保存到相册") {
                    saveVideoToPhotos(url)
                }
                AppButton(title: "分享 / 保存", icon: "square.and.arrow.up", tone: .secondary, compact: true, expand: true) {
                    shareItem = RoadTestShareItem(url: url)
                }
                AppButton(title: "重新导出", icon: "arrow.clockwise", tone: .neutral, compact: true, expand: false) {
                    exporter.cleanupTempFile()
                    savedToPhotos = false
                    exporter.export(recording: recording,
                                    themeData: themeData,
                                    themeTitle: themeName,
                                    fps: fps.rawValue,
                                    includeDataPage: includeDataPage)
                }
            }
            if let saveToast {
                PhotoSaveToast(text: saveToast, isError: saveToastIsError)
                    .accessibilityIdentifier("roadtest-export-save-toast")
            }
            Text("「保存到相册」仅申请添加权限（不会读取相册内容）；临时文件在关闭面板或开始下一次导出时自动清理。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("roadtest-export-done")
    }

    private func saveVideoToPhotos(_ url: URL) {
        guard !savingToPhotos else { return }
        savingToPhotos = true
        Task {
            defer { savingToPhotos = false }
            do {
                try await PhotoLibrarySaver.saveVideo(at: url)
                savedToPhotos = true
                showSaveToast("已保存到相册")
            } catch PhotoLibrarySaveError.permissionDenied {
                photoAlert = PhotoSaveAlert(kind: .permissionDenied)
            } catch {
                let message = (error as? PhotoLibrarySaveError)?.message ?? "保存失败：\(error.localizedDescription)"
                showSaveToast(message, error: true)
            }
        }
    }

    private func showSaveToast(_ text: String, error: Bool = false) {
        saveToast = text
        saveToastIsError = error
        saveToastTask?.cancel()
        saveToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            saveToast = nil
        }
    }

    private func close() {
        if exporter.isExporting { exporter.cancel() }
        exporter.cleanupTempFile()
        onCancel()
        dismiss()
    }
}

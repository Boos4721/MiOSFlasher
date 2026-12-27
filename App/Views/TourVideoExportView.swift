import SwiftUI
import MiOSFlasherCore

private struct TourExportShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// F7 演示视频导出 MP4 面板：帧率选择（30/60，默认 60）、字幕开关（默认关，每次打开默认关）、进度、取消、完成后分享。
struct TourVideoExportView: View {
    let themeName: String
    let themeData: Data
    let onCancel: () -> Void

    @ObservedObject private var exporter = TourVideoExporter.shared
    @State private var includeCaptions = false
    /// 自定义预设演示（build64）：选中的模拟器预设（含用户自定义）作为演示基底；空 = 默认场景。
    @AppStorage("tourExportPresetID") private var presetIDRaw = ""
    @State private var presets: [SimulatorPreset] = []
    /// build65：「新建自定义预设」编辑表单；build66：编辑也是同一完整表单。
    @State private var showCustomEditor = false
    /// build66：正在编辑的自定义预设（nil = 新建）。
    @State private var editingPreset: SimulatorPreset?
    @State private var customPresetError: String?
    private var selectedPreset: SimulatorPreset? {
        presets.first { $0.id.uuidString == presetIDRaw }
    }
    private var presetBaseState: ThemeSimulatorState? {
        selectedPreset?.applied(to: .cockpitDefault)
    }
    /// 帧率选择持久化（演示视频，默认 60）。
    @AppStorage(VideoExportFPSPreference.storageKey) private var fpsRaw = TourVideoFPS.defaultValue.rawValue
    @State private var shareItem: TourExportShareItem?
    @State private var savingToPhotos = false
    @State private var savedToPhotos = false
    @State private var saveToast: String?
    @State private var saveToastIsError = false
    @State private var saveToastTask: Task<Void, Never>?
    @State private var photoAlert: PhotoSaveAlert?
    @Environment(\.dismiss) private var dismiss

    private var fps: TourVideoFPS { TourVideoFPS.normalized(fpsRaw) }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if !exporter.isExporting, exporter.outputURL == nil,
                       let checkpoint = exporter.checkpointSummary {
                        checkpointCard(checkpoint)
                    } else if !exporter.isExporting, exporter.outputURL == nil,
                              let interrupted = exporter.interruptedCheckpoint {
                        MessageBanner(tone: .warning, message: interrupted, title: "上次导出被中断")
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
                        AppButton(title: exporter.checkpointSummary == nil ? "开始导出" : "放弃断点并重新导出",
                                  icon: "square.and.arrow.up.on.square",
                                  tone: .accent, filled: true) {
                            exporter.export(themeData: themeData,
                                            themeTitle: themeName,
                                            includeCaptions: includeCaptions,
                                            fps: fps.rawValue,
                                            baseState: presetBaseState,
                                            presetName: selectedPreset?.name)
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
        // build72：切后台/锁屏/关面板不取消，后台继续导出；只有点「取消导出」才取消。
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .sheet(isPresented: $showCustomEditor) {
            CustomPresetEditorView(existingNames: editorExistingNames,
                                   editing: editingPreset,
                                   onCancel: { closeCustomEditor() },
                                   onSave: { draft in saveCustomPreset(draft) })
                .appSheetPresentation()
        }
        .photoSaveAlert($photoAlert)
        .onAppear {
            presets = SimulatorPresetStore().load()
            if !presetIDRaw.isEmpty, selectedPreset == nil { presetIDRaw = "" }
            #if DEBUG
            if let demo = UIDemo.tourExportDemo {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("MiOSFlasher-Tour-demo.mp4")
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: Data([0, 0, 0, 0]))
                }
                exporter.applyDemoOutput(url: url)
                if demo == "saved" {
                    savedToPhotos = true
                    saveToast = "已保存到相册"
                    saveToastIsError = false
                }
            }
            #endif
        }
    }

    private func checkpointCard(_ checkpoint: TourExportCheckpoint) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(
                tone: .warning,
                message: "上次演示视频导出（\(checkpoint.themeTitle)）已完成 \(checkpoint.completedFrames)/\(checkpoint.totalFrames) 帧并保存检查点（占用约 \(String(format: "%.1f", Double(exporter.checkpointDiskBytes) / 1_048_576)) MB）。可从断点续导，不用从头来；切后台/锁屏会尽量继续，被系统暂停后回到这里续导。",
                title: exporter.isCheckpointPaused ? "导出已暂停，可续导" : "上次导出被中断，可续导")
            AppButton(title: "从断点续导（\(checkpoint.completedFrames)/\(checkpoint.totalFrames) 帧）",
                      icon: "play.circle.fill", tone: .accent, filled: true) {
                exporter.resumeCheckpoint()
            }
            AppButton(title: "删除检查点", icon: "trash", tone: .danger) {
                exporter.deleteCheckpoint()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("导出演示视频 · \(themeName)")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .lineLimit(2)
                Text("固定 dt 步进 · H.264 854×480 @ \(fps.rawValue)fps · 约 \(Int(TourVideoPlan(fps: fps.rawValue).duration.rounded())) 秒")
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
            .accessibilityLabel("关闭导出面板")
        }
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            presetPicker
            fpsPicker
            Toggle(isOn: $includeCaptions) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("烧录场景字幕")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text("在视频左下角叠加当前场景名称（如「全屏加速」）")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                }
            }
            .tint(Palette.toneA)
            let plan = TourVideoPlan(fps: fps.rawValue, includeCaptions: includeCaptions)
            InsetPanel {
                VStack(alignment: .leading, spacing: 4) {
                    KeyValueRow(key: "帧率", value: "\(plan.fps) fps（固定步长 dt = 1/\(plan.fps) 秒）")
                    KeyValueRow(key: "帧数", value: "\(plan.frameCount) 帧")
                    KeyValueRow(key: "时长", value: String(format: "%.2f 秒", plan.duration))
                    KeyValueRow(key: "分辨率", value: "\(TourVideoPlan.width) × \(TourVideoPlan.height) @ \(plan.fps) fps")
                    KeyValueRow(key: "场景", value: "\(plan.sceneCount) 幕 × \(String(format: "%.0f", plan.sceneDuration)) 秒")
                    KeyValueRow(key: "演示预设", value: selectedPreset?.name ?? "默认场景")
                }
            }
            .accessibilityIdentifier("tour-export-plan-summary")
            Text("导出在本地离线完成，不会连接车辆或网络；原生管线分段落盘，可切后台/锁屏继续，灵动岛看进度、完成发通知。系统后台时间到期会暂停并保留检查点，回到 App 从断点续导；保持充电可提高后台完成概率。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var builtInPresets: [SimulatorPreset] {
        presets.filter { $0.isBuiltIn }
    }

    private var customPresets: [SimulatorPreset] {
        presets.filter { !$0.isBuiltIn }
    }

    private var presetPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("演示预设")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Button {
                    editingPreset = nil
                    showCustomEditor = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                            .font(.caption2.weight(.semibold))
                        Text("新建自定义预设")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(Palette.toneA)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Palette.toneA.opacity(0.14)))
                    .overlay(Capsule().stroke(Palette.toneA.opacity(0.38), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("＋ 新建自定义预设")
                .accessibilityIdentifier("tour-export-new-custom-preset")
            }
            presetGroupLabel("默认场景", identifier: "tour-export-preset-group-default")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    presetChip(title: "默认场景", icon: "play.rectangle", selected: selectedPreset == nil) {
                        presetIDRaw = ""
                    }
                }
            }
            presetGroupLabel("内置预设", identifier: "tour-export-preset-group-builtin")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(builtInPresets) { preset in
                        presetChip(title: preset.name,
                                   icon: "star.fill",
                                   selected: selectedPreset?.id == preset.id) {
                            presetIDRaw = preset.id.uuidString
                        }
                    }
                }
            }
            presetGroupLabel("我的自定义预设", identifier: "tour-export-preset-group-custom")
            if customPresets.isEmpty {
                Text("还没有自定义预设：点上面「新建自定义预设」，在完整表单里填名称/车速/档位/电量/电源/灯光/天气日夜/来电/页面/音乐音量/胎压，保存后会自动选中作为演示基底；选中后还能点「编辑自定义预设」再次修改。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                        .fill(Palette.surfaceInset))
                    .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                        .stroke(Palette.border, lineWidth: 1))
                    .accessibilityIdentifier("tour-export-custom-preset-empty")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(customPresets) { preset in
                            presetChip(title: preset.name,
                                       icon: "bookmark.fill",
                                       selected: selectedPreset?.id == preset.id,
                                       isCustom: true,
                                       identifier: "tour-export-custom-preset-\(preset.id.uuidString)") {
                                presetIDRaw = preset.id.uuidString
                            }
                        }
                    }
                }
                if let selected = selectedPreset, !selected.isBuiltIn {
                    AppButton(title: "编辑自定义预设「\(selected.name)」",
                              icon: "slider.horizontal.3",
                              tone: .secondary,
                              compact: true,
                              expand: true,
                              accessibilityLabel: "编辑自定义预设 \(selected.name)") {
                        editingPreset = selected
                        showCustomEditor = true
                    }
                    .accessibilityIdentifier("tour-export-edit-custom-preset")
                }
            }
            if let error = customPresetError {
                MessageBanner(tone: .error, message: error)
                    .accessibilityIdentifier("tour-export-custom-preset-error")
            }
            Text(selectedPreset.map { "以\($0.isBuiltIn ? "内置" : "自定义")预设「\($0.name)」为基底（\($0.summary)）：电量/天气日夜/里程/胎压/音乐跟随预设，档位车速仍按演示脚本。" + ($0.isBuiltIn ? "" : "可在上面「编辑自定义预设」改完保存。") }
                 ?? "默认驾驶舱基底；也可选内置预设或「我的自定义预设」（自定义预设可在这里完整新建与编辑）。")
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("tour-export-preset-picker")
    }

    private func presetGroupLabel(_ title: String, identifier: String) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundColor(Palette.textSecondary)
            .accessibilityIdentifier(identifier)
    }

    private func presetChip(title: String, icon: String, selected: Bool,
                            isCustom: Bool = false,
                            identifier: String? = nil,
                            action: @escaping () -> Void) -> some View {
        let tint = isCustom ? Palette.toneA : (selected ? Palette.toneA : Palette.textSecondary)
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if isCustom {
                    Text("自定义")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Palette.toneA)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Palette.toneA.opacity(0.18)))
                }
            }
            .foregroundColor(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset))
            .overlay(Capsule().stroke(selected ? Palette.toneA.opacity(0.55)
                                        : (isCustom ? Palette.toneA.opacity(0.35) : Palette.border),
                                      lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(isCustom ? "自定义演示预设 \(title)" : "演示预设 \(title)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(identifier ?? "tour-export-preset-\(title)")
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
        .accessibilityIdentifier("tour-export-fps-picker")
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
            .padding(Layout.rowPadding)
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
        .accessibilityIdentifier("tour-export-fps-\(option.rawValue)")
        .accessibilityLabel("\(option.title)，\(option.detail)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func exportingCard(_ progress: TourExportProgress) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                Text("正在导出 \(progress.completedFrames) / \(progress.plan.frameCount) 帧")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Text("\(Int((progress.fraction * 100).rounded()))%")
                    .font(.system(.footnote, design: .monospaced).weight(.bold))
                    .foregroundColor(Palette.toneA)
            }
            ProgressView(value: progress.fraction)
                .animation(Motion.standard, value: progress.fraction)
                .tint(Palette.toneA)
            Text("当前场景：\(progress.currentSceneTitle)"
                 + (exporter.framesPerSecond > 0
                    ? " · \(Int(exporter.framesPerSecond.rounded())) 帧/秒" : "")
                 + (exporter.estimatedRemainingSeconds.map {
                        " · 剩余约 \(Int($0.rounded(.up))) 秒" } ?? ""))
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
            HStack(spacing: 8) {
                AppButton(title: "后台继续导出", icon: "arrow.down.app", tone: .accent, compact: true, expand: false) {
                    close()
                }
                AppButton(title: "取消导出", icon: "stop.circle", tone: .danger, compact: true, expand: false) {
                    exporter.cancel()
                }
            }
            Text("关闭面板或切后台/锁屏不会取消导出；系统挂起时回到 App 自动继续。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
        .accessibilityIdentifier("tour-export-progress")
    }

    private func doneCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: .success, message: "导出完成：\(url.lastPathComponent)", title: "演示视频已生成")
            AdaptiveActionRow {
                AppButton(title: savedToPhotos ? "已保存到相册" : "保存到相册",
                          icon: savedToPhotos ? "checkmark.circle.fill" : "photo.badge.arrow.down",
                          tone: .accent,
                          filled: true,
                          compact: true,
                          expand: true,
                          disabled: savingToPhotos,
                          accessibilityLabel: "将导出的视频保存到相册") {
                    saveVideoToPhotos(url)
                }
                AppButton(title: "分享 / 保存", icon: "square.and.arrow.up", tone: .secondary, compact: true, expand: true) {
                    shareItem = TourExportShareItem(url: url)
                }
                AppButton(title: "重新导出", icon: "arrow.clockwise", tone: .neutral, compact: true, expand: false) {
                    exporter.cleanupTempFile()
                    savedToPhotos = false
                    exporter.export(themeData: themeData,
                                    themeTitle: themeName,
                                    includeCaptions: includeCaptions,
                                    fps: fps.rawValue,
                                    baseState: presetBaseState,
                                    presetName: selectedPreset?.name)
                }
            }
            if let saveToast = saveToast {
                PhotoSaveToast(text: saveToast, isError: saveToastIsError)
                    .accessibilityIdentifier("tour-export-save-toast")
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
        .accessibilityIdentifier("tour-export-done")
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
                let message = (error as? PhotoLibrarySaveError)?.message ?? FriendlyError.message(for: error, context: "保存到相册")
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

    /// 新建/编辑自定义预设（build66）：新建写入、编辑原地更新（保留 id/createdAt），一律 isBuiltIn = false；保存后刷新列表并保持选中作演示基底。
    private func saveCustomPreset(_ draft: SimulatorCustomPresetDraft) {
        let store = SimulatorPresetStore()
        do {
            let saved: SimulatorPreset
            if let editing = editingPreset {
                saved = try store.update(id: editing.id, draft: draft)
            } else {
                saved = try store.addCustom(draft)
            }
            presets = store.load()
            presetIDRaw = saved.id.uuidString
            customPresetError = nil
            closeCustomEditor()
        } catch {
            customPresetError = FriendlyError.message(for: error, context: "保存自定义预设")
            closeCustomEditor()
        }
    }

    private func closeCustomEditor() {
        showCustomEditor = false
        editingPreset = nil
    }

    /// 同名校验集合：编辑时排除自身。
    private var editorExistingNames: Set<String> {
        Set(presets.filter { $0.id != editingPreset?.id }.map(\.name))
    }

    private func close() {
        // build72：导出中关闭面板 = 转后台继续，不取消；完成通知会提醒回来保存。
        // 已完成但未保存的临时文件也保留，重新打开面板仍可保存/分享，
        // 下一次导出开始时才清理。
        onCancel()
        dismiss()
    }
}

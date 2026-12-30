import SwiftUI
import MiOSFlasherCore

struct SimulatorPresetNameRequest: Identifiable {
    enum Mode {
        case save
        case rename(SimulatorPreset)
    }

    let id = UUID()
    let mode: Mode

    var title: String {
        switch mode {
        case .save: return "新建自定义预设"
        case .rename: return "重命名预设"
        }
    }

    var confirmTitle: String {
        switch mode {
        case .save: return "保存"
        case .rename: return "保存名称"
        }
    }

    var initialName: String {
        switch mode {
        case .save: return ""
        case .rename(let preset): return preset.name
        }
    }

    var message: String {
        switch mode {
        case .save:
            return "给当前模拟器场景起个名字（档位、车速、电量、天气/日夜、来电、设置、音乐音量等），保存后会出现在「我的自定义预设」里，点击即可一键还原。"
        case .rename(let preset):
            return "当前名称：\(preset.name)"
        }
    }
}

struct SimulatorPresetShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// 模拟器「场景预设」面板（build65）：顶部「＋ 新建自定义预设」主按钮，列表分「我的自定义预设」与「内置预设」两个分区；点击应用，长按播放演示/重命名/删除/导出。
struct SimulatorPresetsPanel: View {
    let presets: [SimulatorPreset]
    let appliedPresetID: UUID?
    let feedback: String?
    let feedbackIsError: Bool
    let onApply: (SimulatorPreset) -> Void
    let onRequestSave: () -> Void
    let onRequestRename: (SimulatorPreset) -> Void
    let onDelete: (SimulatorPreset) -> Void
    let onExport: (SimulatorPreset) -> Void
    let onImport: () -> Void
    var onPlayDemo: ((SimulatorPreset) -> Void)? = nil
    /// build66：打开完整编辑表单（新建/编辑自定义预设）。
    var onRequestFullEditor: (() -> Void)? = nil
    var onRequestEdit: ((SimulatorPreset) -> Void)? = nil
    /// build66：复制为自定义预设（内置/自定义都可复制）。
    var onDuplicate: ((SimulatorPreset) -> Void)? = nil

    /// 预设区默认折叠，点标题行展开；iOS 17 以下展开只淡入（Motion.expand），
    /// 避免长列表高度变化叠阴影残影，iOS 17+ 保持 spring。
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(Motion.expand) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bookmark.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.toneA)
                    Text("场景预设")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Text("\(presets.count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Palette.surfaceInset))
                    Spacer(minLength: 0)
                    Text(isExpanded ? "收起" : "展开")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Palette.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(isExpanded ? "收起场景预设" : "展开场景预设，共 \(presets.count) 个")
            .accessibilityIdentifier("simulator-presets-toggle")
            if isExpanded {
            VStack(alignment: .leading, spacing: 8) {
                Text("点按应用，长按更多操作")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AppButton(title: "＋ 新建自定义预设",
                          icon: "plus.circle.fill",
                          tone: .accent,
                          filled: true,
                          expand: true,
                          accessibilityLabel: "新建自定义预设，保存当前场景") {
                    onRequestSave()
                }
                .accessibilityIdentifier("simulator-preset-new-custom")
                if let onRequestFullEditor {
                    AppButton(title: "完整编辑新建（自定义所有字段）",
                              icon: "slider.horizontal.3",
                              tone: .secondary,
                              compact: true,
                              expand: true,
                              accessibilityLabel: "打开完整编辑表单新建自定义预设") {
                        onRequestFullEditor()
                    }
                    .accessibilityIdentifier("simulator-preset-new-custom-full")
                }
                Text("保存当前场景，或完整编辑新建")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                sectionHeader("我的自定义预设", count: customPresets.count, identifier: "simulator-preset-custom-section")
                if customPresets.isEmpty {
                    emptyCustomPresetsHint
                } else {
                    VStack(spacing: 6) {
                        ForEach(customPresets) { preset in
                            presetRow(preset)
                        }
                    }
                }
                sectionHeader("内置预设", count: builtInPresets.count, identifier: "simulator-preset-builtin-section")
                VStack(spacing: 6) {
                    ForEach(builtInPresets) { preset in
                        presetRow(preset)
                    }
                }
                AdaptiveActionRow {
                    AppButton(title: "导入预设",
                              icon: "square.and.arrow.down",
                              tone: .secondary,
                              compact: true,
                              expand: true,
                              accessibilityLabel: "导入预设 JSON") {
                        onImport()
                    }
                }
                if let feedback = feedback {
                    MessageBanner(tone: feedbackIsError ? .error : .success, message: feedback)
                        .accessibilityIdentifier("simulator-preset-feedback")
                }
            }
            .transition(.opacity)
            }
            if !isExpanded, let feedback = feedback {
                MessageBanner(tone: feedbackIsError ? .error : .success, message: feedback)
                    .accessibilityIdentifier("simulator-preset-feedback")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        // iOS 17 以下阴影降级防长滑残影，17+ 保持原样。
        .shadow(color: Palette.cardShadow,
                radius: Motion.isLegacyOS ? 2 : 6, x: 0, y: Motion.isLegacyOS ? 1 : 2)
        .accessibilityIdentifier("simulator-presets-card")
    }

    private var customPresets: [SimulatorPreset] {
        presets.filter { !$0.isBuiltIn }
    }

    private var builtInPresets: [SimulatorPreset] {
        presets.filter { $0.isBuiltIn }
    }

    private func sectionHeader(_ title: String, count: Int, identifier: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundColor(Palette.text)
            Text("\(count)")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Palette.textSecondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Palette.surfaceInset))
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，共 \(count) 个")
        .accessibilityIdentifier(identifier)
    }

    private var emptyCustomPresetsHint: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("还没有自定义预设")
                .font(.caption.weight(.semibold))
                .foregroundColor(Palette.text)
            Text("暂无自定义预设")
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous)
                .fill(Palette.surfaceInset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .accessibilityIdentifier("simulator-preset-custom-empty")
    }

    @ViewBuilder
    private func presetRow(_ preset: SimulatorPreset) -> some View {
        if preset.isBuiltIn || onRequestEdit == nil {
            presetRowBody(preset)
        } else {
            HStack(spacing: 6) {
                presetRowBody(preset)
                Button {
                    onRequestEdit?(preset)
                } label: {
                    Image(systemName: "pencil.circle.fill")
                        .font(.title3)
                        .foregroundColor(Palette.toneA)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("编辑自定义预设 \(preset.name)")
                .accessibilityIdentifier("simulator-preset-edit-\(preset.id.uuidString)")
            }
        }
    }

    private func presetRowBody(_ preset: SimulatorPreset) -> some View {
        let selected = appliedPresetID == preset.id
        return Button {
            onApply(preset)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: preset.isBuiltIn ? "star.fill" : "bookmark.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(preset.isBuiltIn ? Palette.toneB : Palette.toneA)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(preset.name)
                            .font(.caption.weight(selected ? .bold : .semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(1)
                        if preset.isBuiltIn {
                            Text("内置")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(Palette.toneB)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Palette.toneB.opacity(0.14)))
                        } else {
                            Text("自定义")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(Palette.toneA)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Palette.toneA.opacity(0.16)))
                                .accessibilityIdentifier("simulator-preset-custom-badge")
                        }
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundColor(Palette.green)
                        }
                        Spacer(minLength: 0)
                    }
                    Text(preset.summary)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Image(systemName: "play.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous)
                    .fill(selected ? Palette.toneA.opacity(0.16) : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous)
                    .stroke(selected ? Palette.toneA.opacity(0.6) : Palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .contextMenu {
            if let onPlayDemo {
                Button {
                    onPlayDemo(preset)
                } label: {
                    Label("用此预设播放演示", systemImage: "play.rectangle.fill")
                }
            }
            Button {
                onExport(preset)
            } label: {
                Label("导出 JSON", systemImage: "square.and.arrow.up")
            }
            if !preset.isBuiltIn {
                if let onRequestEdit {
                    Button {
                        onRequestEdit(preset)
                    } label: {
                        Label("编辑自定义预设", systemImage: "slider.horizontal.3")
                    }
                }
                Button {
                    onRequestRename(preset)
                } label: {
                    Label("重命名", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    onDelete(preset)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
            if let onDuplicate {
                Button {
                    onDuplicate(preset)
                } label: {
                    Label("复制为自定义预设", systemImage: "plus.square.on.square")
                }
            }
        }
        .accessibilityLabel("\(preset.name)：\(preset.summary)")
        .accessibilityHint(preset.isBuiltIn ? "内置预设，点击应用，长按可用此预设播放演示、复制为自定义预设或导出" : "自定义预设，点击应用，点铅笔编辑，长按可播放演示、编辑、重命名、复制、删除或导出")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("simulator-preset-\(preset.isBuiltIn ? preset.name : preset.id.uuidString)")
    }
}

struct SimulatorPresetNameDialog: View {
    let title: String
    let message: String
    let initialName: String
    let confirmTitle: String
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onConfirm: (String) -> Void

    @State private var text: String
    @State private var attemptedSubmit = false
    @FocusState private var focused: Bool

    init(title: String,
         message: String,
         initialName: String,
         confirmTitle: String,
         existingNames: Set<String>,
         onCancel: @escaping () -> Void,
         onConfirm: @escaping (String) -> Void) {
        self.title = title
        self.message = message
        self.initialName = initialName
        self.confirmTitle = confirmTitle
        self.existingNames = existingNames
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _text = State(initialValue: initialName)
    }

    private var trimmedName: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var errorText: String? {
        if trimmedName.isEmpty {
            return attemptedSubmit ? "预设名称不能为空。" : nil
        }
        if trimmedName.count > SimulatorPreset.maxNameLength {
            return "预设名称不超过 \(SimulatorPreset.maxNameLength) 个字符。"
        }
        if existingNames.contains(trimmedName) {
            return "已存在同名预设，请换一个名称。"
        }
        return nil
    }

    private var validName: String? {
        guard errorText == nil, !trimmedName.isEmpty else { return nil }
        return trimmedName
    }

    var body: some View {
        ZStack {
            Palette.scrim
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "bookmark.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.toneA)
                    Text(title)
                        .font(.headline)
                        .foregroundColor(Palette.text)
                    Spacer(minLength: 0)
                }
                Text(message)
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("预设名称", text: $text)
                    .font(.footnote)
                    .foregroundColor(Palette.text)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(errorText == nil ? Palette.border : Palette.red.opacity(0.6), lineWidth: 1)
                    )
                    .accessibilityLabel("预设名称")
                    .accessibilityIdentifier("simulator-preset-name-field")
                if let error = errorText {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(Palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("最多 \(SimulatorPreset.maxNameLength) 个字符")
                        .font(.caption)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                AdaptiveActionRow {
                    AppButton(title: "取消", tone: .neutral) {
                        onCancel()
                    }
                    AppButton(title: confirmTitle,
                              icon: "checkmark",
                              tone: .accent,
                              filled: true,
                              disabled: validName == nil,
                              accessibilityLabel: confirmTitle) {
                        submit()
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 360)
            .background(
                RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                    .fill(Palette.surface)
                    .shadow(color: Palette.cardShadow, radius: Motion.isLegacyOS ? 4 : 24, x: 0, y: Motion.isLegacyOS ? 2 : 10)
            )
            .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .padding(.horizontal, 24)
            .onAppear { focused = true }
        }
    }

    private func submit() {
        attemptedSubmit = true
        guard let name = validName else { return }
        onConfirm(name)
    }
}

import SwiftUI
import MiOSFlasherCore

/// 「新建自定义预设」编辑表单（build65）：演示视频导出面板入口用。
/// 名称必填，电量滑杆、天气类型、白天/夜间、动能回收开关+强度、音乐播放开关；
/// 保存后写入 SimulatorPresetStore（isBuiltIn = false）。
struct CustomPresetEditorView: View {
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onSave: (SimulatorCustomPresetDraft) -> Void

    @State private var name = ""
    @State private var batteryPercent: Double = 70
    @State private var weatherType = 1
    @State private var isDay = true
    @State private var regenActive = false
    @State private var regenLevel: Double = 0.6
    @State private var musicPlaying = true
    @State private var attemptedSubmit = false
    @FocusState private var nameFocused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameError: String? {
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

    private var draft: SimulatorCustomPresetDraft? {
        guard nameError == nil, !trimmedName.isEmpty else { return nil }
        return SimulatorCustomPresetDraft(name: trimmedName,
                                          batteryPercent: batteryPercent,
                                          weatherType: weatherType,
                                          isDay: isDay,
                                          regenActive: regenActive,
                                          regenLevel: regenLevel,
                                          musicPlaying: musicPlaying)
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    nameField
                    batteryField
                    weatherField
                    dayNightField
                    regenField
                    musicField
                    if let draft = draft {
                        Text("保存后作为自定义预设：\(SimulatorSceneSnapshot(state: draft.makeState()).summary)")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("custom-preset-preview-summary")
                    }
                    AdaptiveActionRow {
                        AppButton(title: "取消", tone: .neutral, expand: true,
                                  accessibilityLabel: "取消新建自定义预设") {
                            onCancel()
                        }
                        AppButton(title: "保存自定义预设",
                                  icon: "checkmark",
                                  tone: .accent,
                                  filled: true,
                                  expand: true,
                                  disabled: draft == nil,
                                  accessibilityLabel: "保存自定义预设") {
                            submit()
                        }
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
            .appScrollDismissKeyboard()
        }
        .onAppear { nameFocused = true }
        .accessibilityIdentifier("custom-preset-editor")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("＋ 新建自定义预设")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("填好想要的场景，保存后立刻成为演示视频基底，也会出现在模拟器的「我的自定义预设」里。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                onCancel()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("关闭新建自定义预设")
        }
    }

    private var nameField: some View {
        editorCard(title: "预设名称（必填）", icon: "textformat") {
            TextField("例如：我的夜班通勤", text: $name)
                .font(.footnote)
                .foregroundColor(Palette.text)
                .focused($nameFocused)
                .submitLabel(.done)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(nameError == nil ? Palette.border : Palette.red.opacity(0.6), lineWidth: 1)
                )
                .accessibilityLabel("自定义预设名称")
                .accessibilityIdentifier("custom-preset-name-field")
            if let error = nameError {
                Text(error)
                    .font(.caption)
                    .foregroundColor(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("最多 \(SimulatorPreset.maxNameLength) 个字符；不能与已有预设同名。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var batteryField: some View {
        editorCard(title: "电量 \(Int(batteryPercent.rounded()))%", icon: "battery.75") {
            Slider(value: $batteryPercent, in: 0...100, step: 1)
                .tint(Palette.toneA)
                .accessibilityLabel("电量百分比")
                .accessibilityValue("\(Int(batteryPercent.rounded()))%")
                .accessibilityIdentifier("custom-preset-battery-slider")
        }
    }

    private var weatherField: some View {
        editorCard(title: "天气类型", icon: "cloud.sun.fill") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(SimulatorSceneSnapshot.weatherNames.enumerated()), id: \.offset) { index, label in
                        let selected = weatherType == index
                        Button {
                            weatherType = index
                        } label: {
                            Text(label)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .foregroundColor(selected ? Palette.toneA : Palette.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset))
                                .overlay(Capsule().stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("天气 \(label)")
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .accessibilityIdentifier("custom-preset-weather-\(index)")
                    }
                }
            }
        }
    }

    private var dayNightField: some View {
        editorCard(title: "白天 / 夜间", icon: "sun.max.fill") {
            HStack(spacing: 8) {
                segmentButton(title: "白天", icon: "sun.max.fill", selected: isDay, id: "day") {
                    isDay = true
                }
                segmentButton(title: "夜间", icon: "moon.stars.fill", selected: !isDay, id: "night") {
                    isDay = false
                }
            }
        }
    }

    private var regenField: some View {
        editorCard(title: "动能回收", icon: "arrow.uturn.backward.circle.fill") {
            Toggle(isOn: $regenActive) {
                Text("开启动能回收")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            .tint(Palette.toneA)
            .accessibilityIdentifier("custom-preset-regen-toggle")
            if regenActive {
                Text("回收强度 \(Int((regenLevel * 100).rounded()))%")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                Slider(value: $regenLevel, in: 0...1, step: 0.05)
                    .tint(Palette.toneA)
                    .accessibilityLabel("动能回收强度")
                    .accessibilityValue("\(Int((regenLevel * 100).rounded()))%")
                    .accessibilityIdentifier("custom-preset-regen-slider")
            }
        }
    }

    private var musicField: some View {
        editorCard(title: "音乐", icon: "music.note") {
            Toggle(isOn: $musicPlaying) {
                Text("播放音乐")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            .tint(Palette.toneA)
            .accessibilityIdentifier("custom-preset-music-toggle")
        }
    }

    private func editorCard<Content: View>(title: String,
                                           icon: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func segmentButton(title: String,
                               icon: String,
                               selected: Bool,
                               id: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundColor(selected ? Palette.toneA : Palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("custom-preset-daynight-\(id)")
    }

    private func submit() {
        attemptedSubmit = true
        guard let draft = draft else { return }
        onSave(draft)
    }
}

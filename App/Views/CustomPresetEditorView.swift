import SwiftUI
import MiOSFlasherCore

/// 「新建 / 编辑自定义预设」完整表单（build66）：
/// 覆盖模拟器场景可调的几乎全部字段（行驶 / 电源 / 灯光信号 / 天气日夜 / 来电 /
/// 页面 / 音乐音量 / 胎压 / 动画），分组可滚动；名称必填并校验空/超长/同名
/// （编辑模式同名校验排除自身）。保存时把草稿交给调用方写入 SimulatorPresetStore。
struct CustomPresetEditorView: View {
    /// 编辑模式下的原预设；nil = 新建。
    let editing: SimulatorPreset?
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onSave: (SimulatorCustomPresetDraft) -> Void

    @State private var draft: SimulatorCustomPresetDraft
    @State private var attemptedSubmit = false
    @FocusState private var nameFocused: Bool

    /// 新建：可用 `initialState` 预填当前场景；编辑：回填原预设全部字段。
    init(existingNames: Set<String>,
         editing: SimulatorPreset? = nil,
         initialState: ThemeSimulatorState? = nil,
         onCancel: @escaping () -> Void,
         onSave: @escaping (SimulatorCustomPresetDraft) -> Void) {
        self.editing = editing
        self.existingNames = existingNames
        self.onCancel = onCancel
        self.onSave = onSave
        if let editing {
            _draft = State(initialValue: SimulatorCustomPresetDraft(preset: editing))
        } else if let initialState {
            _draft = State(initialValue: SimulatorCustomPresetDraft(name: "", state: initialState))
        } else {
            _draft = State(initialValue: SimulatorCustomPresetDraft(name: ""))
        }
    }

    private var isEditing: Bool { editing != nil }
    private var titleText: String { isEditing ? "编辑自定义预设" : "新建自定义预设" }

    private var trimmedName: String {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private var validDraft: SimulatorCustomPresetDraft? {
        guard nameError == nil, !trimmedName.isEmpty else { return nil }
        var next = draft
        next.name = trimmedName
        return next
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    nameCard
                    drivingCard
                    powerCard
                    lightCard
                    weatherCard
                    callCard
                    pageCard
                    musicCard
                    tpmsCard
                    animationCard
                    summaryCard
                    AdaptiveActionRow {
                        AppButton(title: "取消", tone: .neutral, expand: true,
                                  accessibilityLabel: isEditing ? "取消编辑自定义预设" : "取消新建自定义预设") {
                            onCancel()
                        }
                        AppButton(title: isEditing ? "保存修改" : "保存自定义预设",
                                  icon: "checkmark",
                                  tone: .accent,
                                  filled: true,
                                  expand: true,
                                  disabled: validDraft == nil,
                                  accessibilityLabel: isEditing ? "保存修改" : "保存自定义预设") {
                            submit()
                        }
                        .accessibilityIdentifier("custom-preset-save")
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 16)
            }
            .appScrollDismissKeyboard()
        }
        .onAppear { nameFocused = !isEditing }
        .accessibilityIdentifier("custom-preset-editor")
    }

    // MARK: 头部 / 名称 / 摘要

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isEditing ? "编辑自定义预设" : "＋ 新建自定义预设")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .accessibilityIdentifier("custom-preset-editor-title")
                Text(isEditing
                     ? "改动会原地保存回这个自定义预设（名称、id 与创建时间保留），保存后刷新列表并保持选中。"
                     : "填好想要的场景，保存后立刻成为演示视频基底，也会出现在模拟器的「我的自定义预设」里。")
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
            .accessibilityLabel(isEditing ? "关闭编辑自定义预设" : "关闭新建自定义预设")
        }
    }

    private var nameCard: some View {
        editorCard(title: "预设名称（必填）", icon: "textformat") {
            TextField("例如：我的夜班通勤", text: $draft.name)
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
                Text("最多 \(SimulatorPreset.maxNameLength) 个字符；不能与已有预设同名（编辑时排除自身）。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summaryCard: some View {
        editorCard(title: "实时摘要预览", icon: "eye.fill") {
            if let preview = validDraft {
                Text(SimulatorSceneSnapshot(state: preview.makeState()).summary)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("页面：\(draft.dockPage.title) · 档位 \(draft.gear.title) · 车速 \(Int(draft.speedKmh.rounded())) km/h · 电量 \(Int(draft.batteryPercent.rounded()))% · 胎压 \(String(format: "%.1f", draft.frontTirePressureBar))/\(String(format: "%.1f", draft.rearTirePressureBar)) bar")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("custom-preset-preview-detail")
            } else {
                Text("填好预设名称后这里会显示保存后的场景摘要。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
            }
        }
        .accessibilityIdentifier("custom-preset-preview-summary")
    }

    // MARK: 行驶

    private var drivingCard: some View {
        sectionGroup(title: "行驶", icon: "speedometer") {
            sliderRow(title: "车速",
                      value: $draft.speedKmh,
                      range: SimulatorCustomPresetDraft.speedRange,
                      step: 1,
                      valueText: "\(Int(draft.speedKmh.rounded())) km/h",
                      identifier: "custom-preset-speed-slider")
            gearPicker
            sliderRow(title: "电量",
                      value: $draft.batteryPercent,
                      range: SimulatorCustomPresetDraft.percentRange,
                      step: 1,
                      valueText: "\(Int(draft.batteryPercent.rounded()))%",
                      identifier: "custom-preset-battery-slider")
            sliderRow(title: "总里程",
                      value: $draft.odoKm,
                      range: SimulatorCustomPresetDraft.odoRange,
                      step: 100,
                      valueText: "\(String(format: "%.0f", draft.odoKm)) km",
                      identifier: "custom-preset-odo-slider")
            sliderRow(title: "单次里程",
                      value: $draft.tripKm,
                      range: SimulatorCustomPresetDraft.tripRange,
                      step: 0.5,
                      valueText: "\(String(format: "%.1f", draft.tripKm)) km",
                      identifier: "custom-preset-trip-slider")
            batteryVoltageControls
            sliderRow(title: "时钟 · 时",
                      value: Binding(get: { Double(draft.clockHour) },
                                     set: { draft.clockHour = SimulatorCustomPresetDraft.clampClockHour(Int($0.rounded())) }),
                      range: 0...23,
                      step: 1,
                      valueText: String(format: "%02d", draft.clockHour),
                      identifier: "custom-preset-clock-hour-slider")
            sliderRow(title: "时钟 · 分",
                      value: Binding(get: { Double(draft.clockMinute) },
                                     set: { draft.clockMinute = SimulatorCustomPresetDraft.clampClockMinute(Int($0.rounded())) }),
                      range: 0...59,
                      step: 1,
                      valueText: String(format: "%02d", draft.clockMinute),
                      identifier: "custom-preset-clock-minute-slider")
            readyPicker
        }
    }

    private var gearPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("档位", value: draft.gear.title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ThemeSimulatorGear.pickerOrder) { gear in
                        let selected = draft.gear == gear
                        Button {
                            draft.gear = gear
                        } label: {
                            Text(gear.title)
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
                        .accessibilityLabel("档位 \(gear.title)")
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .accessibilityIdentifier("custom-preset-gear-\(gear.rawValue)")
                    }
                }
            }
        }
    }

    private var batteryVoltageControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { draft.batVoltV != nil },
                                 set: { on in
                draft.batVoltV = on ? (draft.batVoltV ?? 48.0) : nil
            })) {
                Text(draft.batVoltV == nil ? "电池电压：无数据" : "电池电压：有数据")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            .tint(Palette.toneA)
            .accessibilityLabel("电池电压数据开关")
            .accessibilityIdentifier("custom-preset-batvolt-toggle")
            if draft.batVoltV != nil {
                sliderRow(title: "电池电压",
                          value: Binding(get: { draft.batVoltV ?? 48.0 },
                                         set: { draft.batVoltV = SimulatorCustomPresetDraft.clampVoltage($0) }),
                          range: SimulatorCustomPresetDraft.voltageRange,
                          step: 0.1,
                          valueText: String(format: "%.1f V", draft.batVoltV ?? 0),
                          identifier: "custom-preset-batvolt-slider")
            }
        }
    }

    private var readyPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("READY", value: readyLabel)
            AdaptiveActionRow(spacing: 6) {
                segmentButton(title: "自动", icon: "gearshape.fill", selected: draft.readyOverride == nil,
                              identifier: "custom-preset-ready-auto") {
                    draft.readyOverride = nil
                }
                segmentButton(title: "开", icon: "checkmark.circle.fill", selected: draft.readyOverride == true,
                              identifier: "custom-preset-ready-on") {
                    draft.readyOverride = true
                }
                segmentButton(title: "关", icon: "xmark.circle.fill", selected: draft.readyOverride == false,
                              identifier: "custom-preset-ready-off") {
                    draft.readyOverride = false
                }
            }
        }
    }

    private var readyLabel: String {
        switch draft.readyOverride {
        case .none: return "自动（随档位）"
        case .some(true): return "开"
        case .some(false): return "关"
        }
    }

    // MARK: 电源

    private var powerCard: some View {
        sectionGroup(title: "电源与充电", icon: "bolt.fill") {
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("电源状态", value: powerLabel)
                AdaptiveActionRow(spacing: 6) {
                    segmentButton(title: "开机", icon: "power", selected: draft.powerState == .on,
                                  identifier: "custom-preset-power-on") {
                        draft.powerState = .on
                    }
                    segmentButton(title: "关机", icon: "poweroff", selected: draft.powerState == .off,
                                  identifier: "custom-preset-power-off") {
                        draft.powerState = .off
                    }
                    segmentButton(title: "待机充电", icon: "bolt.badge.clock.fill",
                                  selected: draft.powerState == .standbyCharge,
                                  identifier: "custom-preset-power-standby") {
                        draft.powerState = .standbyCharge
                    }
                }
            }
            toggleRow(title: "充电中", isOn: $draft.charging,
                      identifier: "custom-preset-charging-toggle")
            toggleRow(title: "开启动能回收", isOn: $draft.regenActive,
                      identifier: "custom-preset-regen-toggle")
            if draft.regenActive {
                sliderRow(title: "回收强度",
                          value: $draft.regenLevel,
                          range: 0...1,
                          step: 0.05,
                          valueText: "\(Int((draft.regenLevel * 100).rounded()))%",
                          identifier: "custom-preset-regen-slider")
            }
        }
    }

    private var powerLabel: String {
        switch draft.powerState {
        case .on: return "开机"
        case .off: return "关机"
        case .standbyCharge: return "待机充电"
        }
    }

    // MARK: 灯光信号

    private var lightCard: some View {
        sectionGroup(title: "灯光与信号", icon: "headlight.low.beam.fill") {
            toggleRow(title: "左转向灯", isOn: $draft.turnLeft, identifier: "custom-preset-turn-left-toggle")
            toggleRow(title: "右转向灯", isOn: $draft.turnRight, identifier: "custom-preset-turn-right-toggle")
            toggleRow(title: "双闪（危险报警）", isOn: $draft.hazard, identifier: "custom-preset-hazard-toggle")
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("大灯模式", value: draft.lightMode.title)
                AdaptiveActionRow(spacing: 6) {
                    segmentButton(title: "关", icon: "headlight.low.beam", selected: draft.lightMode == .off,
                                  identifier: "custom-preset-light-off") {
                        draft.lightMode = .off
                    }
                    segmentButton(title: "近光", icon: "headlight.low.beam.fill", selected: draft.lightMode == .lowBeam,
                                  identifier: "custom-preset-light-low") {
                        draft.lightMode = .lowBeam
                    }
                    segmentButton(title: "远光", icon: "headlight.high.beam.fill", selected: draft.lightMode == .highBeam,
                                  identifier: "custom-preset-light-high") {
                        draft.lightMode = .highBeam
                    }
                    segmentButton(title: "自动", icon: "a.circle.fill", selected: draft.lightMode == .auto,
                                  identifier: "custom-preset-light-auto") {
                        draft.lightMode = .auto
                    }
                }
            }
        }
    }

    // MARK: 天气日夜

    private var weatherCard: some View {
        sectionGroup(title: "天气与日夜", icon: "cloud.sun.fill") {
            fieldLabel("天气类型", value: draft.weatherType < SimulatorSceneSnapshot.weatherNames.count
                       ? SimulatorSceneSnapshot.weatherNames[draft.weatherType] : "关闭")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(SimulatorSceneSnapshot.weatherNames.enumerated()), id: \.offset) { index, label in
                        let selected = draft.weatherType == index
                        Button {
                            draft.weatherType = index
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
            toggleRow(title: "天气数据有效（EXT280）", isOn: $draft.weatherValid,
                      identifier: "custom-preset-weather-valid-toggle")
            AdaptiveActionRow(spacing: 6) {
                segmentButton(title: "白天", icon: "sun.max.fill", selected: draft.isDay,
                              identifier: "custom-preset-daynight-day") {
                    draft.isDay = true
                }
                segmentButton(title: "夜间", icon: "moon.stars.fill", selected: !draft.isDay,
                              identifier: "custom-preset-daynight-night") {
                    draft.isDay = false
                }
            }
        }
    }

    // MARK: 来电

    private var callCard: some View {
        sectionGroup(title: "来电与通话", icon: "phone.fill") {
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("通话状态（EXT285）", value: callStateLabel)
                AdaptiveActionRow(spacing: 6) {
                    segmentButton(title: "无", icon: "phone.down", selected: draft.callState == 0,
                                  identifier: "custom-preset-call-idle") {
                        draft.callState = 0
                    }
                    segmentButton(title: "响铃", icon: "phone.arrow.down.left", selected: draft.callState == 1,
                                  identifier: "custom-preset-call-ringing") {
                        draft.callState = 1
                    }
                    segmentButton(title: "通话中", icon: "phone.fill", selected: draft.callState == 2,
                                  identifier: "custom-preset-call-active") {
                        draft.callState = 2
                    }
                }
            }
            if draft.callState != 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("联系人")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    TextField("来电联系人", text: $draft.callContact)
                        .font(.footnote)
                        .foregroundColor(Palette.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
                        .accessibilityLabel("来电联系人")
                        .accessibilityIdentifier("custom-preset-call-contact-field")
                }
            }
            if draft.callState == 2 {
                sliderRow(title: "通话时长（EXT286）",
                          value: $draft.callElapsedSeconds,
                          range: SimulatorCustomPresetDraft.callElapsedRange,
                          step: 1,
                          valueText: callElapsedText,
                          identifier: "custom-preset-call-elapsed-slider")
            }
        }
    }

    private var callStateLabel: String {
        switch draft.callState {
        case 0: return "无"
        case 1: return "响铃"
        default: return "通话中"
        }
    }

    private var callElapsedText: String {
        let total = Int(draft.callElapsedSeconds.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: 页面

    private var dockPageChoices: [ThemeSimulatorDockPage] {
        ThemeSimulatorDockPage.allCases.filter { $0 != .custom }
    }

    private var pageCard: some View {
        sectionGroup(title: "页面", icon: "square.grid.2x2.fill") {
            fieldLabel("起始页面", value: draft.dockPage.title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(dockPageChoices, id: \.rawValue) { page in
                        let selected = draft.dockPage == page
                        Button {
                            draft.dockPage = page
                            if page == .navigation { draft.naviMode = true }
                        } label: {
                            Text(page.title)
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
                        .accessibilityLabel("页面 \(page.title)")
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .accessibilityIdentifier("custom-preset-dockpage-\(page.rawValue)")
                    }
                }
            }
            toggleRow(title: "导航模式（PROG_MODAL_NAVI）", isOn: $draft.naviMode,
                      identifier: "custom-preset-navi-toggle")
            settingsSteppers
        }
    }

    private var settingsSteppers: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("设置页定位", value: "\(categoryTitle) · 第 \(draft.settingsRowInCategory + 1) 行")
            stepperRow(title: "设置类目",
                       valueText: draft.settingsCategory < ThemeSimulatorSettingsCatalog.categories.count
                       ? ThemeSimulatorSettingsCatalog.category(draft.settingsCategory).title
                       : "类目 \(draft.settingsCategory)",
                       identifier: "custom-preset-settings-category") {
                draft.settingsCategory = max(0, draft.settingsCategory - 1)
                draft.settingsRowInCategory = 0
            } onIncrement: {
                let maxIndex = max(0, ThemeSimulatorSettingsCatalog.categories.count - 1)
                draft.settingsCategory = min(maxIndex, draft.settingsCategory + 1)
                draft.settingsRowInCategory = 0
            }
            stepperRow(title: "设置行",
                       valueText: "第 \(draft.settingsRowInCategory + 1) 行",
                       identifier: "custom-preset-settings-row") {
                draft.settingsRowInCategory = max(0, draft.settingsRowInCategory - 1)
            } onIncrement: {
                let maxRow = max(0, ThemeSimulatorSettingsCatalog.category(draft.settingsCategory).rowCount - 1)
                draft.settingsRowInCategory = min(maxRow, draft.settingsRowInCategory + 1)
            }
            toggleRow(title: "设置行编辑态", isOn: $draft.settingsEditing,
                      identifier: "custom-preset-settings-editing-toggle")
        }
    }

    private var categoryTitle: String {
        let count = ThemeSimulatorSettingsCatalog.categories.count
        guard count > 0, draft.settingsCategory < count else {
            return "类目 \(draft.settingsCategory)"
        }
        return ThemeSimulatorSettingsCatalog.category(draft.settingsCategory).title
    }

    // MARK: 音乐音量

    private var musicCard: some View {
        sectionGroup(title: "音乐与音量", icon: "music.note") {
            toggleRow(title: "播放音乐", isOn: $draft.musicPlaying,
                      identifier: "custom-preset-music-toggle")
            sliderRow(title: "音乐进度",
                      value: $draft.musicProgressSeconds,
                      range: 0...ThemeSimulatorBridge.musicDurationSeconds,
                      step: 1,
                      valueText: musicTimeText,
                      identifier: "custom-preset-music-progress-slider")
            sliderRow(title: "音量",
                      value: $draft.volumePercent,
                      range: SimulatorCustomPresetDraft.percentRange,
                      step: 1,
                      valueText: "\(Int(draft.volumePercent.rounded()))%",
                      identifier: "custom-preset-volume-slider")
        }
    }

    private var musicTimeText: String {
        let total = Int(draft.musicProgressSeconds.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: 胎压

    private var tpmsCard: some View {
        sectionGroup(title: "胎压与胎温", icon: "gauge.with.dots.needle.50percent") {
            toggleRow(title: draft.tpmsHasData ? "有胎压数据" : "无胎压数据（无 TPMS）",
                      isOn: $draft.tpmsHasData,
                      identifier: "custom-preset-tpms-toggle")
            if draft.tpmsHasData {
                sliderRow(title: "前轮胎压",
                          value: $draft.frontTirePressureBar,
                          range: SimulatorCustomPresetDraft.tirePressureRange,
                          step: 0.1,
                          valueText: String(format: "%.1f bar", draft.frontTirePressureBar),
                          identifier: "custom-preset-front-pressure-slider")
                sliderRow(title: "后轮胎压",
                          value: $draft.rearTirePressureBar,
                          range: SimulatorCustomPresetDraft.tirePressureRange,
                          step: 0.1,
                          valueText: String(format: "%.1f bar", draft.rearTirePressureBar),
                          identifier: "custom-preset-rear-pressure-slider")
                sliderRow(title: "前胎温度",
                          value: $draft.frontTireTempC,
                          range: SimulatorCustomPresetDraft.tireTempRange,
                          step: 1,
                          valueText: "\(Int(draft.frontTireTempC.rounded())) °C",
                          identifier: "custom-preset-front-temp-slider")
                sliderRow(title: "后胎温度",
                          value: $draft.rearTireTempC,
                          range: SimulatorCustomPresetDraft.tireTempRange,
                          step: 1,
                          valueText: "\(Int(draft.rearTireTempC.rounded())) °C",
                          identifier: "custom-preset-rear-temp-slider")
            }
        }
    }

    // MARK: 动画

    private var animationCard: some View {
        sectionGroup(title: "动画", icon: "play.circle.fill") {
            toggleRow(title: "动画播放", isOn: $draft.animationPlaying,
                      identifier: "custom-preset-animation-toggle")
        }
    }

    // MARK: 通用控件

    private func sectionGroup<Content: View>(title: String,
                                             icon: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundColor(Palette.toneA)
                Text(title)
                    .font(.footnote.weight(.bold))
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

    private func editorCard<Content: View>(title: String,
                                           icon: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        sectionGroup(title: title, icon: icon, content: content)
    }

    private func fieldLabel(_ title: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundColor(Palette.toneA)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func sliderRow(title: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>,
                           step: Double,
                           valueText: String,
                           identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            fieldLabel(title, value: valueText)
            Slider(value: value, in: range, step: step)
                .tint(Palette.toneA)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
                .accessibilityIdentifier(identifier)
        }
    }

    private func toggleRow(title: String, isOn: Binding<Bool>, identifier: String) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Palette.toneA)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private func stepperRow(title: String,
                            valueText: String,
                            identifier: String,
                            onDecrement: @escaping () -> Void,
                            onIncrement: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            Spacer(minLength: 4)
            Button(action: onDecrement) {
                Image(systemName: "minus.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("\(title) 减一")
            .accessibilityIdentifier("\(identifier)-decrement")
            Text(valueText)
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundColor(Palette.toneA)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(minWidth: 64)
                .accessibilityIdentifier("\(identifier)-value")
            Button(action: onIncrement) {
                Image(systemName: "plus.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("\(title) 加一")
            .accessibilityIdentifier("\(identifier)-increment")
        }
    }

    private func segmentButton(title: String,
                               icon: String,
                               selected: Bool,
                               identifier: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(selected ? Palette.toneA : Palette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(selected ? Palette.toneA.opacity(0.13) : Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(selected ? Palette.toneA.opacity(0.55) : Palette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
    }

    private func submit() {
        attemptedSubmit = true
        guard let draft = validDraft else { return }
        onSave(draft)
    }
}

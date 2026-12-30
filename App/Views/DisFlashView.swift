import SwiftUI
import MiOSFlasherCore

/// build75 隐藏功能：通用刷入 DIS（板 0x01）。入口为顶栏版本号连点 7 次，
/// 普通界面无任何可见入口。不内置任何 DIS 包；任意车型线 DIS 包按
/// RAW 包头/标签/长度字段/包头 CRC/TEA 校验识别并分级，校验失败拦截，
/// 跨车型/未知标签需额外二次确认。
struct DisFlashView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var fileName: String?
    @State private var firmware: [UInt8]?
    @State private var info: DisFirmwareInfo?
    @State private var validationError: String?
    @State private var confirmedVehicle = false
    @State private var confirmedRollback = false
    @State private var confirmedMismatch = false
    @State private var countdown = 0
    @State private var stage = "待命：先连接并认证车辆，再选择 DIS 包"
    @State private var stageLog: [String] = []
    @State private var progress = 0.0
    @State private var finished = false
    @State private var countdownTask: Task<Void, Never>?

    private var mismatchOK: Bool {
        !(info?.requiresMismatchConfirm ?? false) || confirmedMismatch
    }

    private var canStart: Bool {
        model.authenticated && info != nil && confirmedVehicle && confirmedRollback
            && mismatchOK && countdown == 0 && !model.disFlashBusy && !finished
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
                    heroCard
                    vehicleCard.cardEntrance(index: 0)
                    fileCard.cardEntrance(index: 1)
                    confirmCard.cardEntrance(index: 2)
                    progressCard.cardEntrance(index: 3)
                }
                .padding(Layout.screenPadding)
            }
            .background(Palette.bg.ignoresSafeArea())
            .navigationTitle("通用刷入 DIS（隐藏）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(model.disFlashBusy)
                }
            }
            .sheet(isPresented: $showPicker) {
                DocumentPicker(onPick: loadFile, onCancel: { showPicker = false })
            }
            .interactiveDismissDisabled(model.disFlashBusy)
        }
    }

    // MARK: - Hero / warning

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: Layout.controlSpacing) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: Layout.compactRadius, style: .continuous)
                        .fill(LinearGradient(colors: [Palette.toneA, Palette.toneB],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "bolt.trianglebadge.exclamationmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Palette.onFill)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("通用刷入 DIS · 板 0x01")
                        .font(.headline).foregroundColor(Palette.text)
                    Text("不限车型线长度，按包头识别分级")
                        .font(.footnote).foregroundColor(Palette.textSecondary)
                }
                Spacer(minLength: 6)
                StatusBadge(text: "高风险", icon: "exclamationmark.triangle.fill",
                            color: Palette.red, filled: true)
            }
            DualToneRule(opacity: 0.55)
            Text("DIS 是整车仪表控制器。刷错车型/版本或中途断电、离蓝牙、切后台，都可能整车无法上电或黑屏，需拆机上编程器。IAP 只写不读，无法回读确认；无原厂控时风险更高。只刷自有车辆，风险自担。")
                .font(.subheadline).foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("DIS 只能通过蓝牙刷写（板 0x01 IAP），Wi-Fi 不支持刷 DIS；TFT 固件才可选择 Wi-Fi 或蓝牙传输。")
                .font(.caption.weight(.semibold)).foregroundColor(Palette.amber)
                .fixedSize(horizontal: false, vertical: true)
            Text("本页不内置任何 DIS 包。包头、标签、长度字段、包头 CRC、TEA 任一校验失败都会拦截，不发送数据。")
                .font(.caption).foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
            .fill(Palette.surface).appCardShadow(elevated: true))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
            .stroke(Palette.red.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Step 1 vehicle

    private var vehicleCard: some View {
        SectionCard(step: "1", icon: "scooter", title: "车辆",
                    subtitle: "连接认证后只读 DIS 当前版本", tint: Palette.toneB) {
            StatusRow(text: model.authenticated ? "蓝牙已连接并认证" : "未认证，先去刷机页连接车辆",
                      color: model.authenticated ? Palette.green : Palette.amber,
                      icon: model.authenticated ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            KeyValueRow(key: "DIS 当前版本",
                        value: model.disVersionRaw.map { "\($0)" } ?? "未读取")
            KeyValueRow(key: "目标板卡", value: "DIS 0x01（通用，不限车型线）")
        }
    }

    // MARK: - Step 2 file

    private var fileCard: some View {
        SectionCard(step: "2", icon: "doc.badge.plus", title: "DIS 包文件",
                    subtitle: "自选 .bin，自动识别车型线与风险等级", tint: Palette.toneA) {
            Button {
                Haptics.light()
                showPicker = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: fileName == nil ? "tray.and.arrow.down" : "doc.fill")
                        .font(.title3)
                        .foregroundColor(Palette.toneA)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fileName ?? "选择 .bin 文件")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(1).truncationMode(.middle)
                        Text(fileName == nil ? "M3 / Mz3 / 其他 DIS 包均可识别"
                             : "点按重新选择")
                            .font(.caption).foregroundColor(Palette.muted)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Palette.muted)
                }
                .padding(Layout.panelPadding)
                .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
            }
            .buttonStyle(CardPressableButtonStyle())
            .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .fill(Palette.toneA.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                .stroke(Palette.toneA.opacity(0.45),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .disabled(model.disFlashBusy)
            .accessibilityLabel(fileName.map { "已选 DIS 包 \($0)，点按重新选择" } ?? "选择 DIS 包文件")

            if let info {
                HStack(spacing: 8) {
                    StatusBadge(text: riskTitle(info.riskLevel), icon: riskIcon(info.riskLevel),
                                color: riskColor(info.riskLevel), filled: true)
                    StatusBadge(text: info.label, icon: "tag.fill", color: Palette.toneB)
                    Spacer(minLength: 0)
                }
                InsetPanel {
                    VStack(alignment: .leading, spacing: 6) {
                        KeyValueRow(key: "识别车型线", value: info.modelHint)
                        if let version = info.versionLabel {
                            KeyValueRow(key: "版本串", value: version)
                        }
                        KeyValueRow(key: "文件大小",
                                    value: "\(info.size) B（明文 \(info.plainSize) B）")
                        KeyValueRow(key: "包头 CRC32",
                                    value: String(format: "0x%08X", info.headerCrc32))
                        KeyValueRow(key: "文件 CRC32",
                                    value: String(format: "0x%08X", info.crc32))
                        KeyValueRow(key: "TEA 尾校验",
                                    value: info.teaChecksumValid ? "通过" : "封装变体（已分级）",
                                    valueColor: info.teaChecksumValid ? Palette.green : Palette.amber)
                        KeyValueRow(key: "分包计划", value: "128 B × \(info.packetCount) 包")
                    }
                }
                ForEach(info.warnings, id: \.self) { warning in
                    MessageBanner(tone: .warning, message: warning)
                }
            }
            if let validationError {
                MessageBanner(tone: .error, message: validationError,
                              title: "校验拦截，未发送任何数据")
            }
        }
    }

    private func riskTitle(_ level: DisRiskLevel) -> String {
        switch level {
        case .standard: return "原厂长度"
        case .extended: return "非原厂长度"
        case .crossModel: return "跨车型/未知"
        }
    }

    private func riskIcon(_ level: DisRiskLevel) -> String {
        switch level {
        case .standard: return "checkmark.shield.fill"
        case .extended: return "exclamationmark.shield.fill"
        case .crossModel: return "xmark.shield.fill"
        }
    }

    private func riskColor(_ level: DisRiskLevel) -> Color {
        switch level {
        case .standard: return Palette.toneB
        case .extended: return Palette.amber
        case .crossModel: return Palette.red
        }
    }

    // MARK: - Step 3 confirm

    private var confirmCard: some View {
        SectionCard(step: "3", icon: "checklist", title: "刷前确认",
                    subtitle: "全部勾选后免责倒计时，倒计时结束才发送", tint: Palette.red) {
            Toggle("已确认包与本车车型线/版本匹配，车辆静止通电", isOn: $confirmedVehicle)
                .font(.subheadline)
            Toggle("回滚包已备好，写入不断电不离蓝牙不切页面", isOn: $confirmedRollback)
                .font(.subheadline)
            if info?.requiresMismatchConfirm == true {
                MessageBanner(tone: .error,
                              message: "该包被识别为跨车型线或未知标签。刷到不匹配车辆可能丢 P 档、开坐桶与灯光，甚至整车无法上电。",
                              title: "车型不匹配强警告")
                Toggle("我确认这是本车对应的包，仍要刷入", isOn: $confirmedMismatch)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Palette.red)
            }
            if countdown > 0 {
                StatusRow(text: "免责倒计时 \(countdown) 秒，期间可关闭页面取消…",
                          color: Palette.amber, icon: "timer")
            }
            AppButton(title: model.disFlashBusy ? "正在刷入 DIS…"
                        : (countdown > 0 ? "倒计时 \(countdown) 秒…" : "开始刷入 DIS"),
                      icon: "bolt.trianglebadge.exclamationmark",
                      tone: .danger, filled: true,
                      disabled: !canStart, showsProgress: model.disFlashBusy) {
                startCountdownThenFlash()
            }
            if !model.authenticated {
                Text("先完成蓝牙连接与认证，按钮才会可用。")
                    .font(.caption).foregroundColor(Palette.muted)
            } else if info == nil {
                Text("先选择并通过校验的 DIS 包，按钮才会可用。")
                    .font(.caption).foregroundColor(Palette.muted)
            }
        }
    }

    // MARK: - Step 4 progress

    private var progressCard: some View {
        SectionCard(step: "4", icon: "waveform.path.ecg", title: "进度与日志",
                    subtitle: "BEGIN → 分包写入 → CRC → RESET", tint: Palette.toneB) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundColor(Palette.toneB)
                    .smoothPercentText()
                Spacer()
                if let info {
                    Text("\(Int(progress * Double(info.packetCount))) / \(info.packetCount) 包")
                        .font(.footnote.monospacedDigit())
                        .foregroundColor(Palette.textSecondary)
                }
            }
            ProgressView(value: progress)
                .tint(Palette.toneB)
                .animation(Motion.standard, value: progress)
            Text(stage)
                .font(.subheadline).foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !stageLog.isEmpty {
                InsetPanel {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(stageLog.suffix(8).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundColor(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Text("中断恢复：DIS 无断点续传。中断后不要断电，重新连接认证后整包重刷；CRC 未通过不会发送 RESET。刷后看 P 档、开坐桶、灯光，异常先刷回滚包。")
                .font(.caption).foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func loadFile(_ url: URL) {
        showPicker = false
        finished = false
        progress = 0
        confirmedMismatch = false
        do {
            let data = [UInt8](try Data(contentsOf: url))
            let validated = try DisFirmwareValidator.validate(data)
            info = validated
            firmware = data
            fileName = url.lastPathComponent
            validationError = nil
            stage = "识别完成：\(validated.modelHint)，\(data.count) B，等待刷前确认"
            stageLog.append("校验通过 \(url.lastPathComponent) \(data.count) B 标签 \(validated.label)")
            Haptics.success()
            model.log("[DIS隐藏] 通用校验通过 \(url.lastPathComponent) \(data.count) B 标签 \(validated.label) 风险 \(validated.riskLevel.rawValue)")
        } catch {
            firmware = nil
            info = nil
            fileName = url.lastPathComponent
            validationError = error.localizedDescription
            stage = "校验拦截，未发送任何数据"
            stageLog.append("校验拦截：\(error.localizedDescription)")
            Haptics.error()
            model.log("[DIS隐藏] 包校验拦截: \(error.localizedDescription)")
        }
    }

    private func startCountdownThenFlash() {
        guard canStart, let firmware, let info else { return }
        countdown = 10
        countdownTask?.cancel()
        countdownTask = Task { @MainActor in
            while countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                countdown -= 1
            }
            await flash(firmware: firmware, info: info)
        }
    }

    @MainActor
    private func flash(firmware: [UInt8], info: DisFirmwareInfo) async {
        model.disFlashBusy = true
        finished = false
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            model.disFlashBusy = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
        do {
            try await model.registerProbeSession.writeDisFirmware(firmware, info: info) { text in
                Task { @MainActor in
                    stage = text
                    stageLog.append(text)
                    model.log("[DIS隐藏] \(text)")
                }
            } onProgress: { done, total in
                Task { @MainActor in progress = total > 0 ? Double(done) / Double(total) : 0 }
            }
            finished = true
            stage = "DIS 刷入完成，RESET 已发送。等待仪表重启后核对 P 档、开坐桶、灯光。"
            stageLog.append(stage)
            Haptics.success()
            model.log("[DIS隐藏] 刷入完成 RESET 已发送")
        } catch {
            stage = "刷入失败：\(error.localizedDescription)"
            stageLog.append(stage)
            Haptics.error()
            model.log("[DIS隐藏] 刷入失败: \(error.localizedDescription)")
        }
    }
}

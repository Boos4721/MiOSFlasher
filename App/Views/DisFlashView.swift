import SwiftUI
import MiOSFlasherCore

/// build74 隐藏功能：刷入 DIS（板 0x01）。入口为顶栏版本号连点 7 次，
/// 普通界面无任何可见入口。不内置任何 DIS 包，文件由用户自选并强校验。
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
    @State private var countdown = 0
    @State private var stage = "待命：先连接并认证车辆，再选择 DIS 包"
    @State private var progress = 0.0
    @State private var finished = false
    @State private var countdownTask: Task<Void, Never>?

    private var canStart: Bool {
        model.authenticated && info != nil && confirmedVehicle && confirmedRollback
            && countdown == 0 && !model.disFlashBusy && !finished
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
                    warningCard
                    vehicleCard
                    fileCard
                    confirmCard
                    progressCard
                }
                .padding(Layout.screenPadding)
            }
            .background(Palette.bg.ignoresSafeArea())
            .navigationTitle("刷入 DIS（隐藏）")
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

    private var warningCard: some View {
        card {
            Label("高风险：DIS 是整车仪表控制器", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundColor(Palette.red)
            Text("刷错车型/版本或中途断电、离蓝牙、切后台，都可能整车无法上电或黑屏，需拆机上编程器。IAP 只写不读，无法回读确认。无原厂控时风险更高。只刷自有车辆，风险自担。")
                .font(.subheadline).foregroundColor(Palette.textSecondary)
            Text("本页不内置任何 DIS 修改包。长度、TEA 校验、D2X2FCT 标签任一不符都会拦截，不发送数据。")
                .font(.caption).foregroundColor(Palette.muted)
        }
    }

    private var vehicleCard: some View {
        card {
            Text("车辆").font(.headline).foregroundColor(Palette.text)
            row("连接认证", model.authenticated ? "已认证" : "未认证（先去刷机页连接）")
            row("DIS 当前版本", model.disVersionRaw.map { "\($0)" } ?? "未读取")
            row("目标", "电摩 M3 · DIS 0x01 · 582/V2.4.6")
        }
    }

    private var fileCard: some View {
        card {
            Text("DIS 包文件").font(.headline).foregroundColor(Palette.text)
            Button {
                showPicker = true
            } label: {
                Label(fileName ?? "选择 .bin 文件", systemImage: "doc.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.toneA)
            .disabled(model.disFlashBusy)
            if let info {
                row("大小", "\(info.size) B\(info.isExtendedLength ? "（状态机版 +400）" : "")")
                row("标签", info.label)
                if let version = info.versionLabel { row("版本串", version) }
                row("CRC32", String(format: "0x%08X", info.crc32))
                row("分包", "128 B × \(info.packetCount)")
            }
            if let validationError {
                Text(validationError).font(.subheadline).foregroundColor(Palette.red)
            }
        }
    }

    private var confirmCard: some View {
        card {
            Text("刷前确认").font(.headline).foregroundColor(Palette.text)
            Toggle("已确认车型电摩 M3、DIS 582/V2.4.6、车辆静止通电", isOn: $confirmedVehicle)
            Toggle("回滚包已备好（原厂候选/Zeus 内置备份），写入不断电不离蓝牙不切页面", isOn: $confirmedRollback)
            if countdown > 0 {
                Text("免责倒计时 \(countdown) 秒…").font(.subheadline).foregroundColor(Palette.amber)
            }
            Button(role: .destructive) {
                startCountdownThenFlash()
            } label: {
                Label(model.disFlashBusy ? "正在刷入 DIS…" : "开始刷入 DIS",
                      systemImage: "bolt.trianglebadge.exclamationmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.red)
            .disabled(!canStart && countdown == 0)
        }
    }

    private var progressCard: some View {
        card {
            Text("进度").font(.headline).foregroundColor(Palette.text)
            ProgressView(value: progress)
                .tint(Palette.toneB)
            Text(stage).font(.subheadline).foregroundColor(Palette.textSecondary)
            Text("中断恢复：DIS 无断点续传。中断后不要断电，重新连接认证后整包重刷；CRC 未通过不会发送 RESET。刷后看 P 档、开坐桶、灯光，异常先刷回滚包。")
                .font(.caption).foregroundColor(Palette.muted)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Layout.controlSpacing) { content() }
            .padding(Layout.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Layout.cardRadius).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius).stroke(Palette.border, lineWidth: 1))
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundColor(Palette.muted)
            Spacer()
            Text(value).foregroundColor(Palette.text).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func loadFile(_ url: URL) {
        showPicker = false
        finished = false
        progress = 0
        do {
            let data = [UInt8](try Data(contentsOf: url))
            info = try DisFirmwareValidator.validate(data)
            firmware = data
            fileName = url.lastPathComponent
            validationError = nil
            stage = "校验通过：\(data.count) B，等待刷前确认"
            model.log("[DIS隐藏] 包校验通过 \(url.lastPathComponent) \(data.count) B")
        } catch {
            firmware = nil
            info = nil
            fileName = url.lastPathComponent
            validationError = error.localizedDescription
            stage = "校验拦截，未发送任何数据"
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
                Task { @MainActor in stage = text; model.log("[DIS隐藏] \(text)") }
            } onProgress: { done, total in
                Task { @MainActor in progress = total > 0 ? Double(done) / Double(total) : 0 }
            }
            finished = true
            stage = "DIS 刷入完成，RESET 已发送。等待仪表重启后核对 P 档、开坐桶、灯光。"
            model.log("[DIS隐藏] 刷入完成 RESET 已发送")
        } catch {
            stage = "刷入失败：\(error.localizedDescription)"
            model.log("[DIS隐藏] 刷入失败: \(error.localizedDescription)")
        }
    }
}

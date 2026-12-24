import SwiftUI
import WebKit
import Combine
import UIKit
import MiOSFlasherCore

private enum SimulatorPresetSheet: Identifiable {
    case importer
    case share(SimulatorPresetShareItem)
    /// build66：完整编辑表单（新建 = preset nil；编辑 = 传原预设）。
    case editor(SimulatorPreset?)

    var id: String {
        switch self {
        case .importer: return "importer"
        case .share(let item): return item.id.uuidString
        case .editor(let preset): return "editor-\(preset?.id.uuidString ?? "new")"
        }
    }
}

struct ThemeSimulatorScreen: View {
    let request: ThemeSimulatorRequest
    let onClose: () -> Void

    @EnvironmentObject private var model: AppModel
    @StateObject private var engine = ThemeSimulatorEngine()
    @StateObject private var compareEngine = ThemeSimulatorEngine()
    @State private var state = UIDemo.simulatorInitialState
    @State private var dayNight = UIDemo.simulatorDayNightSession
    @State private var tour = PreviewTour(baseState: UIDemo.simulatorInitialState)
    @State private var tourTicker = Timer.publish(every: PreviewTour.tickInterval, on: .main, in: .common).autoconnect()
    @State private var popAnimating = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    // F6 replay / W1 live co-pilot
    @State private var replayClock: TelemetryReplayClock?
    @State private var replayTicker = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    @State private var replayActive = false
    @State private var liveSample: TelemetrySample?
    @State private var liveTicker = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    @State private var replayLastTick: Date?
    /// Cached sorted samples for the active replay (avoids re-sorting every tick/scrub).
    @State private var replaySortedSamples: [TelemetrySample] = []
    /// Live co-pilot: no fresh telemetry sample for > 2 s (or never sampled).
    @State private var liveStale = false
    // F10 gesture driving
    @State private var gestureController = SimulatorGestureController()
    @State private var gestureLastWrittenSpeed: Double = UIDemo.simulatorInitialState.speedKmh
    @AppStorage("simulatorGestureHintDismissed") private var gestureHintDismissed = false
    @State private var inputFeedback: String?
    /// build49 模拟通知发送：所选类型与等级。
    @State private var simulatedType: ThemeSimulatorSimulatedNotificationType = .fault
    @State private var simulatedLevel: Int = 1
    @State private var inputFeedbackTask: Task<Void, Never>?
    @State private var booting = false
    @State private var editPulseFeedback: String?
    @State private var musicClock = MusicPlaybackClock(duration: ThemeSimulatorBridge.musicDurationSeconds,
                                                       progress: UIDemo.simulatorInitialState.musicProgressSeconds,
                                                       isPlaying: UIDemo.simulatorInitialState.musicPlaying)
    @State private var musicLastTick: Date?

    // MARK: N2 A/B wipe compare
    @State private var compareActive = false
    @State private var compareThemeNameB: String?
    @State private var compareDivider = CompareDividerState()
    @State private var compareDividerDragging = false
    @State private var compareMonitor = ComparePerformanceMonitor()
    @State private var compareFallbackImage: UIImage?
    @State private var compareLoadingB = false
    @State private var compareErrorB: String?
    @State private var showComparePicker = false
    @State private var shareAsset: ThemeShareAsset?
    // 场景预设
    private let presetStore = SimulatorPresetStore()
    @State private var presets: [SimulatorPreset] = []
    @State private var appliedPresetID: UUID?
    @State private var presetFeedback: String?
    @State private var presetFeedbackIsError = false
    @State private var presetFeedbackTask: Task<Void, Never>?
    @State private var presetNameRequest: SimulatorPresetNameRequest?
    @State private var presetPendingDelete: SimulatorPreset?
    @State private var presetSheet: SimulatorPresetSheet?
    @State private var compareTicker = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()
    @State private var compareLastTickAt: Date?

    private static let weatherNames = [
        "关闭", "晴", "多云", "阴", "阵雪", "雾", "扬沙", "霾", "雷阵雨",
        "冰雹", "雨夹雪", "小雨", "中雨", "大雨", "暴雨", "小雪", "大雪", "冻雨"
    ]

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                GeometryReader { geo in
                    let landscape = geo.size.width > geo.size.height
                    if landscape {
                        HStack(alignment: .top, spacing: 0) {
                            VStack(spacing: 6) {
                                canvasPane
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                gestureHintLine
                                if replayActive, let clock = replayClock {
                                    replayControlBar(clock)
                                }
                                if tour.status.isActive {
                                    tourControlBar
                                }
                                dockBar
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            Rectangle()
                                .fill(Palette.border)
                                .frame(width: 1)
                            controlsPane
                                .frame(width: min(360, max(280, geo.size.width * 0.40)))
                        }
                    } else {
                        VStack(spacing: 0) {
                            canvasPane
                                .padding(.horizontal, Layout.screenPadding)
                                .padding(.top, 8)
                            gestureHintLine
                                .padding(.horizontal, Layout.screenPadding)
                                .padding(.top, 6)
                            if replayActive, let clock = replayClock {
                                replayControlBar(clock)
                                    .padding(.horizontal, Layout.screenPadding)
                                    .padding(.top, 8)
                            }
                            if tour.status.isActive {
                                tourControlBar
                                    .padding(.horizontal, Layout.screenPadding)
                                    .padding(.top, 8)
                            }
                            dockBar
                                .padding(.horizontal, Layout.screenPadding)
                                .padding(.top, 8)
                            controlsPane
                        }
                    }
                }
            }
            if let request = presetNameRequest {
                SimulatorPresetNameDialog(title: request.title,
                                          message: request.message,
                                          initialName: request.initialName,
                                          confirmTitle: request.confirmTitle,
                                          existingNames: existingPresetNames(for: request),
                                          onCancel: { presetNameRequest = nil },
                                          onConfirm: { name in
                                              confirmPresetName(request, name: name)
                                          })
                    .id(request.id)
            }
        }
        .confirmationDialog("删除预设「\(presetPendingDelete?.name ?? "")」？",
                            isPresented: Binding(get: { presetPendingDelete != nil },
                                                 set: { if !$0 { presetPendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let preset = presetPendingDelete {
                    deletePreset(preset)
                }
                presetPendingDelete = nil
            }
            Button("取消", role: .cancel) {
                presetPendingDelete = nil
            }
        } message: {
            Text("删除后无法恢复；内置预设不可删除。")
        }
        .onAppear {
            syncDayNightOnOpen()
            engine.setPlaying(state.animationPlaying)
            state.powerState = .on
            presets = presetStore.load()
            if let name = UIDemo.simulatorPresetName,
               let preset = presets.first(where: {
                   $0.name == name || $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame
               }) {
                applyPreset(preset, announce: false)
            }
            let manualOpen = !request.autoPlayTour && request.replayRecording == nil && !request.liveCoPilot
            if manualOpen && !UIDemo.simulatorSkipsAutoBoot {
                // 主题载入后自动播放 PROG_BOOT：先把开机请求令牌送入首个状态。
                state.bootRequest += 1
            }
            engine.apply(state)

            loadRequestTheme()
            applyCompareRequest()
            startReplayOrLive()
        }
        .onDisappear {
            if replayActive || request.liveCoPilot {
                stopReplayOrLive()
            }
        }
        .onChange(of: state) { newState in
            // A state change that does not match the tour snapshot came from
            // the manual controls: pause the tour and hand control back.
            if tour.status == .playing, newState != tour.currentState {
                tour.pauseForInteraction()
            }
            // Sliders stay authoritative: a speed change not written by the
            // gesture controller resyncs its target/speed.
            if abs(newState.speedKmh - gestureLastWrittenSpeed) > 0.01 {
                gestureController.syncFromManualSpeed(newState.speedKmh)
                gestureLastWrittenSpeed = newState.speedKmh
            }
            if abs(newState.musicProgressSeconds - musicClock.progress) > 0.03,
               tour.status != .playing, !replayActive {
                musicClock.seek(to: newState.musicProgressSeconds)
                musicClock.setPlaying(newState.musicPlaying)
                musicLastTick = Date()
            }
            if newState.musicPlaying != musicClock.isPlaying, tour.status != .playing, !replayActive {
                musicClock.setPlaying(newState.musicPlaying)
            }
            applyToEngines(newState)
            if newState.inputEvent != 0 {
                // One-shot pulse: clear the event after it has been pushed so the
                // VM receives it once; count/last persist for theme authors.
                DispatchQueue.main.async {
                    if state.inputEvent != 0 { state.inputEvent = 0 }
                }
            }
        }
        .onReceive(tourTicker) { _ in
            if tour.status == .playing {
                advanceTour()
            } else if !replayActive {
                tickDockPop()
            }
            tickGestureSmoothing()
            tickMusicClock()
            tickDayNight()
        }
        .onReceive(replayTicker) { _ in
            tickReplay()
            tickLiveStale()
        }
        .onReceive(liveTicker) { _ in
            if liveSample != model.telemetryPipeline.latestSample {
                liveSample = model.telemetryPipeline.latestSample
            }
            if request.liveCoPilot, let sample = liveSample {
                applyLiveSample(sample)
            }
        }
        .onReceive(compareTicker) { _ in
            tickComparePerformance()
        }
        .sheet(isPresented: $showComparePicker) {
            ThemeComparePickerView(themeATitle: request.themeName, excludedKey: nil) { source in
                showComparePicker = false
                loadCompareThemeB(source)
            }
        }
        .sheet(item: $shareAsset) { asset in
            ThemeShareSheet(mode: .share(asset))
                .environmentObject(model)
        }
        .onChange(of: engine.errorMessage) { message in
            if message != nil {
                stopTour()
                booting = false
            }
        }
        .onChange(of: engine.bootCompleteCount) { _ in
            if booting { booting = false }
        }
        .onChange(of: engine.themeInfo) { _ in
            syncThemeDockLayout()
        }
    }

    private func openShareSheet(data: Data) {
        let info = engine.themeInfo
        let name = (info?.title.isEmpty == false ? info?.title : nil) ?? request.themeName
        let slug = info?.slug
        let fileName = request.themeFileURL?.lastPathComponent
            ?? "\((slug?.isEmpty == false ? slug! : "theme")).ntm"
        guard let asset = model.makeShareAsset(themeName: name,
                                               fileName: fileName,
                                               slug: slug,
                                               data: data) else {
            model.notice = "无法读取当前主题数据，无法分享。"
            return
        }
        model.resetShareUploadState()
        shareAsset = asset
    }

    private func loadRequestTheme() {
        let autoPlay = request.autoPlayTour
        if let data = request.data {
            engine.loadTheme(data: data, title: request.themeName) { ok in
                guard ok else { return }
                syncThemeDockLayout()
                if autoPlay {
                    startTour()
                } else if !UIDemo.simulatorSkipsAutoBoot && (engine.themeInfo?.supportsBoot ?? false) {
                    booting = true
                }
            }
        } else if let message = request.failureMessage {
            engine.setExternalError(message)
        } else {
            engine.setExternalError("无法读取主题数据。")
        }
    }

    // MARK: Gesture driving (F10)

    @ViewBuilder
    private var gestureHintLine: some View {
        if !gestureHintDismissed && !request.liveCoPilot {
            HStack(spacing: 6) {
                Image(systemName: "hand.draw.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("画布手势：上下拖动 = 加速/刹车 · 左右滑动 = 移动底栏光标（松手打开）· 长按 = 双闪")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    gestureHintDismissed = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(Palette.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("关闭手势提示")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surfaceInset))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.border, lineWidth: 1))
            .accessibilityIdentifier("simulator-gesture-hint")
        }
    }

    private func handleGestureVerticalDrag(dyPoints: Double, canvasWidth: CGFloat) {
        // Scale drag relative to the rendered canvas width so phone sizes feel consistent.
        let scale = Double(max(canvasWidth, 1)) / Double(ThemeSimulatorEngine.canvasWidth)
        gestureController.syncFromManualSpeed(state.speedKmh)
        gestureController.applyVerticalDrag(dyPoints: dyPoints / max(scale, 0.25),
                                            currentSpeed: state.speedKmh)
        if tour.status == .playing {
            tour.pauseForInteraction()
        }
    }

    /// 画布左右滑动复用同一输入注入路径：滑动方向发送滚轮上/下移动底栏光标，
    /// 松手发送确认事件打开当前光标页面（不另建平行逻辑）。
    private func handleGestureSwipe(direction: Int) {
        // Swipe left (direction < 0) → next dock entry (wheel down);
        // swipe right (direction > 0) → previous dock entry (wheel up).
        injectInput(SimulatorInputInjector.dockSwipeEvent(direction: direction))
    }

    private func handleGestureSwipeEnded() {
        injectInput(.confirm)
    }

    private func handleGestureLongPress() {
        var next = state
        gestureController.applyLongPress(to: &next)
        gestureLastWrittenSpeed = next.speedKmh
        state = next
        if tour.status == .playing { tour.pauseForInteraction() }
    }

    private func tickGestureSmoothing() {
        guard !replayActive else { return }
        guard !gestureController.isSettled else { return }
        let wasActive = tour.status == .playing
        if wasActive { tour.pauseForInteraction() }
        let oldSpeed = state.speedKmh
        let newSpeed = gestureController.tick(dt: PreviewTour.tickInterval)
        if abs(newSpeed - state.speedKmh) > 0.001 {
            gestureLastWrittenSpeed = newSpeed
            state.speedKmh = newSpeed
            // 手势刹车（下滑减速）自动动能回收，加速或停稳自动关闭；
            // 手动开关在手势静止时不受影响（上方 isSettled 已返回）。
            if newSpeed < oldSpeed - 0.001 {
                switch state.gear {
                case .a, .e, .c, .d, .f, .s: state.regenActive = true
                case .p, .h, .r, .x1, .x2: break
                }
            } else if newSpeed > oldSpeed + 0.001 {
                state.regenActive = false
            }
            if gestureController.isSettled {
                state.regenActive = false
            }
        }
    }

    // MARK: Replay / live co-pilot (F6 + W1)

    private func startReplayOrLive() {
        if let recording = request.replayRecording, recording.isValidForReplay {
            stopTour()
            replaySortedSamples = recording.sortedSamples
            replayActive = true
            var clock = TelemetryReplayClock(duration: recording.durationSeconds, isPlaying: true, loop: true)
            clock.play()
            replayClock = clock
            replayLastTick = Date()
            applyReplaySample(at: 0, recording: recording)
        } else if request.liveCoPilot {
            stopTour()
            liveSample = model.telemetryPipeline.latestSample
            tickLiveStale()
        }
    }

    private func stopReplayOrLive() {
        replayActive = false
        replayClock = nil
        replayLastTick = nil
        replaySortedSamples = []
        liveStale = false
        if request.liveCoPilot {
            model.stopLiveCoPilot()
        }
    }

    private func tickReplay() {
        guard replayActive, let recording = request.replayRecording, var clock = replayClock else { return }
        guard clock.isPlaying else {
            if replayClock != clock { replayClock = clock }
            return
        }
        let now = Date()
        let dt = replayLastTick.map { now.timeIntervalSince($0) } ?? 0.05
        replayLastTick = now
        clock.tick(dt: min(max(dt, 0), 0.25))
        replayClock = clock
        applyReplaySample(at: clock.time, recording: recording)
    }

    /// Map the cached sorted samples at replay time `t` onto state, including
    /// the wall clock derived from `recording.createdAt + t`.
    private func applyReplaySample(at time: Double, recording: TelemetryRecording) {
        guard let sample = TelemetryReplayInterpolator.sample(sortedSamples: replaySortedSamples, at: time) else { return }
        var next = TelemetryReplayInterpolator.state(from: sample, base: state)
        let date = recording.createdAt.addingTimeInterval(time)
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        if let hour = components.hour { next.clockHour = hour }
        if let minute = components.minute { next.clockMinute = minute }
        state = next
    }

    private func applyLiveSample(_ sample: TelemetrySample) {
        var next = TelemetryReplayInterpolator.state(from: sample, base: state)
        let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
        if let hour = components.hour { next.clockHour = hour }
        if let minute = components.minute { next.clockMinute = minute }
        state = next
    }

    /// Live co-pilot staleness: badge when the pipeline has never produced a
    /// sample or the last one is older than 2 s.
    private func tickLiveStale() {
        guard request.liveCoPilot else {
            if liveStale { liveStale = false }
            return
        }
        let stale: Bool
        if let last = model.telemetryPipeline.lastSampleAt {
            stale = Date().timeIntervalSince(last) > 2
        } else {
            stale = true
        }
        if liveStale != stale { liveStale = stale }
    }

    private func replayControlBar(_ clock: TelemetryReplayClock) -> some View {
        let recording = request.replayRecording
        let duration = max(recording?.durationSeconds ?? 0, 0.1)
        let binding = Binding<Double>(
            get: { replayClock?.time ?? 0 },
            set: { newValue in
                var next = replayClock ?? TelemetryReplayClock(duration: recording?.durationSeconds ?? 0)
                next.scrub(to: newValue)
                replayClock = next
                if let recording = recording {
                    applyReplaySample(at: newValue, recording: recording)
                }
            })
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    var next = clock
                    next.togglePlay()
                    replayClock = next
                    replayLastTick = Date()
                } label: {
                    Image(systemName: clock.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Palette.toneA)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Palette.toneA.opacity(0.14)))
                        .overlay(Circle().stroke(Palette.toneA.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(clock.isPlaying ? "暂停回放" : "继续回放")
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording?.name ?? "遥测回放")
                        .font(.caption.weight(.bold))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                    Text("\(formattedReplayTime(clock.time)) / \(formattedReplayTime(recording?.durationSeconds ?? 0))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                }
                Spacer(minLength: 4)
                Button {
                    var next = clock
                    next.cycleSpeed()
                    replayClock = next
                } label: {
                    Text(clock.speedLabel)
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .foregroundColor(Palette.toneB)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Palette.toneB.opacity(0.12)))
                        .overlay(Capsule().stroke(Palette.toneB.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("回放倍速，当前 \(clock.speedLabel)")
                Button {
                    var next = clock
                    next.loop.toggle()
                    replayClock = next
                } label: {
                    Image(systemName: clock.loop ? "repeat" : "repeat.1")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(clock.loop ? Palette.green : Palette.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Palette.surfaceInset))
                        .overlay(Circle().stroke(Palette.border, lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(clock.loop ? "循环播放：开" : "循环播放：关")
            }
            Slider(value: binding, in: 0...duration)
                .tint(Palette.toneA)
                .accessibilityLabel("回放进度条")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func formattedReplayTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: Tour driving

    private func startTour() {
        popAnimating = false
        booting = false
        tour = PreviewTour(baseState: state)
        if let demo = UIDemo.simulatorTourDemo, let scene = demo.scene {
            tour.start(at: scene, elapsed: demo.elapsed)
            if demo.pausedByInteraction {
                tour.pauseForInteraction()
            }
        } else {
            tour.start()
        }
        if let snapshot = tour.currentState {
            state = snapshot
        }
    }

    private func advanceTour() {
        guard tour.status == .playing else { return }
        if let snapshot = tour.tick(dt: PreviewTour.tickInterval) {
            state = snapshot
        }
    }

    private func toggleTourPlaying() {
        if tour.status == .playing {
            tour.pause()
        } else if tour.status.isPaused {
            resumeTour()
        }
    }

    private func resumeTour() {
        popAnimating = false
        tour.resume()
        if let snapshot = tour.currentState {
            state = snapshot
        }
    }

    private func stopTour() {
        tour.stop()
    }

    private func tickDockPop() {
        guard popAnimating else { return }
        let next = min(1.0, state.menuPopT + PreviewTour.tickInterval * 5.0)
        popAnimating = next < 1.0
        if next != state.menuPopT {
            state.menuPopT = next
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("主题模拟器")
                            .font(.headline)
                            .foregroundColor(Palette.text)
                        StatusBadge(text: "离线", icon: "wifi.slash", color: Palette.toneB)
                    }
                    Text(subtitle)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button {
                    togglePlaying()
                } label: {
                    Image(systemName: state.animationPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Palette.toneA)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Palette.toneA.opacity(0.14)))
                        .overlay(Circle().stroke(Palette.toneA.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(state.animationPlaying ? "暂停动画" : "播放动画")

                if let data = request.data, engine.errorMessage == nil, !engine.isLoading {
                    Button {
                        openShareSheet(data: data)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Palette.toneB)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Palette.toneB.opacity(0.14)))
                            .overlay(Circle().stroke(Palette.toneB.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("分享当前主题")
                    .accessibilityIdentifier("simulator-share-button")
                }

                if !tour.status.isActive, engine.errorMessage == nil, !engine.isLoading {
                    AppButton(title: "演示视频",
                              icon: "play.rectangle.fill",
                              tone: .accent,
                              filled: true,
                              compact: true,
                              expand: false,
                              accessibilityLabel: "演示视频：自动播放场景演示") {
                        startTour()
                    }
                }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Palette.textSecondary)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Palette.surfaceInset))
                        .overlay(Circle().stroke(Palette.border, lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("关闭模拟器")
            }
            .padding(.horizontal, Layout.screenPadding)
            .padding(.vertical, 10)
            DualToneRule(opacity: 0.7)
        }
    }

    private var subtitle: String {
        if let info = engine.themeInfo {
            let title = info.title.isEmpty ? request.themeName : info.title
            let slug = info.slug.isEmpty ? "" : " · \(info.slug)"
            return "\(title)\(slug) · \(FileSizeText.format(info.size))"
        }
        return request.themeName
    }

    // MARK: Canvas

    private var canvasPane: some View {
        ZStack {
            Color.black
            GeometryReader { proxy in
                SimulatorWebView(engine: engine)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                if compareActive {
                    compareCanvasLayer
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .mask(CompareRightMask(fraction: compareDivider.fraction))
                    compareDividerOverlay(proxy: proxy)
                }
                if !request.liveCoPilot {
                    SimulatorGestureOverlay(
                        divider: compareActive ? compareDivider : nil,
                        onDividerDrag: { fraction, active in
                            handleDividerDrag(fraction: fraction, active: active)
                        },
                        onVerticalDrag: { dy in
                            handleGestureVerticalDrag(dyPoints: dy, canvasWidth: proxy.size.width)
                        },
                        onSwipe: { direction in
                            handleGestureSwipe(direction: direction)
                        },
                        onSwipeEnded: {
                            handleGestureSwipeEnded()
                        },
                        onLongPress: {
                            handleGestureLongPress()
                        })
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            if request.liveCoPilot || replayActive {
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: request.liveCoPilot ? "antenna.radiowaves.left.and.right" : "clock.arrow.circlepath")
                                .font(.caption.weight(.bold))
                            Text(request.liveCoPilot ? "驻车演示 · 实时只读遥测" : "回放演示 · 驻车观看")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.black.opacity(0.66)))
                        if request.liveCoPilot && liveStale {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2.weight(.bold))
                                Text("遥测信号中断 · 显示上次数据")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.orange.opacity(0.88)))
                            .accessibilityIdentifier("simulator-live-stale-badge")
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityIdentifier("simulator-park-demo-watermark")
                .accessibilityLabel("驻车演示，请勿在骑行中操作")
            }
            if engine.isLoading {
                VStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                    Text("正在载入主题包…")
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.72)))
            }
            if let error = engine.errorMessage {
                VStack(spacing: 10) {
                    MessageBanner(tone: .error, message: error, title: "模拟器无法预览")
                    AppButton(title: "重新载入", icon: "arrow.clockwise", tone: .neutral, compact: true, expand: false) {
                        engine.retry()
                        loadRequestTheme()
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Palette.surface.opacity(0.96))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Palette.border, lineWidth: 1)
                )
                .padding(14)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if replayActive, let recording = request.replayRecording, recording.hasGPS,
               let track = recording.gpsTrack, !track.points.isEmpty {
                ReplayMapOverlay(track: track, time: replayClock?.time ?? 0)
            }
        }
        .overlay {
            if booting {
                Button {
                    skipBoot()
                } label: {
                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "forward.end.fill")
                                .font(.caption2.weight(.bold))
                            Text("点击画面跳过开机动画")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.black.opacity(0.68)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
                        .padding(.bottom, 12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("跳过开机动画")
                .accessibilityIdentifier("simulator-skip-boot")
            }
        }
        .aspectRatio(ThemeSimulatorEngine.canvasWidth / ThemeSimulatorEngine.canvasHeight, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("854 × 480 主题模拟画面")
    }

    // MARK: Dock bar

    private var dockEntries: [ThemeSimulatorDockEntry] {
        state.dockEntries.isEmpty ? [.home(slot: 0)] : state.dockEntries
    }

    private var dockBar: some View {
        HStack(spacing: 4) {
            ForEach(dockEntries) { entry in
                dockTab(entry)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("仪表底栏页面切换")
    }

    private func dockTab(_ entry: ThemeSimulatorDockEntry) -> some View {
        let selected = state.selectedDockEntryID == entry.id
            || (state.selectedDockEntryID == nil && entry.isHome)
        return Button {
            selectDockEntry(entry)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: entry.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                Text(entry.title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(selected ? Palette.onFill : Palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(selected ? Palette.toneA : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(selected ? Palette.toneA : Palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(entry.isHome ? "仪表/主页" : entry.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("simulator-dock-\(entry.id)")
    }

    // MARK: Tour control bar (below canvas; canvas stays unobstructed)

    private var tourControlBar: some View {
        VStack(spacing: 6) {
            tourHeader
            if tour.status.isPaused {
                tourPausedBanner
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("演示视频控制")
    }

    private var tourHeader: some View {
        HStack(spacing: 8) {
            Button {
                toggleTourPlaying()
            } label: {
                Image(systemName: tour.status.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Palette.toneA)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Palette.toneA.opacity(0.14)))
                    .overlay(Circle().stroke(Palette.toneA.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(tour.status.isPlaying ? "暂停预览" : "继续预览")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("演示视频")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Palette.textSecondary)
                    Text(tour.currentScene?.title ?? "")
                        .font(.caption.weight(.bold))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                tourDots
            }

            Spacer(minLength: 6)

            Button {
                stopTour()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("停止预览")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundColor(Palette.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(Palette.surfaceInset))
                .overlay(Capsule().stroke(Palette.border, lineWidth: 1))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("停止预览并返回手动控制")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private var tourDots: some View {
        HStack(spacing: 4) {
            ForEach(Array(tour.steps.enumerated()), id: \.offset) { index, _ in
                let isCurrent = index == tour.sceneIndex
                let isDone = index < tour.sceneIndex
                Capsule()
                    .fill(isCurrent
                          ? Color(red: 1.0, green: 0.52, blue: 0.12)
                          : Palette.textSecondary.opacity(isDone ? 0.55 : 0.25))
                    .frame(width: isCurrent ? 16 : 6, height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("预览进度 第 \(tour.sceneIndex + 1) / \(tour.sceneCount) 幕")
    }

    private var tourPausedBanner: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("预览已暂停")
                    .font(.caption.weight(.bold))
                    .foregroundColor(Palette.text)
                Text(tour.status == .pausedByInteraction ? "已切换为手动控制，可自由调节参数" : "点击继续预览回到当前场景")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            AppButton(title: "继续预览",
                      icon: "play.fill",
                      tone: .accent,
                      filled: true,
                      compact: true,
                      expand: false,
                      accessibilityLabel: "继续预览") {
                resumeTour()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.surfaceInset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
    }

    // MARK: Controls

    private var controlsPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    compareEntryCard
                    presetsPanel
                    powerCard.id("power")
                    activePageCard.id("page")
                    inputInjectionCard
                    drivingCard.id("driving")
                    lightsCard
                    musicCard.id("music")
                    weatherCard
                    tpmsCard.id("tpms")
                    notificationCard.id("notifications")
                    popupCard
                    footerHint
                }
                .padding(.horizontal, Layout.screenPadding)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .onAppear {
                guard let anchor = UIDemo.simulatorControlsAnchor else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(anchor, anchor: anchor == "settingsHint" ? .center : .top)
                    }
                }
            }
        }
        .background(Palette.bg)
    }

    private var powerCard: some View {
        SimulatorControlCard(title: "电源控制", icon: "power", tint: Palette.toneA) {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveActionRow {
                    SimulatorChip(title: "开机",
                                  icon: "power",
                                  isOn: state.powerState == .on && !booting,
                                  color: Palette.toneA) {
                        replayBoot()
                    }
                    SimulatorChip(title: "关机",
                                  icon: "poweroff",
                                  isOn: state.powerState == .off,
                                  color: Palette.textSecondary) {
                        powerOff()
                    }
                    SimulatorChip(title: "待机充电",
                                  icon: "bolt.badge.clock.fill",
                                  isOn: state.powerState == .standbyCharge,
                                  color: Palette.green) {
                        enterStandbyCharge()
                    }
                }
                AppButton(title: "重新开机",
                          icon: "arrow.clockwise",
                          tone: .secondary,
                          compact: true,
                          expand: false,
                          accessibilityLabel: "重新开机：重播开机动画") {
                    replayBoot()
                }
                if booting {
                    HStack(spacing: 8) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                            .scaleEffect(0.75)
                        Text("正在播放开机动画…")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Spacer(minLength: 4)
                        Button("跳过") {
                            skipBoot()
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(Palette.toneA)
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("跳过开机动画")
                    }
                } else {
                    Text(powerStatusText)
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("simulator-power-card")
    }

    private var powerStatusText: String {
        switch state.powerState {
        case .on:
            return "开机：点击「开机」重播 PROG_BOOT 开机动画（真实 2.80s 后自动交接驾驶舱）。"
        case .off:
            return "关机：黑屏待机，主题停止渲染；点击「开机」重新启动。"
        case .standbyCharge:
            return "待机充电：渲染 PROG_CHARGE 待机充电画面（主题不支持时显示占位提示）。"
        }
    }

    private func replayBoot() {
        if tour.status.isActive { stopTour() }
        var next = state
        next.powerState = .on
        next.charging = false
        next.gear = .p
        next.speedKmh = 0
        next.dockPage = .home
        next.naviMode = false
        next.activeDockEntryID = nil
        next.resetDockCursorToFirstModal()
        next.incomingCall = false
        next.callState = 0
        next.callElapsedSeconds = 0
        next.callContact = ""
        next.turnLeft = false
        next.turnRight = false
        next.hazard = false
        next.bootRequest += 1
        gestureLastWrittenSpeed = 0
        state = next
        booting = engine.themeInfo?.supportsBoot ?? false
        if !state.animationPlaying {
            state.animationPlaying = true
            engine.setPlaying(true)
        }
    }

    private func skipBoot() {
        guard booting else { return }
        booting = false
        state.bootSkip += 1
        engine.skipBootNow()
        if compareActive && !compareMonitor.isFallbackEngaged {
            compareEngine.skipBootNow()
        }
    }

    private func powerOff() {
        if tour.status.isActive { stopTour() }
        booting = false
        var next = state
        next.powerState = .off
        next.charging = false
        state = next
    }

    private func enterStandbyCharge() {
        if tour.status.isActive { stopTour() }
        booting = false
        var next = state
        next.powerState = .standbyCharge
        next.gear = .p
        next.speedKmh = 0
        next.charging = false
        gestureLastWrittenSpeed = 0
        state = next
    }

    @ViewBuilder
    private var activePageCard: some View {
        switch state.effectiveDockPage {
        case .home:
            EmptyView()
        case .settings:
            settingsPageCard
        case .music:
            musicPageCard
        case .battery:
            batteryPageCard
        case .phone:
            phonePageCard
        case .navigation:
            navigationPageCard
        case .messages:
            genericPageCard(title: "消息页", icon: "message.fill", detail: "消息页由主题的 PROG_MODAL_MSG 程序绘制（列表内容来自 EXT_MSG_COUNT/SEL 与 DYN_MSG_*）。")
        case .trip:
            genericPageCard(title: "行程页", icon: "map.fill", detail: "行程页由主题的 PROG_MODAL_TRIP 程序绘制。")
        case .custom:
            let entry = state.activeDockEntry
            genericPageCard(title: entry?.title ?? "主题页面",
                            icon: entry?.systemImage ?? "square.grid.2x2.fill",
                            detail: "该页面由主题程序 \(entry?.program.map(String.init) ?? "?") 绘制。")
        }
    }

    private func genericPageCard(title: String, icon: String, detail: String) -> some View {
        SimulatorControlCard(title: title, icon: icon, tint: Palette.toneB) {
            Text(detail)
                .font(.caption2)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var settingsPageCard: some View {
        SimulatorControlCard(title: "设置页操作", icon: "gearshape.fill", tint: Palette.toneA) {
            VStack(alignment: .leading, spacing: 10) {
                Text("类目")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(ThemeSimulatorSettingsCatalog.categories.enumerated()), id: \.offset) { index, category in
                            SimulatorChip(title: category.title,
                                          isOn: state.settings.category == index,
                                          color: Palette.toneA) {
                                updateSettings { $0.selectCategory(index) }
                            }
                        }
                    }
                }

                if !state.settings.hasRow {
                    Text("该分类无设置项（设备信息由主题直接渲染）。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("行选择（当前：第 \(state.settings.globalRow + 1) 行 / \(state.settings.currentCategory.title)）")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    AdaptiveActionRow {
                        AppButton(title: "上一行", icon: "arrow.up", tone: .secondary, compact: true, expand: true) {
                            updateSettings { $0.moveRow(by: -1) }
                        }
                        AppButton(title: "下一行", icon: "arrow.down", tone: .secondary, compact: true, expand: true) {
                            updateSettings { $0.moveRow(by: 1) }
                        }
                    }
                    VStack(spacing: 4) {
                        ForEach(0..<state.settings.rowCount, id: \.self) { index in
                            settingRowButton(index: index)
                        }
                    }

                    if let definition = state.settings.currentDefinition {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(definition.title)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(Palette.text)
                                Spacer(minLength: 4)
                                SimulatorChip(title: "编辑",
                                              icon: "pencil",
                                              isOn: editPulseFeedback != nil,
                                              color: Palette.green) {
                                    sendSettingsEditPulse()
                                }
                                .frame(width: 104)
                                .accessibilityLabel("编辑：向主题发送确认脉冲")
                            }
                            Text(definition.detail)
                                .font(.caption2)
                                .foregroundColor(Palette.textSecondary)
                            Text("当前值：\(ThemeSimulatorSettingsCatalog.optionLabel(row: state.settings.globalRow, value: state.settings.currentValue))")
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .foregroundColor(Palette.toneA)
                            settingValueControls
                            HStack(spacing: 6) {
                                Image(systemName: editPulseFeedback == nil ? "info.circle" : "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundColor(editPulseFeedback == nil ? Palette.textSecondary : Palette.green)
                                Text(editPulseFeedback ?? settingsEditHint(for: definition))
                                    .font(.caption2)
                                    .foregroundColor(Palette.textSecondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .id("settingsHint")
                            .accessibilityIdentifier("settings-edit-hint")
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                                .fill(Palette.surfaceInset)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                                .stroke(Palette.border, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private func settingRowButton(index: Int) -> some View {
        let row = state.settings.firstRow + index
        let definition = ThemeSimulatorSettingsCatalog.definition(row: row)
        let selected = state.settings.rowInCategory == index
        let valueLabel = ThemeSimulatorSettingsCatalog.optionLabel(row: row, value: state.settings.value(forRow: row))
        return Button {
            updateSettings { $0.selectRow(index) }
        } label: {
            HStack(spacing: 8) {
                Text(definition?.title ?? "第 \(row + 1) 行")
                    .font(.caption.weight(selected ? .bold : .semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(valueLabel)
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundColor(selected ? Palette.toneA : Palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous)
                    .fill(selected ? Palette.toneA.opacity(0.16) : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius - 2, style: .continuous)
                    .stroke(selected ? Palette.toneA.opacity(0.6) : Palette.border, lineWidth: 1)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("\(definition?.title ?? "设置行")：\(valueLabel)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var settingValueControls: some View {
        let row = state.settings.globalRow
        let optionCount = state.settings.currentOptionCount
        if optionCount <= 1 {
            Text("该行无可调数值。")
                .font(.caption2)
                .foregroundColor(Palette.muted)
        } else if optionCount <= 6 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(0..<optionCount, id: \.self) { value in
                        SimulatorChip(title: ThemeSimulatorSettingsCatalog.optionLabel(row: row, value: value),
                                      isOn: state.settings.currentValue == value,
                                      color: Palette.toneA) {
                            setSettingValue(value)
                        }
                    }
                }
            }
        } else {
            HStack(spacing: 8) {
                AppButton(title: "上一值", icon: "minus", tone: .secondary, compact: true, expand: true) {
                    cycleSettingValue(by: -1)
                }
                AppButton(title: "下一值", icon: "plus", tone: .secondary, compact: true, expand: true) {
                    cycleSettingValue(by: 1)
                }
            }
        }
    }

    private var musicPageCard: some View {
        SimulatorControlCard(title: "音乐页", icon: "music.note", tint: Palette.toneB) {
            VStack(alignment: .leading, spacing: 10) {
                SimulatorChip(title: state.musicPlaying ? "暂停播放" : "继续播放",
                              icon: state.musicPlaying ? "pause.fill" : "play.fill",
                              isOn: state.musicPlaying,
                              color: Palette.toneB) {
                    toggleMusic()
                }
                HStack {
                    Text("播放进度")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Text("\(formattedMusicTime(state.musicProgressSeconds)) / \(formattedMusicTime(ThemeSimulatorBridge.musicDurationSeconds))")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.toneB)
                }
                Slider(value: bind(\.musicProgressSeconds),
                       in: 0...ThemeSimulatorBridge.musicDurationSeconds,
                       step: 1)
                    .tint(Palette.toneB)
                    .accessibilityLabel("音乐播放进度")
                Text("播放时进度按真实时间推进；当前 ABI 无频谱/电平寄存器，不接入麦克风或本地音频电平。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var batteryPageCard: some View {
        SimulatorControlCard(title: "电量页", icon: "bolt.fill", tint: Palette.green) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("电量")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Text("\(Int(state.batteryPercent.rounded()))%")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.green)
                }
                Slider(value: bind(\.batteryPercent), in: 0...100, step: 1)
                    .tint(Palette.green)
                    .accessibilityLabel("电量页电量百分比")
                SimulatorChip(title: state.charging ? "充电中：开" : "充电中：关",
                              icon: "bolt.fill",
                              isOn: state.charging,
                              color: Palette.green) {
                    toggleCharging()
                }
                if state.charging {
                    Text("剩余充电时间约 \(Int(ThemeSimulatorBridge.telemetry(for: state).chargeRemMin.rounded())) 分钟（EXT 估算模型）。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }
            }
        }
    }

    private var phonePageCard: some View {
        SimulatorControlCard(title: "电话页", icon: "phone.fill", tint: Palette.green) {
            VStack(alignment: .leading, spacing: 10) {
                Text("通话状态（EXT285）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                AdaptiveActionRow {
                    SimulatorChip(title: "空闲",
                                  icon: "phone.down",
                                  isOn: state.callState == 0,
                                  color: Palette.green) {
                        selectCallState(0)
                    }
                    SimulatorChip(title: "响铃",
                                  icon: "phone.arrow.down.left",
                                  isOn: state.callState == 1,
                                  color: Palette.amber) {
                        selectCallState(1)
                    }
                    SimulatorChip(title: "通话中",
                                  icon: "phone.fill",
                                  isOn: state.callState == 2,
                                  color: Palette.green) {
                        selectCallState(2)
                    }
                }
                if state.callState == 2 {
                    HStack {
                        Text("通话计时（EXT286）")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Spacer()
                        Text(formattedCallElapsed)
                            .font(.system(.footnote, design: .monospaced).weight(.semibold))
                            .foregroundColor(Palette.green)
                    }
                    Slider(value: bind(\.callElapsedSeconds), in: 0...600, step: 1)
                        .tint(Palette.green)
                        .accessibilityLabel("电话页通话计时秒数")
                }
                Text("电话页由主题来电弹窗渲染（PROG_POPUP · SRC=6 · EXT285/286）。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var navigationPageCard: some View {
        SimulatorControlCard(title: "导航页", icon: "location.north.fill", tint: Palette.toneA) {
            VStack(alignment: .leading, spacing: 6) {
                Text("导航投屏页由主题的 PROG_MODAL_NAVI 程序绘制。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("模拟器保持零投屏覆盖占位（CAST 状态为空），不注入模拟地图图层。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var drivingCard: some View {
        SimulatorControlCard(title: "行驶状态", icon: "speedometer", tint: Palette.toneA) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("车速")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Text("\(Int(effectiveSpeed.rounded())) km/h")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.toneA)
                }
                Slider(value: bind(\.speedKmh), in: 0...120, step: 1)
                    .tint(Palette.toneA)
                    .accessibilityLabel("车速")
                if state.gear == .p || state.gear == .h {
                    Text("P 档 / H 档（坡道驻车）下车速固定为 0。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .r {
                    Text("倒车状态（EXT198）下车速限制在 0–8 km/h。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .a {
                    Text("A 档（NR_GEAR_ID=1）：助力推行，低速辅助功率。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .e {
                    Text("E 档（NR_GEAR_ID=2）：Eco 经济，低功率输出。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .c {
                    Text("C 档（滑行，NR_GEAR_ID=3、EXT_GEAR_RAW=1）：松电门无明显动能回收。新版主题靠 EXT199 显示 C，旧主题回退 D。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .d {
                    Text("D 档（NR_GEAR_ID=3）：通勤，标准功率输出。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .f {
                    Text("F 档（激烈，NR_GEAR_ID=4、EXT_GEAR_RAW=2）：高功率输出，带动能回收。新版主题靠 EXT199 显示 F，旧主题回退 S。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .s {
                    Text("S 档（NR_GEAR_ID=4）：运动，高功率输出。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                } else if state.gear == .x1 || state.gear == .x2 {
                    Text("X1 / X2 为氮气档：X1 就绪，X2 触发 nitro_act。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }

                Text("档位")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ThemeSimulatorGear.pickerOrder) { gear in
                            SimulatorChip(title: gear.title,
                                          isOn: state.gear == gear,
                                          color: Palette.toneA) {
                                selectGear(gear)
                            }
                        }
                    }
                }
                Text("C/F 为 MMAX2 等车型的滑行/激烈档，GEAR_ID 与 D/S 同值（3/4）；新版固件起靠 EXT_GEAR_RAW (199) 区分：E=0、C=1、F=2、D=3、S=4。E 与 S 是两个独立档位，没有 ES 档。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    SimulatorChip(title: state.effectiveReady ? "READY：开" : "READY：关",
                                  icon: "checkmark.circle.fill",
                                  isOn: state.effectiveReady,
                                  color: Palette.green) {
                        state.readyOverride = !state.effectiveReady
                    }
                    Text("READY（NR_READY）默认随档位：P/H 关、骑行档开；手动切换后保持到下次换档。未 READY 时车速与功率归零。")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    SimulatorChip(title: state.regenActive ? "动能回收：开" : "动能回收：关",
                                  icon: "arrow.triangle.2.circlepath",
                                  isOn: state.regenActive,
                                  color: Palette.green) {
                        toggleRegen()
                    }
                    Text(state.effectiveRegen
                         ? String(format: "回收功率 %.2f kW（负功率，EXT287 负电流）",
                                  ThemeSimulatorBridge.telemetry(for: state).powerW / 1000)
                         : "开启后功率为负、EXT287 电流为负；C 档弱回收，F/S 强回收，低速自动衰减。")
                        .font(.caption2)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if state.regenActive {
                    HStack {
                        Text("回收强度")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Spacer()
                        Text("\(Int((state.regenLevel * 100).rounded()))%")
                            .font(.system(.footnote, design: .monospaced).weight(.semibold))
                            .foregroundColor(Palette.green)
                    }
                    Slider(value: bind(\.regenLevel), in: 0...1, step: 0.05)
                        .tint(Palette.green)
                        .accessibilityLabel("动能回收强度")
                }

                HStack {
                    Text("电量")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Text("\(Int(state.batteryPercent.rounded()))%")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.green)
                }
                Slider(value: bind(\.batteryPercent), in: 0...100, step: 1)
                    .tint(Palette.green)
                    .accessibilityLabel("电量百分比")
                SimulatorChip(title: state.charging ? "充电中：开" : "充电中：关",
                              icon: "bolt.fill",
                              isOn: state.charging,
                              color: Palette.green) {
                    toggleCharging()
                }
            }
        }
    }

    private var lightsCard: some View {
        SimulatorControlCard(title: "灯光与信号", icon: "light.max", tint: Palette.amber) {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveActionRow {
                    SimulatorChip(title: "左转", icon: "arrow.left", isOn: state.turnLeft, color: Palette.amber) {
                        toggleLeft()
                    }
                    SimulatorChip(title: "右转", icon: "arrow.right", isOn: state.turnRight, color: Palette.amber) {
                        toggleRight()
                    }
                }
                AdaptiveActionRow {
                    SimulatorChip(title: "双闪", icon: "exclamationmark.triangle.fill", isOn: state.hazard, color: Palette.red) {
                        toggleHazard()
                    }
                }
                Text("大灯")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                AdaptiveActionRow {
                    SimulatorChip(title: "关", icon: "headlight.low.beam", isOn: state.lightMode == .off, color: Palette.toneB) {
                        state.lightMode = .off
                    }
                    SimulatorChip(title: "近光", icon: "headlight.low.beam.fill", isOn: state.lightMode == .lowBeam, color: Palette.toneB) {
                        state.lightMode = .lowBeam
                    }
                    SimulatorChip(title: "远光", icon: "headlight.high.beam.fill", isOn: state.lightMode == .highBeam, color: Palette.toneB) {
                        state.lightMode = .highBeam
                    }
                    SimulatorChip(title: "自动", icon: "a.circle.fill", isOn: state.lightMode == .auto, color: Palette.toneB) {
                        state.lightMode = .auto
                    }
                }
                Text("近光 EXT180=1、远光 EXT180=3、自动 EXT180=4 且 EXT194=1；大灯点亮时 EXT181（示廓灯）同步为 1。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if state.hazard {
                    Text("双闪优先于单侧转向灯（EXT136–138 音量 HUD 不受影响）。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                }
            }
        }
    }

    private var musicCard: some View {
        SimulatorControlCard(title: "音乐与音量", icon: "music.note", tint: Palette.toneB) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                LinearGradient(colors: [Palette.toneA.opacity(0.85), Palette.toneB.opacity(0.75)],
                                               startPoint: .topLeading,
                                               endPoint: .bottomTrailing)
                            )
                        Image(systemName: state.musicPlaying ? "music.note" : "pause.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(state.musicPlaying ? "正在播放" : "已暂停")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text("封面占位 · 曲目信息由主题内置文案渲染")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                SimulatorChip(title: state.musicPlaying ? "音乐播放：开" : "音乐播放：关",
                              icon: "playpause.fill",
                              isOn: state.musicPlaying,
                              color: Palette.toneB) {
                    toggleMusic()
                }

                HStack {
                    Text("播放进度")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Text("\(formattedMusicTime(state.musicProgressSeconds)) / \(formattedMusicTime(ThemeSimulatorBridge.musicDurationSeconds))")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.toneB)
                }
                Slider(value: bind(\.musicProgressSeconds),
                       in: 0...ThemeSimulatorBridge.musicDurationSeconds,
                       step: 1)
                    .tint(Palette.toneB)
                    .accessibilityLabel("音乐播放进度")

                HStack {
                    Text("音量")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Text("\(Int(state.volumePercent.rounded()))%")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .foregroundColor(Palette.toneB)
                }
                Slider(value: bind(\.volumePercent), in: 0...100, step: 1)
                    .tint(Palette.toneB)
                    .accessibilityLabel("音量")
                AdaptiveActionRow {
                    AppButton(title: "音量 + HUD", icon: "speaker.wave.3.fill", tone: .secondary, compact: true, expand: true) {
                        triggerVolume(direction: 1)
                    }
                    AppButton(title: "音量 - HUD", icon: "speaker.wave.1.fill", tone: .secondary, compact: true, expand: true) {
                        triggerVolume(direction: 0)
                    }
                }
                Text("触发 EXT137 计数递增，主题在仪表 / 音乐 / 设置页左上滑出音量 HUD。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var weatherCard: some View {
        SimulatorControlCard(title: "天气与日夜", icon: "cloud.sun.fill", tint: Palette.toneB) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("天气类型（EXT280）")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Menu {
                        ForEach(0..<ThemeSimulatorScreen.weatherNames.count, id: \.self) { index in
                            Button {
                                setWeatherType(index)
                            } label: {
                                if state.weatherType == index {
                                    Label("\(index) · \(ThemeSimulatorScreen.weatherNames[index])", systemImage: "checkmark")
                                } else {
                                    Text("\(index) · \(ThemeSimulatorScreen.weatherNames[index])")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(state.weatherType) · \(ThemeSimulatorScreen.weatherNames[min(max(state.weatherType, 0), ThemeSimulatorScreen.weatherNames.count - 1)])")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundColor(Palette.toneB)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Palette.toneB.opacity(0.12)))
                        .overlay(Capsule().stroke(Palette.toneB.opacity(0.35), lineWidth: 1))
                    }
                    .accessibilityLabel("天气类型")
                }
                Toggle(isOn: dayModeBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("白天模式（EXT281）")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        HStack(spacing: 6) {
                            Text(DayNightMode.paletteLabel(flag: state.weatherFlag))
                                .font(.caption2)
                                .foregroundColor(Palette.textSecondary)
                            Text(dayNight.userOverrode ? "已手动选择" : "跟随本地时间 · 19:00–07:00 夜间")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(Palette.toneB)
                        }
                    }
                }
                .tint(Palette.toneB)
                .accessibilityLabel("白天模式 EXT281，\(DayNightMode.paletteLabel(flag: state.weatherFlag))")
            }
        }
    }

    private var notificationCard: some View {
        SimulatorControlCard(title: "通知与报警", icon: "bell.badge.fill", tint: Palette.red) {
            VStack(alignment: .leading, spacing: 8) {
                Text("逐项开关固件通知：胎压走 EXT186 + 胎压值，ABS 走 EXT189 红色故障，故障码走 EXT187；全部同步进消息槽（EXT100-119）与顶部弹窗（EXT130-135 的 level/src）。电池/电机高温、保养无专用 ABI 位，按固件方式以故障消息 + 弹窗呈现。来电弹窗优先于报警弹窗。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AdaptiveActionRow {
                    notificationChip(.tirePressure, icon: "gauge.with.dots.needle.33percent")
                    notificationChip(.batteryOverheat, icon: "thermometer.high")
                }
                AdaptiveActionRow {
                    notificationChip(.motorOverheat, icon: "engine.combustion.fill")
                    notificationChip(.absFault, icon: "exclamationmark.octagon.fill")
                }
                AdaptiveActionRow {
                    notificationChip(.obdFault, icon: "wrench.and.screwdriver.fill")
                    notificationChip(.lowBattery, icon: "battery.25percent")
                }
                AdaptiveActionRow {
                    notificationChip(.maintenance, icon: "calendar.badge.clock")
                    notificationChip(.sideStand, icon: "parkingsign.circle.fill")
                }
                AdaptiveActionRow {
                    notificationChip(.headLock, icon: "lock.fill")
                    if !state.activeNotifications.isEmpty {
                        SimulatorChip(title: "全部关闭", icon: "bell.slash.fill", isOn: false, color: Palette.muted) {
                            state.activeNotifications = []
                        }
                    }
                }
                if !state.activeNotifications.isEmpty {
                    Text("已激活 \(state.activeNotifications.count) 项 · 弹窗显示最高等级一项；消息页按等级与优先级列出。")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text("模拟发送通知（选类型与等级，发送后进消息槽与顶部弹窗）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                AdaptiveActionRow {
                    ForEach(ThemeSimulatorSimulatedNotificationType.allCases) { type in
                        SimulatorChip(title: type.title,
                                      icon: simulatedTypeIcon(type),
                                      isOn: simulatedType == type,
                                      color: Palette.toneB) {
                            simulatedType = type
                        }
                    }
                }
                AdaptiveActionRow {
                    SimulatorChip(title: "通知", icon: "info.circle", isOn: simulatedLevel == 0, color: Palette.toneB) { simulatedLevel = 0 }
                    SimulatorChip(title: "警告", icon: "exclamationmark.triangle", isOn: simulatedLevel == 1, color: Palette.amber) { simulatedLevel = 1 }
                    SimulatorChip(title: "严重", icon: "exclamationmark.octagon.fill", isOn: simulatedLevel == 2, color: Palette.red) { simulatedLevel = 2 }
                }
                AdaptiveActionRow {
                    SimulatorChip(title: "发送通知",
                                  icon: "paperplane.fill",
                                  isOn: state.simulatedNotification != nil,
                                  color: Palette.red) {
                        state.simulatedNotification = ThemeSimulatorSimulatedNotification(type: simulatedType, level: simulatedLevel)
                    }
                    if state.simulatedNotification != nil {
                        SimulatorChip(title: "清除通知", icon: "bell.slash", isOn: false, color: Palette.muted) {
                            state.simulatedNotification = nil
                        }
                    }
                    SimulatorChip(title: state.callState == 1 ? "挂断来电" : "发送来电",
                                  icon: state.callState == 1 ? "phone.down.fill" : "phone.arrow.down.left",
                                  isOn: state.callState == 1,
                                  color: Palette.green) {
                        if state.callState == 1 {
                            selectCallState(0)
                        } else {
                            selectCallState(1)
                        }
                    }
                }
                if let simulated = state.simulatedNotification {
                    Text("已发送：\(simulated.type.title) · \(["通知", "警告", "严重"][simulated.level])级（弹窗同级优先于报警，来电最高）")
                        .font(.caption2)
                        .foregroundColor(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func simulatedTypeIcon(_ type: ThemeSimulatorSimulatedNotificationType) -> String {
        switch type {
        case .tirePressure: return "gauge.with.dots.needle.33percent"
        case .fault: return "wrench.and.screwdriver.fill"
        case .maintenance: return "calendar.badge.clock"
        case .sideStand: return "parkingsign.circle.fill"
        case .headLock: return "lock.fill"
        }
    }

    // MARK: 胎压监测（build49 可调）

    private var tpmsCard: some View {
        SimulatorControlCard(title: "胎压监测", icon: "gauge.with.dots.needle.50percent", tint: Palette.amber) {
            VStack(alignment: .leading, spacing: 8) {
                Text("前后轮气压/温度滑杆直达胎压寄存器；低于 2.1 bar 偏低、低于 1.8 bar 自动胎压报警（EXT186）。关掉数据开关模拟无 TPMS 车型（寄存器为 0，主题隐藏胎压格）。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: bind(\.tpmsHasData)) {
                    Text(state.tpmsHasData ? "有胎压数据" : "无数据（无 TPMS）")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Palette.text)
                }
                .tint(Palette.amber)
                .accessibilityLabel("胎压数据开关")
                if state.tpmsHasData {
                    tpmsSlider(title: "前轮气压", value: bind(\.frontTirePressureBar),
                               range: 0...4, step: 0.1, unit: "bar", digits: 1)
                    tpmsSlider(title: "后轮气压", value: bind(\.rearTirePressureBar),
                               range: 0...4, step: 0.1, unit: "bar", digits: 1)
                    tpmsSlider(title: "前轮温度", value: bind(\.frontTireTempC),
                               range: -10...70, step: 1, unit: "°C", digits: 0)
                    tpmsSlider(title: "后轮温度", value: bind(\.rearTireTempC),
                               range: -10...70, step: 1, unit: "°C", digits: 0)
                    Text(tpmsStatusText)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(tpmsStatusColor)
                }
                AdaptiveActionRow {
                    SimulatorChip(title: "正常 2.4/2.5", icon: "checkmark.circle", isOn: false, color: Palette.green) {
                        state.tpmsHasData = true
                        state.frontTirePressureBar = 2.4
                        state.rearTirePressureBar = 2.5
                    }
                    SimulatorChip(title: "低压 1.7", icon: "exclamationmark.triangle.fill", isOn: false, color: Palette.red) {
                        state.tpmsHasData = true
                        state.frontTirePressureBar = 1.7
                    }
                    SimulatorChip(title: "无数据", icon: "gauge.with.dots.needle.0percent", isOn: !state.tpmsHasData, color: Palette.muted) {
                        state.tpmsHasData = false
                    }
                }
            }
        }
    }

    private func tpmsSlider(title: String, value: Binding<Double>,
                            range: ClosedRange<Double>, step: Double,
                            unit: String, digits: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer()
                Text(String(format: "%.*f %@", digits, value.wrappedValue, unit))
                    .font(.system(.footnote, design: .monospaced).weight(.semibold))
                    .foregroundColor(Palette.amber)
            }
            Slider(value: value, in: range, step: step)
                .tint(Palette.amber)
                .accessibilityLabel(title)
        }
    }

    private var tpmsStatusText: String {
        let lowest = min(state.frontTirePressureBar, state.rearTirePressureBar)
        if lowest < 1.8 { return "低压报警：最低 \(String(format: "%.1f", lowest)) bar（EXT186 已置位）" }
        if lowest < 2.1 { return "气压偏低：最低 \(String(format: "%.1f", lowest)) bar" }
        return "气压正常"
    }

    private var tpmsStatusColor: Color {
        let lowest = min(state.frontTirePressureBar, state.rearTirePressureBar)
        if lowest < 1.8 { return Palette.red }
        if lowest < 2.1 { return Palette.amber }
        return Palette.green
    }

    private func notificationChip(_ notification: ThemeSimulatorNotification, icon: String) -> some View {
        SimulatorChip(title: notification.title,
                      icon: icon,
                      isOn: state.activeNotifications.contains(notification),
                      color: notification.level >= 2 ? Palette.red : (notification.level == 1 ? Palette.amber : Palette.toneB)) {
            toggleNotification(notification)
        }
    }

    private func toggleNotification(_ notification: ThemeSimulatorNotification) {
        if state.activeNotifications.contains(notification) {
            state.activeNotifications.remove(notification)
        } else {
            state.activeNotifications.insert(notification)
        }
    }

    private var popupCard: some View {
        SimulatorControlCard(title: "弹窗与导航", icon: "rectangle.on.rectangle", tint: Palette.toneA) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: naviPageBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导航模式（PROG_MODAL_NAVI）")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Text("叠加导航弹窗，检验遮罩与返回逻辑。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                .tint(Palette.toneA)
                .accessibilityLabel("导航模式")
                Text("通话状态（EXT285）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                AdaptiveActionRow {
                    SimulatorChip(title: "空闲",
                                  icon: "phone.down",
                                  isOn: state.callState == 0,
                                  color: Palette.green) {
                        selectCallState(0)
                    }
                    SimulatorChip(title: "响铃",
                                  icon: "phone.arrow.down.left",
                                  isOn: state.callState == 1,
                                  color: Palette.amber) {
                        selectCallState(1)
                    }
                    SimulatorChip(title: "通话中",
                                  icon: "phone.fill",
                                  isOn: state.callState == 2,
                                  color: Palette.green) {
                        selectCallState(2)
                    }
                }
                if state.callState == 2 {
                    HStack {
                        Text("通话计时（EXT286）")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Palette.text)
                        Spacer()
                        Text(formattedCallElapsed)
                            .font(.system(.footnote, design: .monospaced).weight(.semibold))
                            .foregroundColor(Palette.green)
                    }
                    Slider(value: bind(\.callElapsedSeconds), in: 0...600, step: 1)
                        .tint(Palette.green)
                        .accessibilityLabel("通话计时秒数")
                }
                SimulatorChip(title: state.incomingCall ? "结束来电弹窗" : "模拟来电弹窗",
                              icon: state.incomingCall ? "phone.down.fill" : "phone.arrow.down.left",
                              isOn: state.incomingCall,
                              color: Palette.green) {
                    toggleIncomingCall()
                }
                Text("来电弹窗仅在主题声明 FLAG_HAS_POPUP 且包含 POPUP 程序时显示。")
                    .font(.caption2)
                    .foregroundColor(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footerHint: some View {
        Text("854 × 480 画布按比例缩放 · 离线 WKWebView 运行 NTM 字节码 VM · 不会连接车辆或网络")
            .font(.caption2)
            .foregroundColor(Palette.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Input injection (W4)

    private var inputInjectionCard: some View {
        SimulatorControlCard(title: "输入注入（车把按键）", icon: "button.programmable", tint: Palette.toneB) {
            VStack(alignment: .leading, spacing: 8) {
                Text("向主题 VM 注入真实按键事件：滚轮上/下、确认、返回。主题载入后滚轮上下移动底栏光标（循环），确认打开所选页面，返回回到仪表；画布左右滑动复用同一路径（滑动移动光标、松手确认）。设置页滚轮移行/确认编辑，响铃时滚轮下接听/上拒接，通话中确认挂断。")
                    .font(.caption2)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AdaptiveActionRow {
                    inputButton(.wheelUp)
                    inputButton(.wheelDown)
                }
                AdaptiveActionRow {
                    inputButton(.confirm)
                    inputButton(.back)
                }
                if let feedback = inputFeedback {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundColor(Palette.green)
                        Text(feedback)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.green.opacity(0.10)))
                    .accessibilityIdentifier("simulator-input-feedback")
                }
                HStack(spacing: 8) {
                    Text("已注入 \(state.inputEventCount) 次 · 最近 \(lastInputEventTitle)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                    Spacer(minLength: 0)
                    if state.inputEventCount > 0 {
                        Button("清零") {
                            state.inputEventCount = 0
                            state.inputEventLast = 0
                            inputFeedback = nil
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Palette.textSecondary)
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel("清零输入计数")
                    }
                }
            }
        }
    }

    private var lastInputEventTitle: String {
        if let event = SimulatorInputEvent.allCases.first(where: { $0.code == state.inputEventLast }) {
            return event.title
        }
        return "无"
    }

    private func inputButton(_ event: SimulatorInputEvent) -> some View {
        AppButton(title: event.title,
                  icon: event.systemImage,
                  tone: .secondary,
                  compact: true,
                  expand: true,
                  accessibilityLabel: "注入按键：\(event.title)") {
            injectInput(event)
        }
    }

    private func injectInput(_ event: SimulatorInputEvent) {
        if tour.status == .playing { tour.pauseForInteraction() }
        let base = state
        let outcome = SimulatorInputInjector.inject(event, into: base)
        var next = outcome.state
        next.inputEvent = event.code
        next.inputEventCount = base.inputEventCount + 1
        next.inputEventLast = event.code
        gestureLastWrittenSpeed = next.speedKmh
        state = next
        inputFeedback = "\(event.title)：\(outcome.actionSummary)"
        inputFeedbackTask?.cancel()
        inputFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            inputFeedback = nil
        }
    }

    // MARK: Music playback clock (W5)

    /// 探测结论：当前 VM / NTM ABI 没有任何频谱或电平寄存器（`EXT_` 只有
    /// `MUSIC_HAS_LYRIC=129`，`NR_` 只有进度/时长/比例/播放），主题也不消费音频电平，
    /// 所以这里只做实时进度推进 + 播放/暂停 + 拖动，不接麦克风/本地音频。
    private func tickMusicClock() {
        guard tour.status != .playing, !replayActive else {
            musicLastTick = Date()
            return
        }
        let now = Date()
        let dt = musicLastTick.map { now.timeIntervalSince($0) } ?? PreviewTour.tickInterval
        musicLastTick = now
        guard state.musicPlaying else {
            musicClock.setPlaying(false)
            musicClock.seek(to: state.musicProgressSeconds)
            return
        }
        if abs(musicClock.progress - state.musicProgressSeconds) > 0.6 {
            // Manual scrub happened: accept the slider position as authoritative.
            musicClock.seek(to: state.musicProgressSeconds)
        }
        musicClock.setPlaying(true)
        let next = musicClock.tick(dt: min(max(dt, 0), 0.5))
        if abs(next - state.musicProgressSeconds) > 0.001 {
            state.musicProgressSeconds = next
        }
    }

    private func syncMusicClockFromState() {
        musicClock.seek(to: state.musicProgressSeconds)
        musicClock.setPlaying(state.musicPlaying)
        musicLastTick = Date()
    }

    // MARK: Scene presets

    private var presetsPanel: some View {
        SimulatorPresetsPanel(presets: presets,
                              appliedPresetID: appliedPresetID,
                              feedback: presetFeedback,
                              feedbackIsError: presetFeedbackIsError,
                              onApply: { applyPreset($0) },
                              onRequestSave: { presetNameRequest = SimulatorPresetNameRequest(mode: .save) },
                              onRequestRename: { presetNameRequest = SimulatorPresetNameRequest(mode: .rename($0)) },
                              onDelete: { presetPendingDelete = $0 },
                              onExport: { exportPreset($0) },
                              onImport: { presetSheet = .importer },
                              onPlayDemo: { playDemo(with: $0) },
                              onRequestFullEditor: { presetSheet = .editor(nil) },
                              onRequestEdit: { presetSheet = .editor($0) },
                              onDuplicate: { duplicatePreset($0) })
            .id("presets")
            .sheet(item: $presetSheet) { sheet in
                presetSheetContent(sheet)
            }
    }

    @ViewBuilder
    private func presetSheetContent(_ sheet: SimulatorPresetSheet) -> some View {
        switch sheet {
        case .importer:
            DocumentPicker(onPick: { url in
                presetSheet = nil
                importPreset(from: url)
            }, onCancel: {
                presetSheet = nil
            })
        case .share(let item):
            ShareSheet(items: [item.url])
        case .editor(let preset):
            CustomPresetEditorView(existingNames: existingEditorNames(editing: preset),
                                   editing: preset,
                                   initialState: preset == nil ? state : nil,
                                   onCancel: { presetSheet = nil },
                                   onSave: { draft in saveEditorPreset(draft, editing: preset) })
                .appSheetPresentation()
        }
    }

    private func existingEditorNames(editing: SimulatorPreset?) -> Set<String> {
        Set(presets.filter { $0.id != editing?.id }.map(\.name))
    }

    /// build66：完整编辑表单保存——新建走 addCustom，编辑走原地 update（保留 id/createdAt）。
    private func saveEditorPreset(_ draft: SimulatorCustomPresetDraft, editing: SimulatorPreset?) {
        presetSheet = nil
        do {
            let saved: SimulatorPreset
            if let editing {
                saved = try presetStore.update(id: editing.id, draft: draft)
            } else {
                saved = try presetStore.addCustom(draft)
            }
            presets = presetStore.load()
            appliedPresetID = saved.id
            showPresetFeedback(editing == nil
                               ? "已保存自定义预设「\(saved.name)」"
                               : "已更新自定义预设「\(saved.name)」", error: false)
        } catch {
            showPresetFeedback("保存自定义预设失败：\(error.localizedDescription)", error: true)
        }
    }

    /// build66：复制为自定义预设（内置/自定义都可复制）。
    private func duplicatePreset(_ preset: SimulatorPreset) {
        do {
            let copy = try presetStore.duplicate(id: preset.id)
            presets = presetStore.load()
            appliedPresetID = copy.id
            showPresetFeedback("已复制为自定义预设「\(copy.name)」", error: false)
        } catch {
            showPresetFeedback("复制失败：\(error.localizedDescription)", error: true)
        }
    }

    private func applyPreset(_ preset: SimulatorPreset, announce: Bool = true) {
        if tour.status == .playing { tour.pauseForInteraction() }
        if replayActive || request.liveCoPilot { stopReplayOrLive() }
        booting = false
        let next = preset.applied(to: state)
        dayNight = DayNightSession(flag: next.weatherFlag, userOverrode: true)
        gestureLastWrittenSpeed = next.speedKmh
        state = next
        syncMusicClockFromState()
        popAnimating = next.activeDockEntryID != nil
        appliedPresetID = preset.id
        if announce {
            showPresetFeedback("已应用预设「\(preset.name)」", error: false)
        }
    }

    /// 自定义预设演示：先应用预设作基底，再以它启动演示巡游。
    private func playDemo(with preset: SimulatorPreset) {
        applyPreset(preset)
        startTour()
        showPresetFeedback("以预设「\(preset.name)」播放演示", error: false)
    }

    private func existingPresetNames(for request: SimulatorPresetNameRequest) -> Set<String> {
        switch request.mode {
        case .save:
            return Set(presets.map(\.name))
        case .rename(let preset):
            return Set(presets.filter { $0.id != preset.id }.map(\.name))
        }
    }

    private func confirmPresetName(_ request: SimulatorPresetNameRequest, name: String) {
        presetNameRequest = nil
        switch request.mode {
        case .save:
            do {
                let preset = try presetStore.saveCurrent(name: name, from: state)
                presets = presetStore.load()
                appliedPresetID = preset.id
                showPresetFeedback("已保存自定义预设「\(preset.name)」", error: false)
            } catch {
                showPresetFeedback("保存自定义预设失败：\(error.localizedDescription)", error: true)
            }
        case .rename(let preset):
            do {
                let renamed = try presetStore.rename(id: preset.id, to: name)
                presets = presetStore.load()
                if appliedPresetID == preset.id { appliedPresetID = renamed.id }
                showPresetFeedback("已重命名为「\(renamed.name)」", error: false)
            } catch {
                showPresetFeedback("重命名失败：\(error.localizedDescription)", error: true)
            }
        }
    }

    private func deletePreset(_ preset: SimulatorPreset) {
        do {
            _ = try presetStore.delete(id: preset.id)
            presets = presetStore.load()
            if appliedPresetID == preset.id { appliedPresetID = nil }
            showPresetFeedback("已删除预设「\(preset.name)」", error: false)
        } catch {
            showPresetFeedback("删除失败：\(error.localizedDescription)", error: true)
        }
    }

    private func exportPreset(_ preset: SimulatorPreset) {
        do {
            let data = try presetStore.exportData(for: preset)
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MiOSFlasherPresets", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let safeName = preset.name
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "\\", with: "_")
                .replacingOccurrences(of: ":", with: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fileName = "simulator-preset-\(safeName.isEmpty ? "preset" : safeName).json"
            let url = dir.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            presetSheet = .share(SimulatorPresetShareItem(url: url))
        } catch {
            showPresetFeedback("导出失败：\(error.localizedDescription)", error: true)
        }
    }

    private func importPreset(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let imported = try presetStore.importData(data)
            presets = presetStore.load()
            if imported.count == 1, let first = imported.first {
                showPresetFeedback("已导入预设「\(first.name)」", error: false)
            } else {
                showPresetFeedback("已导入 \(imported.count) 个预设", error: false)
            }
        } catch {
            showPresetFeedback("导入失败：\(error.localizedDescription)", error: true)
        }
    }

    private func showPresetFeedback(_ message: String, error: Bool) {
        presetFeedback = message
        presetFeedbackIsError = error
        presetFeedbackTask?.cancel()
        presetFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            presetFeedback = nil
        }
    }

    // MARK: State helpers

    private func bind<Value>(_ keyPath: WritableKeyPath<ThemeSimulatorState, Value>) -> Binding<Value> {
        Binding(get: { state[keyPath: keyPath] },
                set: { newValue in state[keyPath: keyPath] = newValue })
    }

    private func selectDockEntry(_ entry: ThemeSimulatorDockEntry) {
        var next = state
        if entry.isHome {
            next.returnToCockpit()
            state = next
            popAnimating = false
            return
        }
        if !next.dockEntries.isEmpty {
            if let index = next.dockEntries.firstIndex(where: { $0.id == entry.id }) {
                next.dockCursor = index
            }
            next.openDockEntry(id: entry.id)
        } else {
            next.dockPage = entry.kind
            next.naviMode = (entry.kind == .navigation)
            next.menuPopT = 0
            if entry.kind == .phone && next.callContact.isEmpty {
                next.callContact = PreviewTour.callContact
            }
        }
        state = next
        popAnimating = true
    }

    /// Apply the probed dock layout from the loaded theme to the simulator state.
    private func syncThemeDockLayout() {
        guard let info = engine.themeInfo else { return }
        let layout = info.dockLayout
        guard layout.entries != state.dockEntries
                || layout.hasCallPopupPage != state.hasCallPopupPage else { return }
        var next = state
        next.applyDockLayout(layout)
        state = next
    }

    /// 设置面板的任何操作都先把画布切到设置页：主题的设置程序
    /// （PROG_MODAL_SET）只在设置页打开时运行，脉冲与数值变化在
    /// 驾驶舱帧上会被吞掉，表现为日夜/色调切不动。
    private func ensureSettingsPageOpen(_ next: inout ThemeSimulatorState) {
        guard next.effectiveDockPage != .settings else { return }
        if let entry = next.dockEntries.first(where: { $0.kind == .settings }) {
            if let index = next.dockEntries.firstIndex(where: { $0.id == entry.id }) {
                next.dockCursor = index
            }
            next.openDockEntry(id: entry.id)
        } else {
            next.dockPage = .settings
            next.naviMode = false
            next.menuPopT = 0
        }
    }

    private func updateSettings(_ transform: (inout ThemeSimulatorSettingsState) -> Void) {
        var next = state
        ensureSettingsPageOpen(&next)
        transform(&next.settings)
        state = next
    }

    private func settingsEditHint(for definition: ThemeSimulatorSettingDefinition) -> String {
        let semantic = definition.semantic.isEmpty ? definition.title : definition.semantic
        return "点编辑或调整数值都会向主题发送确认脉冲 · \(semantic)"
    }

    /// 设置页编辑动作：向 VM 发送真实的 0→1（至少一帧）→0 确认脉冲（对应固件 EXT_SET_EDIT 上升沿）。
    private func sendSettingsEditPulse() {
        guard state.settings.hasRow else { return }
        if tour.status == .playing { tour.pauseForInteraction() }
        var next = state
        ensureSettingsPageOpen(&next)
        next.sendSettingsEditPulse()
        state = next
        let row = next.settings.globalRow
        editPulseFeedback = "已发送编辑脉冲 · 第 \(row + 1) 行"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if state.settingsEditPulse == next.settingsEditPulse {
                editPulseFeedback = nil
            }
        }
    }

    private func setSettingValue(_ value: Int) {
        // 改值同时发送确认脉冲：主题靠 EXT_SET_EDIT 上升沿触发搭载行
        // 动作（主/副色调、外观、胎压），只改固件值色调不会动。
        var next = state
        ensureSettingsPageOpen(&next)
        next.setCurrentSettingsValue(value)
        state = next
        showEditPulseFeedback()
    }

    private func cycleSettingValue(by delta: Int) {
        var next = state
        ensureSettingsPageOpen(&next)
        next.cycleCurrentSettingsValue(by: delta)
        state = next
        showEditPulseFeedback()
    }

    private func showEditPulseFeedback() {
        let row = state.settings.globalRow
        editPulseFeedback = "已发送编辑脉冲 · 第 \(row + 1) 行"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if editPulseFeedback != nil { editPulseFeedback = nil }
        }
    }

    private func formattedMusicTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var naviPageBinding: Binding<Bool> {
        Binding(get: { state.effectiveDockPage == .navigation },
                set: { isOn in
                    var next = state
                    if isOn {
                        if let entry = next.dockEntries.first(where: { $0.kind == .navigation }) {
                            next.openDockEntry(id: entry.id)
                        } else {
                            next.dockPage = .navigation
                            next.naviMode = true
                            next.menuPopT = 0
                        }
                    } else {
                        next.returnToCockpit()
                    }
                    state = next
                    if isOn { popAnimating = true }
                })
    }

    private func toggleCharging() {
        if state.powerState == .standbyCharge {
            state.powerState = .on
            state.charging = false
            return
        }
        if state.powerState == .off { state.powerState = .on }
        state.charging.toggle()
        if state.charging {
            state.gear = .p
            state.speedKmh = 0
            state.regenActive = false
        }
    }

    private func toggleRegen() {
        state.regenActive.toggle()
        guard state.regenActive else { return }
        state.charging = false
        if state.powerState != .on { state.powerState = .on }
        // 一键可见：驻车/倒车/氮气档或静止时切到 D 档巡航再回收。
        switch state.gear {
        case .p, .h, .r, .x1, .x2:
            state.gear = .d
            state.readyOverride = nil
            if state.speedKmh <= 3 { state.speedKmh = 42 }
        case .a, .e, .c, .d, .f, .s:
            if state.speedKmh <= 3 { state.speedKmh = 42 }
        }
    }


    private func toggleMusic() {
        state.musicPlaying.toggle()
        musicClock.setPlaying(state.musicPlaying)
        musicLastTick = Date()
    }

    private func setWeatherType(_ index: Int) {
        state.weatherType = index
    }

    private func selectCallState(_ value: Int) {
        state.callState = value
        state.incomingCall = value != 0
        if value == 0 {
            state.callElapsedSeconds = 0
            state.callContact = ""
        } else if state.callContact.isEmpty {
            state.callContact = PreviewTour.callContact
        }
    }

    private func toggleIncomingCall() {
        if state.incomingCall {
            selectCallState(0)
        } else {
            selectCallState(1)
        }
    }

    private var formattedCallElapsed: String {
        let total = max(0, Int(state.callElapsedSeconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var effectiveSpeed: Double {
        switch state.gear {
        case .p, .h: return 0
        case .r: return min(max(0, state.speedKmh), 8)
        default: return max(0, state.speedKmh)
        }
    }

    private var dayModeBinding: Binding<Bool> {
        Binding(get: { state.weatherFlag == 1 },
                set: { setUserDayNight(isDay: $0) })
    }

    // MARK: Day/night default (N1)

    /// 打开模拟器：EXT281 默认跟随手机本地时间（19:00–07:00 夜间），
    /// 之后用户手动切换则保持到本次模拟器关闭。
    private func syncDayNightOnOpen() {
        if UIDemo.simulatorPinsUserDayNight {
            dayNight = DayNightSession(flag: state.weatherFlag, userOverrode: true)
            return
        }
        let session = UIDemo.simulatorDayNightSession
        dayNight = session
        if state.weatherFlag != session.flag {
            state.weatherFlag = session.flag
        }
    }

    private func setUserDayNight(isDay: Bool) {
        dayNight.setUserFlag(isDay ? 1 : 0)
        state.weatherFlag = isDay ? 1 : 0
    }

    /// 未手动切换且不在演示/回放/暂停场景中时，随时间窗口刷新默认值。
    private func tickDayNight() {
        guard !dayNight.userOverrode, tour.status == .inactive, !replayActive else { return }
        var next = dayNight
        next.refreshForTime(date: Date())
        if next != dayNight {
            dayNight = next
        }
        if state.weatherFlag != next.flag {
            state.weatherFlag = next.flag
        }
    }

    private func togglePlaying() {
        state.animationPlaying.toggle()
        engine.setPlaying(state.animationPlaying)
        if compareActive && !compareMonitor.isFallbackEngaged {
            compareEngine.setPlaying(state.animationPlaying)
        }
    }

    private func selectGear(_ gear: ThemeSimulatorGear) {
        state.gear = gear
        state.readyOverride = nil // 换档回到 READY 随档位默认
        if gear == .p || gear == .h {
            state.speedKmh = 0
            state.regenActive = false
        } else if gear == .r {
            if state.speedKmh > 8 { state.speedKmh = 8 }
            state.regenActive = false
        } else if gear == .x1 || gear == .x2 {
            state.regenActive = false
        }
    }

    private func toggleLeft() {
        state.turnLeft.toggle()
        if state.turnLeft { state.turnRight = false }
    }

    private func toggleRight() {
        state.turnRight.toggle()
        if state.turnRight { state.turnLeft = false }
    }

    private func toggleHazard() {
        state.hazard.toggle()
        if state.hazard {
            state.turnLeft = false
            state.turnRight = false
        }
    }

    private func triggerVolume(direction: Int) {
        state.volumeDirection = direction
        state.volumeTrigger += 1
        if !state.animationPlaying {
            state.animationPlaying = true
            engine.setPlaying(true)
            if compareActive && !compareMonitor.isFallbackEngaged {
                compareEngine.setPlaying(true)
            }
        }
    }

    // MARK: A/B wipe compare (N2)

    @ViewBuilder
    private var compareCanvasLayer: some View {
        ZStack {
            if compareMonitor.isFallbackEngaged {
                if let image = compareFallbackImage {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                } else {
                    Color.black
                }
            } else {
                SimulatorWebView(engine: compareEngine)
            }
            if compareLoadingB {
                VStack(spacing: 6) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                    Text("正在载入对比主题 B…")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.72)))
            }
        }
    }

    private func compareSideBadge(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.caption2.weight(.bold))
            .foregroundColor(.white)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().stroke(color.opacity(0.85), lineWidth: 1))
    }

    private func compareDividerOverlay(proxy: GeometryProxy) -> some View {
        let width = proxy.size.width
        let height = proxy.size.height
        let x = width * CGFloat(compareDivider.fraction)
        let percent = Int((compareDivider.fraction * 100).rounded())
        return ZStack {
            VStack {
                HStack(spacing: 6) {
                    compareSideBadge("A · \(request.themeName)", color: Palette.toneA)
                    Spacer(minLength: 0)
                    compareSideBadge("B · \(compareThemeNameB ?? "—")", color: Palette.toneB)
                }
                .padding(8)
                Spacer(minLength: 0)
            }
            Rectangle()
                .fill(Color.white.opacity(compareDividerDragging ? 1.0 : 0.85))
                .frame(width: compareDividerDragging ? 3 : 2, height: height)
                .shadow(color: Color.black.opacity(0.5), radius: 2, x: 0, y: 0)
                .position(x: x, y: height / 2)
            ZStack {
                Circle()
                    .fill(Palette.surface.opacity(0.96))
                Circle()
                    .strokeBorder(compareDividerDragging ? Palette.toneA : Color.white.opacity(0.85),
                                  lineWidth: compareDividerDragging ? 2 : 1.2)
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: compareDividerDragging ? 13 : 11, weight: .bold))
                    .foregroundColor(compareDividerDragging ? Palette.toneA : Palette.text)
            }
            .frame(width: compareDividerDragging ? 46 : 36, height: compareDividerDragging ? 46 : 36)
            .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 2)
            .position(x: x, y: height / 2)
            .accessibilityElement()
            .accessibilityLabel("A/B 对比分隔线")
            .accessibilityValue("A 占 \(percent)%，拖动调整")
            .accessibilityIdentifier("compare-divider-handle")
            if compareDividerDragging {
                Text("拖动中 · A \(percent)% / B \(100 - percent)%")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Palette.toneA.opacity(0.92)))
                    .position(x: min(max(x, 78), max(width - 78, 78)), y: height - 18)
                    .accessibilityIdentifier("compare-divider-dragging-badge")
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var compareEntryCard: some View {
        if !request.liveCoPilot {
            SimulatorControlCard(title: "A/B 对比", icon: "rectangle.split.2x1", tint: Palette.toneB) {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = compareErrorB {
                        MessageBanner(tone: .error, message: error, title: "对比主题 B 加载失败")
                    }
                    if compareActive {
                        KeyValueRow(key: "左侧 A", value: request.themeName)
                        KeyValueRow(key: "右侧 B", value: compareThemeNameB ?? "载入中…")
                        Text(compareMonitor.isFallbackEngaged
                             ? "性能降级：B 侧以 15fps 固定步长帧捕获，A 侧继续实时渲染。"
                             : "双引擎锁定步进：遥测 / 演示 / 底栏 / 输入注入同步驱动两侧。拖动中间分隔线查看差异。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        AdaptiveActionRow {
                            AppButton(title: "更换 B", icon: "rectangle.split.2x1", tone: .secondary, compact: true, expand: true) {
                                showComparePicker = true
                            }
                            AppButton(title: "退出对比", icon: "xmark", tone: .neutral, compact: true, expand: false) {
                                exitCompare()
                            }
                        }
                    } else {
                        Text("选择主题 B，与当前主题 \(request.themeName) 左右分屏对比；两侧共享同一遥测状态。")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        AppButton(title: "对比 · 选择主题 B", icon: "rectangle.split.2x1", tone: .accent, compact: true, expand: false) {
                            showComparePicker = true
                        }
                    }
                }
            }
        }
    }

    private func applyCompareRequest() {
        guard let compare = request.compareTheme else { return }
        if let data = compare.data, !data.isEmpty {
            activateCompare(name: compare.name, data: data)
        } else {
            compareErrorB = compare.failureMessage ?? "对比主题数据缺失。"
        }
        if let demo = UIDemo.simulatorCompareDemo {
            compareDivider = CompareDividerState(fraction: demo.initialFraction ?? CompareDividerState.defaultFraction)
            compareDividerDragging = demo.dragging
        }
    }

    private func activateCompare(name: String, data: Data) {
        compareActive = true
        compareThemeNameB = name
        compareErrorB = nil
        compareFallbackImage = nil
        compareDivider = CompareDividerState()
        compareDividerDragging = false
        compareMonitor.reset()
        compareLastTickAt = nil
        compareLoadingB = true
        let current = state
        compareEngine.loadTheme(data: data, title: name) { ok in
            compareLoadingB = false
            guard ok else {
                compareErrorB = compareEngine.errorMessage ?? "主题 B 加载失败"
                return
            }
            compareErrorB = nil
            compareEngine.setPlaying(current.animationPlaying)
            compareEngine.apply(current)
            compareLastTickAt = nil
        }
    }

    private func loadCompareThemeB(_ source: ThemeCompareSource) {
        compareLoadingB = true
        compareErrorB = nil
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                ThemeCompareLoader.load(source)
            }.value
            if let data = loaded.data, !data.isEmpty {
                activateCompare(name: loaded.name, data: data)
            } else {
                compareLoadingB = false
                compareErrorB = loaded.failure ?? "无法读取主题 B。"
            }
        }
    }

    private func exitCompare() {
        compareActive = false
        compareThemeNameB = nil
        compareDividerDragging = false
        compareFallbackImage = nil
        compareErrorB = nil
        compareLoadingB = false
        compareDivider = CompareDividerState()
        compareMonitor.reset()
        compareLastTickAt = nil
        engine.setPlaying(state.animationPlaying)
        engine.apply(state)
    }

    private func applyToEngines(_ newState: ThemeSimulatorState) {
        engine.apply(newState)
        guard compareActive else { return }
        if !compareMonitor.isFallbackEngaged {
            compareEngine.apply(newState)
        }
    }

    private func handleDividerDrag(fraction: Double, active: Bool) {
        var next = compareDivider
        next.setFraction(fraction)
        if next != compareDivider {
            compareDivider = next
        }
        if compareDividerDragging != active {
            compareDividerDragging = active
        }
    }

    private func tickComparePerformance() {
        guard compareActive, compareEngine.themeInfo != nil, !compareLoadingB else {
            compareLastTickAt = nil
            return
        }
        let now = Date()
        if let last = compareLastTickAt {
            let wasFallback = compareMonitor.isFallbackEngaged
            compareMonitor.recordFrameInterval(now.timeIntervalSince(last))
            if !wasFallback && compareMonitor.isFallbackEngaged {
                compareEngine.setPlaying(false)
                captureCompareBFrame()
            }
        }
        compareLastTickAt = now
        if compareMonitor.isFallbackEngaged {
            let uptime = ProcessInfo.processInfo.systemUptime
            if compareMonitor.shouldCaptureB(at: uptime) {
                captureCompareBFrame()
            }
        }
    }

    private func captureCompareBFrame() {
        guard compareActive, compareMonitor.isFallbackEngaged else { return }
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(state)
        compareEngine.captureFrame(telemetryJSON: telemetryJSON,
                                   optionsJSON: optionsJSON,
                                   frames: 1,
                                   dt: compareMonitor.latestFixedDt) { dataURL in
            guard let dataURL = dataURL,
                  let data = ThemeSimulatorScreen.decodeDataURL(dataURL),
                  let image = UIImage(data: data) else { return }
            compareFallbackImage = image
        }
    }

    private static func decodeDataURL(_ dataURL: String) -> Data? {
        guard let range = dataURL.range(of: "base64,") else { return nil }
        return Data(base64Encoded: String(dataURL[range.upperBound...]), options: .ignoreUnknownCharacters)
    }
}

/// Clip mask for side B: visible from the divider fraction to the right edge.
private struct CompareRightMask: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let clamped = min(max(fraction, 0), 1)
        let x = rect.width * CGFloat(clamped)
        return Path(CGRect(x: x, y: 0, width: rect.width - x, height: rect.height))
    }
}

// MARK: - WebView wrapper

@MainActor
final class SimulatorWebContainer: UIView {
    private let engine: ThemeSimulatorEngine

    init(engine: ThemeSimulatorEngine) {
        self.engine = engine
        super.init(frame: .zero)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            attachIfNeeded()
        } else if engine.webView.superview === self {
            engine.webView.removeFromSuperview()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil else { return }
        attachIfNeeded()
        engine.webView.frame = bounds
    }

    private func attachIfNeeded() {
        let webView = engine.webView
        if webView.superview !== self {
            webView.removeFromSuperview()
            webView.translatesAutoresizingMaskIntoConstraints = true
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(webView)
        }
    }
}

struct SimulatorWebView: UIViewRepresentable {
    let engine: ThemeSimulatorEngine

    func makeUIView(context: Context) -> SimulatorWebContainer {
        SimulatorWebContainer(engine: engine)
    }

    func updateUIView(_ uiView: SimulatorWebContainer, context: Context) {}
}

// MARK: - Small controls

struct SimulatorControlCard<Content: View>: View {
    let title: String
    let icon: String
    var tint: Color = Palette.toneA
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Layout.innerRadius + 2, style: .continuous)
                .fill(Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Layout.innerRadius + 2, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
    }
}

struct SimulatorChip: View {
    let title: String
    var icon: String? = nil
    let isOn: Bool
    var color: Color = Palette.toneA
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.caption2.weight(.semibold))
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundColor(isOn ? Palette.onFill : Palette.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .fill(isOn ? color : Palette.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
                    .stroke(isOn ? color : Palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

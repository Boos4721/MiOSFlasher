import Foundation
import WebKit
import MiOSFlasherCore

struct ThemeSimulatorRequest: Identifiable, Equatable {
    let id = UUID()
    let themeName: String
    let data: Data?
    let failureMessage: String?
    let autoPlayTour: Bool
    /// F6: telemetry replay recording driving this simulator session (nil = manual / tour).
    let replayRecording: TelemetryRecording?
    /// W1: live co-pilot mode (landscape, park-demo watermark, live BLE telemetry).
    let liveCoPilot: Bool
    /// Optional theme file URL for GPS/health check helpers.
    let themeFileURL: URL?
    /// N2: compare mode theme B payload (nil = single-theme simulator).
    let compareTheme: ThemeComparePayload?

    init(themeName: String,
         data: Data?,
         failureMessage: String?,
         autoPlayTour: Bool = false,
         replayRecording: TelemetryRecording? = nil,
         liveCoPilot: Bool = false,
         themeFileURL: URL? = nil,
         compareTheme: ThemeComparePayload? = nil) {
        self.themeName = themeName
        self.data = data
        self.failureMessage = failureMessage
        self.autoPlayTour = autoPlayTour
        self.replayRecording = replayRecording
        self.liveCoPilot = liveCoPilot
        self.themeFileURL = themeFileURL
        self.compareTheme = compareTheme
    }
}

struct SimulatorThemeInfo: Equatable {
    let title: String
    let slug: String
    let size: Int
    let flags: UInt32
    let programs: Set<Int>
    /// Modal program IDs in the theme's own dock order (probed from package).
    let dockPrograms: [Int]
    /// Chinese dock labels probed from the theme package (program -> label).
    let dockLabels: [Int: String]

    init(title: String,
         slug: String,
         size: Int,
         flags: UInt32,
         programs: Set<Int> = [],
         dockPrograms: [Int] = [],
         dockLabels: [Int: String] = [:]) {
        self.title = title
        self.slug = slug
        self.size = size
        self.flags = flags
        self.programs = programs
        self.dockPrograms = dockPrograms
        self.dockLabels = dockLabels
    }

    /// True when the theme provides `program` (or when the program list is
    /// unavailable and we cannot rule it out).
    func hasProgram(_ program: Int) -> Bool {
        programs.isEmpty || programs.contains(program)
    }

    /// Probed dock layout (home first, only pages the theme actually has).
    var dockLayout: ThemeSimulatorDockProbeResult {
        ThemeSimulatorDockProbe.probe(programs: programs,
                                      flags: flags,
                                      probedOrder: dockPrograms,
                                      labels: dockLabels)
    }

    var dockEntries: [ThemeSimulatorDockEntry] { dockLayout.entries }

    /// FLAG_HAS_BOOT(1) 且提供 PROG_BOOT(0) 时才自动播放开机动画。
    var supportsBoot: Bool {
        (flags & 1) != 0 && hasProgram(0)
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Offline WKWebView host for the bundled NTM bytecode VM (simulator.html + vm.js).
@MainActor
final class ThemeSimulatorEngine: NSObject, ObservableObject {
    static let canvasWidth: CGFloat = 854
    static let canvasHeight: CGFloat = 480

    @Published private(set) var isReady = false
    @Published private(set) var isLoading = false
    /// 每次 VM 完成开机动画（2.80s 自动交接或跳过）递增。
    @Published private(set) var bootCompleteCount = 0
    @Published private(set) var themeInfo: SimulatorThemeInfo?
    @Published var errorMessage: String?

    let webView: WKWebView

    private let htmlURL: URL?
    private let readAccessURL: URL?
    private var pendingThemeData: Data?
    private var pendingThemeCompletion: ((Bool) -> Void)?
    private var currentThemeData: Data?
    private var currentThemeTitle: String?
    private var pendingState: ThemeSimulatorState?
    private var lastApplyTime: TimeInterval = 0
    private var throttleTask: Task<Void, Never>?
    private var isPlaying = true
    private var didSetExternalError = false

    private static let throttleInterval: TimeInterval = 0.05

    override init() {
        let url = ThemeSimulatorEngine.bundledHTMLURL()
        self.htmlURL = url
        self.readAccessURL = url?.deletingLastPathComponent()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let controller = configuration.userContentController
        let errorTrap = WKUserScript(source: ThemeSimulatorEngine.errorTrapScript,
                                     injectionTime: .atDocumentStart,
                                     forMainFrameOnly: true)
        controller.addUserScript(errorTrap)
        if let catalog = ThemeSimulatorSettingsCatalog.rawJSONString() {
            let script = "window.__NTM_SETTINGS_CATALOG__ = JSON.parse(\(ThemeSimulatorBridge.jsStringLiteral(catalog)));"
            controller.addUserScript(WKUserScript(source: script,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
        }

        let webView = WKWebView(frame: CGRect(x: 0, y: 0,
                                              width: ThemeSimulatorEngine.canvasWidth,
                                              height: ThemeSimulatorEngine.canvasHeight),
                                configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.maximumZoomScale = 1
        webView.scrollView.minimumZoomScale = 1
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.webView = webView

        super.init()
        controller.add(WeakScriptMessageHandler(self), name: "simulator")
        webView.navigationDelegate = self

        if let url = url {
            isLoading = true
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            errorMessage = "内置模拟器资源缺失（simulator.html / vm.js），请重新安装应用。"
            webView.loadHTMLString(ThemeSimulatorEngine.missingResourceHTML, baseURL: nil)
        }
    }

    static func bundledHTMLURL() -> URL? {
        Bundle.main.url(forResource: "simulator", withExtension: "html", subdirectory: "Simulator")
            ?? Bundle.main.url(forResource: "simulator", withExtension: "html")
    }

    static func bundledScriptURL() -> URL? {
        Bundle.main.url(forResource: "vm", withExtension: "js", subdirectory: "Simulator")
            ?? Bundle.main.url(forResource: "vm", withExtension: "js")
    }

    func loadTheme(data: Data, title: String, completion: ((Bool) -> Void)? = nil) {
        didSetExternalError = false
        currentThemeData = data
        currentThemeTitle = title
        guard isReady else {
            pendingThemeCompletion?(false)
            pendingThemeData = data
            pendingThemeCompletion = completion
            isLoading = true
            return
        }
        performLoadTheme(data: data, completion: completion)
    }

    func setExternalError(_ message: String) {
        didSetExternalError = true
        isLoading = false
        errorMessage = message
    }

    func retry() {
        didSetExternalError = false
        errorMessage = nil
        isReady = false
        throttleTask?.cancel()
        throttleTask = nil
        pendingThemeData = currentThemeData
        pendingThemeCompletion = nil
        guard let url = htmlURL else {
            errorMessage = "内置模拟器资源缺失（simulator.html / vm.js），请重新安装应用。"
            return
        }
        isLoading = true
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func apply(_ state: ThemeSimulatorState) {
        pendingState = state
        guard isReady else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastApplyTime
        if elapsed >= ThemeSimulatorEngine.throttleInterval {
            pushStateNow()
        } else if throttleTask == nil {
            let delay = ThemeSimulatorEngine.throttleInterval - elapsed
            throttleTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.throttleTask = nil
                self.pushStateNow()
            }
        }
    }

    func captureTimings(completion: @escaping (String?) -> Void) {
        guard isReady else { completion(nil); return }
        webView.evaluateJavaScript("NTMSim.captureTimings()") { result, _ in
            completion(result as? String)
        }
    }

    func liveSnapshot(completion: @escaping (String?) -> Void) {
        guard isReady else { completion(nil); return }
        webView.evaluateJavaScript("NTMSim.snapshotDataURL()") { result, _ in
            completion(result as? String)
        }
    }

    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        guard isReady else { return }
        evaluate("NTMSim.setPlaying(\(playing ? "true" : "false"))", label: "切换动画")
    }

    func captureFrame(telemetryJSON: String,
                      optionsJSON: String,
                      frames: Int = ThemeSimulatorBridge.defaultWarmupFrames,
                      dt: Double = ThemeSimulatorBridge.defaultFrameInterval,
                      completion: @escaping (String?) -> Void) {
        guard isReady else {
            completion(nil)
            return
        }
        let script = ThemeSimulatorBridge.captureScript(telemetryJSON: telemetryJSON,
                                                        optionsJSON: optionsJSON,
                                                        frames: frames,
                                                        dt: dt)
        webView.evaluateJavaScript(script) { [weak self] result, error in
            Task { @MainActor in
                if let error = error {
                    self?.errorMessage = "帧捕获失败: \(error.localizedDescription)"
                    completion(nil)
                    return
                }
                guard let dataURL = result as? String, !dataURL.isEmpty else {
                    completion(nil)
                    return
                }
                completion(dataURL)
            }
        }
    }

    /// 批量帧捕获（build41）：一次 JS 往返渲染多帧，返回每帧原始 RGBA 像素
    /// 的 base64；元素为 nil 表示该帧与上一帧像素相同（复用）。整体失败返回 nil。
    func captureSessionBatch(telemetryJSONs: [String],
                             optionsJSONs: [String],
                             dt: Double = ThemeSimulatorBridge.defaultFrameInterval,
                             completion: @escaping ([String?]?) -> Void) {
        guard isReady, !telemetryJSONs.isEmpty, telemetryJSONs.count == optionsJSONs.count else {
            completion(nil)
            return
        }
        let script = ThemeSimulatorBridge.captureSessionBatchScript(telemetryJSONs: telemetryJSONs,
                                                                    optionsJSONs: optionsJSONs,
                                                                    dt: dt)
        webView.evaluateJavaScript(script) { [weak self] result, error in
            Task { @MainActor in
                if let error = error {
                    self?.errorMessage = "批量帧捕获失败: \(error.localizedDescription)"
                    completion(nil)
                    return
                }
                guard let text = result as? String, !text.isEmpty else {
                    completion(nil)
                    return
                }
                let lines = text.components(separatedBy: "\n")
                guard lines.count == telemetryJSONs.count else {
                    completion(nil)
                    return
                }
                completion(lines.map { $0.isEmpty ? nil : $0 })
            }
        }
    }

    func skipBootNow() {
        guard isReady else { return }
        evaluate("NTMSim.skipBoot()", label: "跳过开机动画")
    }

    /// 有状态帧捕获会话（保留同一 VM 的 state bank / 开机计时等），用于演示导出与调试序列。
    func resetCaptureSession(completion: @escaping (Bool) -> Void) {
        guard isReady else {
            completion(false)
            return
        }
        let script = ThemeSimulatorBridge.captureSessionResetScript()
        webView.evaluateJavaScript(script) { result, error in
            Task { @MainActor in
                if let error = error {
                    self.errorMessage = "帧捕获会话重置失败: \(error.localizedDescription)"
                    completion(false)
                    return
                }
                completion((result as? String) == "ok")
            }
        }
    }

    func captureSessionStep(telemetryJSON: String,
                            optionsJSON: String,
                            frames: Int = 1,
                            dt: Double = ThemeSimulatorBridge.defaultFrameInterval,
                            completion: @escaping (String?) -> Void) {
        guard isReady else {
            completion(nil)
            return
        }
        let script = ThemeSimulatorBridge.captureSessionStepScript(telemetryJSON: telemetryJSON,
                                                                   optionsJSON: optionsJSON,
                                                                   frames: frames,
                                                                   dt: dt)
        webView.evaluateJavaScript(script) { [weak self] result, error in
            Task { @MainActor in
                if let error = error {
                    self?.errorMessage = "帧捕获失败: \(error.localizedDescription)"
                    completion(nil)
                    return
                }
                guard let dataURL = result as? String, !dataURL.isEmpty else {
                    completion(nil)
                    return
                }
                completion(dataURL)
            }
        }
    }

    private func performLoadTheme(data: Data, completion: ((Bool) -> Void)?) {
        guard !data.isEmpty else {
            isLoading = false
            errorMessage = "主题数据为空，无法预览。"
            completion?(false)
            return
        }
        guard let script = ThemeSimulatorBridge.loadThemeScript(base64: data.base64EncodedString()) else {
            isLoading = false
            errorMessage = "主题数据编码失败，无法预览。"
            completion?(false)
            return
        }
        errorMessage = nil
        isLoading = true
        webView.evaluateJavaScript(script) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let error = error {
                    self.isLoading = false
                    self.errorMessage = "模拟器脚本执行失败: \(error.localizedDescription)"
                    completion?(false)
                    return
                }
                let parsed = ThemeSimulatorEngine.parseLoadResult(result as? String)
                if parsed.ok {
                    self.isLoading = false
                    self.errorMessage = nil
                    if let info = parsed.info {
                        self.themeInfo = info
                    }
                    if self.isReady {
                        self.evaluate("NTMSim.setPlaying(\(self.isPlaying ? "true" : "false"))", label: "切换动画")
                        self.pushStateNow()
                    }
                    completion?(true)
                } else {
                    self.isLoading = false
                    self.errorMessage = "无法解析主题包：\(parsed.error ?? "未知错误")"
                    completion?(false)
                }
            }
        }
    }

    private static func parseLoadResult(_ text: String?) -> (ok: Bool, info: SimulatorThemeInfo?, error: String?) {
        guard let text = text, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, nil, "模拟器未返回结果")
        }
        let ok = (object["ok"] as? Bool) ?? (object["ok"] as? NSNumber)?.boolValue ?? false
        if ok {
            let title = object["title"] as? String ?? ""
            let slug = object["slug"] as? String ?? ""
            let size = (object["size"] as? NSNumber)?.intValue ?? 0
            let flagsNumber = object["flags"] as? NSNumber
            let flags = UInt32(truncatingIfNeeded: flagsNumber?.uint64Value ?? 0)
            let programs = parsePrograms(object["programs"])
            let dock = parseDock(object["dock"])
            return (true, SimulatorThemeInfo(title: title,
                                             slug: slug,
                                             size: size,
                                             flags: flags,
                                             programs: programs,
                                             dockPrograms: dock.programs,
                                             dockLabels: dock.labels), nil)
        }
        return (false, nil, object["error"] as? String ?? "主题包无效")
    }

    private static func parsePrograms(_ value: Any?) -> Set<Int> {
        guard let array = value as? [Any] else { return [] }
        return Set(array.compactMap { ($0 as? NSNumber)?.intValue })
    }

    private static func parseDock(_ value: Any?) -> (programs: [Int], labels: [Int: String]) {
        guard let array = value as? [[String: Any]] else { return ([], [:]) }
        var programs: [Int] = []
        var labels: [Int: String] = [:]
        for item in array {
            guard let program = (item["program"] as? NSNumber)?.intValue else { continue }
            programs.append(program)
            if let label = item["label"] as? String, !label.isEmpty {
                labels[program] = label
            }
        }
        return (programs, labels)
    }

    private func pushStateNow() {
        throttleTask?.cancel()
        throttleTask = nil
        guard isReady, !didSetExternalError, let state = pendingState else { return }
        lastApplyTime = ProcessInfo.processInfo.systemUptime
        let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(state)
        let script = ThemeSimulatorBridge.applyStateScript(telemetryJSON: telemetryJSON,
                                                           optionsJSON: optionsJSON)
        evaluate(script, label: "更新状态")
    }

    private func evaluate(_ script: String, label: String) {
        webView.evaluateJavaScript(script) { [weak self] _, error in
            guard let error = error else { return }
            Task { @MainActor in
                self?.errorMessage = "模拟器\(label)失败: \(error.localizedDescription)"
            }
        }
    }

    private func handleMessage(_ body: Any) {
        guard let payload = body as? [String: Any], let type = payload["type"] as? String else { return }
        switch type {
        case "ready":
            isReady = true
            if let data = pendingThemeData {
                let completion = pendingThemeCompletion
                pendingThemeData = nil
                pendingThemeCompletion = nil
                performLoadTheme(data: data, completion: completion)
            } else {
                isLoading = false
            }
        case "bootComplete":
            bootCompleteCount += 1
        case "loaded":
            isLoading = false
            if errorMessage != nil && !didSetExternalError { errorMessage = nil }
            let title = payload["title"] as? String ?? ""
            let slug = payload["slug"] as? String ?? ""
            let size = (payload["size"] as? NSNumber)?.intValue ?? 0
            let flags = UInt32(truncatingIfNeeded: (payload["flags"] as? NSNumber)?.uint64Value ?? 0)
            let programs = ThemeSimulatorEngine.parsePrograms(payload["programs"])
            let dock = ThemeSimulatorEngine.parseDock(payload["dock"])
            themeInfo = SimulatorThemeInfo(title: title,
                                           slug: slug,
                                           size: size,
                                           flags: flags,
                                           programs: programs,
                                           dockPrograms: dock.programs,
                                           dockLabels: dock.labels)
        case "error", "jsexception":
            isLoading = false
            let message = payload["message"] as? String ?? "未知错误"
            errorMessage = type == "jsexception" ? "模拟器脚本错误: \(message)" : message
        default:
            break
        }
    }

    private static let errorTrapScript = """
    window.addEventListener('error', function (e) {
      try {
        var msg = (e && (e.message || (e.error && e.error.message))) || '未知脚本错误';
        window.webkit.messageHandlers.simulator.postMessage({ type: 'jsexception', message: String(msg) });
      } catch (err) {}
    }, true);
    window.addEventListener('unhandledrejection', function (e) {
      try {
        window.webkit.messageHandlers.simulator.postMessage({ type: 'jsexception', message: '未处理的异步错误: ' + String(e && e.reason) });
      } catch (err) {}
    });
    """

    private static let missingResourceHTML = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <style>html,body{margin:0;height:100%;background:#000;color:#ffb4a8;font:600 16px -apple-system,"PingFang SC",sans-serif;display:flex;align-items:center;justify-content:center;text-align:center;padding:24px;box-sizing:border-box}</style>
    </head><body>内置模拟器资源缺失（simulator.html / vm.js）</body></html>
    """
}

extension ThemeSimulatorEngine: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        Task { @MainActor [weak self] in
            self?.handleMessage(body)
        }
    }
}

extension ThemeSimulatorEngine: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, url.isFileURL,
              let root = readAccessURL?.standardizedFileURL.path else {
            decisionHandler(.cancel)
            return
        }
        let path = url.standardizedFileURL.path
        if path == root || path.hasPrefix(root + "/") {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        errorMessage = "模拟器页面加载失败: \(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        errorMessage = "模拟器页面加载失败: \(error.localizedDescription)"
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        isLoading = true
        pendingThemeData = currentThemeData
        pendingThemeCompletion = nil
        errorMessage = "模拟器渲染进程已终止，正在重新载入…"
        guard let url = htmlURL else { return }
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }
}

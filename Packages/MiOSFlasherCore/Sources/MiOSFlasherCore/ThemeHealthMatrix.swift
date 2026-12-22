import Foundation

/// F5 主题体检矩阵：共享向量（`App/Resources/Simulator/health_matrix.json`）与
/// 帧统计判定逻辑。所有判定都是警告（warning），永不阻止导入/刷写/启用。
public struct HealthMatrixVector: Equatable, Sendable, Codable {
    public enum Group: String, Equatable, Sendable, Codable {
        case battery
        case speed
        case gear
        case weather
        case dayNight
        case signal
        case charging
        case call
        case contact
        case dock
    }

    public let id: String
    public let group: Group
    public let title: String
    public let battery: Double?
    public let speed: Double?
    public let gear: String?
    public let weatherType: Int?
    public let weatherValid: Bool?
    public let weatherFlag: Int?
    public let turnLeft: Bool?
    public let turnRight: Bool?
    public let hazard: Bool?
    public let beamOn: Bool?
    public let absOn: Bool?
    public let lowBattery: Bool?
    public let charging: Bool?
    public let callState: Int?
    public let callElapsed: Double?
    public let callContact: String?
    public let dockPage: String?
    /// Expected VMOB program when the dock page maps to a modal page (nil = cockpit).
    public let expectedModalProgram: Int?
    public let frames: Int

    public init(id: String,
                group: Group,
                title: String,
                battery: Double? = nil,
                speed: Double? = nil,
                gear: String? = nil,
                weatherType: Int? = nil,
                weatherValid: Bool? = nil,
                weatherFlag: Int? = nil,
                turnLeft: Bool? = nil,
                turnRight: Bool? = nil,
                hazard: Bool? = nil,
                beamOn: Bool? = nil,
                absOn: Bool? = nil,
                lowBattery: Bool? = nil,
                charging: Bool? = nil,
                callState: Int? = nil,
                callElapsed: Double? = nil,
                callContact: String? = nil,
                dockPage: String? = nil,
                expectedModalProgram: Int? = nil,
                frames: Int = 6) {
        self.id = id
        self.group = group
        self.title = title
        self.battery = battery
        self.speed = speed
        self.gear = gear
        self.weatherType = weatherType
        self.weatherValid = weatherValid
        self.weatherFlag = weatherFlag
        self.turnLeft = turnLeft
        self.turnRight = turnRight
        self.hazard = hazard
        self.beamOn = beamOn
        self.absOn = absOn
        self.lowBattery = lowBattery
        self.charging = charging
        self.callState = callState
        self.callElapsed = callElapsed
        self.callContact = callContact
        self.dockPage = dockPage
        self.expectedModalProgram = expectedModalProgram
        self.frames = frames
    }

    public var gearValue: ThemeSimulatorGear {
        switch (gear ?? "D").uppercased() {
        case "P": return .p
        case "R": return .r
        case "H": return .h
        case "A": return .a
        case "E": return .e
        case "C": return .c
        case "F": return .f
        case "D": return .d
        case "S": return .s
        case "X1": return .x1
        case "X2": return .x2
        case "N": return .a // 固件 ABI 无 N；旧向量按空挡 A 处理
        default: return .d
        }
    }

    public var dockPageValue: ThemeSimulatorDockPage {
        ThemeSimulatorDockPage(rawValue: dockPage ?? "home") ?? .home
    }

    /// Build the simulator state rendered for this vector.
    public func simulatorState() -> ThemeSimulatorState {
        var state = ThemeSimulatorState.cockpitDefault
        if let battery = battery { state.batteryPercent = battery }
        if let speed = speed { state.speedKmh = speed }
        if gear != nil { state.gear = gearValue }
        if let weatherType = weatherType {
            state.weatherType = weatherType
            if weatherType < 0 || weatherType > 17 { state.weatherType = weatherType }
        }
        if let weatherValid = weatherValid { state.weatherValid = weatherValid }
        if let weatherFlag = weatherFlag { state.weatherFlag = weatherFlag }
        if let turnLeft = turnLeft { state.turnLeft = turnLeft }
        if let turnRight = turnRight { state.turnRight = turnRight }
        if let hazard = hazard { state.hazard = hazard }
        if let beamOn = beamOn { state.beamOn = beamOn }
        if let charging = charging { state.charging = charging }
        if let callState = callState {
            state.callState = callState
            state.incomingCall = callState != 0
            if callState != 0 && state.callContact.isEmpty {
                state.callContact = callContact ?? PreviewTour.callContact
            }
        }
        if let callElapsed = callElapsed { state.callElapsedSeconds = callElapsed }
        if let callContact = callContact { state.callContact = callContact }
        if let dockPage = dockPage {
            let page = ThemeSimulatorDockPage(rawValue: dockPage) ?? .home
            state.dockPage = page
            state.naviMode = (page == .navigation)
            if page == .phone && state.callContact.isEmpty {
                state.callContact = PreviewTour.callContact
            }
        }
        _ = lowBattery
        _ = absOn
        return state
    }
}

public enum HealthMatrixCatalog {
    /// Shared with the Python sweep tools so both sides test identical vectors.
    public static let resourceName = "health_matrix"

    public static func decode(_ data: Data) throws -> [HealthMatrixVector] {
        try JSONDecoder().decode(HealthMatrixVectorList.self, from: data).vectors
    }

    private struct HealthMatrixVectorList: Codable {
        let schema: Int
        let vectors: [HealthMatrixVector]
    }

    /// 与模拟器设置面板共用的固件 `SET_DEFS`（`App/Resources/Simulator/settings_defs.json`）。
    public static func loadSettingsCatalog() -> ThemeSimulatorSettingsCatalogData? {
        guard let url = ThemeSimulatorSettingsCatalog.resourceURL(),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? ThemeSimulatorSettingsCatalog.decode(data)
    }

    public static func loadBundled() -> [HealthMatrixVector] {
        let candidates = [
            Bundle.main.url(forResource: resourceName, withExtension: "json", subdirectory: "Simulator"),
            Bundle.main.url(forResource: resourceName, withExtension: "json"),
        ].compactMap { $0 }
        for url in candidates {
            if let data = try? Data(contentsOf: url), let vectors = try? decode(data) {
                return vectors
            }
        }
        return []
    }
}

/// Frame statistics extracted from a captured PNG (decoded RGBA pixel buffer).
public struct HealthFrameStats: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Mean absolute deviation of luminance across a sample grid, 0...255.
    public let luminanceMad: Double
    /// Fraction of distinct colors among sampled pixels, 0...1.
    public let distinctColorRatio: Double
    /// Mean luminance, 0...255.
    public let meanLuminance: Double
    /// Whether the frame could be decoded at all.
    public let decodable: Bool

    public init(width: Int,
                height: Int,
                luminanceMad: Double,
                distinctColorRatio: Double,
                meanLuminance: Double,
                decodable: Bool = true) {
        self.width = width
        self.height = height
        self.luminanceMad = luminanceMad
        self.distinctColorRatio = distinctColorRatio
        self.meanLuminance = meanLuminance
        self.decodable = decodable
    }

    public static let undecodable = HealthFrameStats(width: 0, height: 0, luminanceMad: 0,
                                                     distinctColorRatio: 0, meanLuminance: 0,
                                                     decodable: false)
}

public enum HealthCheckIssue: String, Equatable, Sendable {
    case jsError
    case blankFrame
    case missingModal
    case frameTimeOutlier
    case frameCaptureFailed

    public var title: String {
        switch self {
        case .jsError: return "VM 脚本错误"
        case .blankFrame: return "画面接近空白"
        case .missingModal: return "底栏页面缺少模态程序"
        case .frameTimeOutlier: return "帧耗时异常"
        case .frameCaptureFailed: return "帧捕获失败"
        }
    }

    public var isWarningOnly: Bool { true }
}

public struct HealthCheckFinding: Identifiable, Equatable, Sendable {
    public let vectorID: String
    public let vectorTitle: String
    public let issue: HealthCheckIssue
    public let detail: String
    public let frameDataURL: String?
    public let durationMs: Double?

    public init(vectorID: String,
                vectorTitle: String,
                issue: HealthCheckIssue,
                detail: String,
                frameDataURL: String? = nil,
                durationMs: Double? = nil) {
        self.vectorID = vectorID
        self.vectorTitle = vectorTitle
        self.issue = issue
        self.detail = detail
        self.frameDataURL = frameDataURL
        self.durationMs = durationMs
    }

    public var id: String { "\(vectorID)|\(issue.rawValue)|\(detail)" }
}

public struct HealthCheckThresholds: Equatable, Sendable {
    public let blankLuminanceMad: Double
    public let blankDistinctColorRatio: Double
    public let frameTimeOutlierMs: Double

    public init(blankLuminanceMad: Double = 1.0,
                blankDistinctColorRatio: Double = 0.02,
                frameTimeOutlierMs: Double = 400) {
        self.blankLuminanceMad = blankLuminanceMad
        self.blankDistinctColorRatio = blankDistinctColorRatio
        self.frameTimeOutlierMs = frameTimeOutlierMs
    }
}

public struct HealthCheckReport: Equatable, Sendable {
    public let total: Int
    public let passed: Int
    public let findings: [HealthCheckFinding]
    public let durationMs: Double

    public init(total: Int, passed: Int, findings: [HealthCheckFinding], durationMs: Double) {
        self.total = total
        self.passed = passed
        self.findings = findings
        self.durationMs = durationMs
    }

    public var issueCount: Int { findings.count }
    public var hasIssues: Bool { !findings.isEmpty }
    public var isClean: Bool { findings.isEmpty }

    public var failedVectorIDs: Set<String> {
        Set(findings.map(\.vectorID))
    }

    public var issueGroups: [String: [HealthCheckFinding]] {
        Dictionary(grouping: findings, by: \.vectorID)
    }

    public var summaryText: String {
        "共 \(total) 项 · 通过 \(passed) 项 · 警告 \(findings.count) 项（仅为启发式警告，不会阻止导入/刷写）"
    }
}

/// One vector's raw run result fed into the evaluator.
public struct HealthVectorResult: Equatable, Sendable {
    public let vector: HealthMatrixVector
    public let stats: HealthFrameStats?
    public let frameDataURL: String?
    /// VM JS error text reported while rendering this vector (nil = clean).
    public let errorMessage: String?
    /// Whether the loaded theme provides the modal program this vector requires
    /// (nil = not applicable / check skipped).
    public let hasRequiredProgram: Bool?
    public let durationMs: Double

    public init(vector: HealthMatrixVector,
                stats: HealthFrameStats?,
                frameDataURL: String?,
                errorMessage: String?,
                hasRequiredProgram: Bool? = nil,
                durationMs: Double) {
        self.vector = vector
        self.stats = stats
        self.frameDataURL = frameDataURL
        self.errorMessage = errorMessage
        self.hasRequiredProgram = hasRequiredProgram
        self.durationMs = durationMs
    }
}

/// Pure evaluation logic: raw vector results -> report with findings.
public enum HealthMatrixEvaluator {
    public static func evaluate(results: [HealthVectorResult],
                                thresholds: HealthCheckThresholds = HealthCheckThresholds()) -> HealthCheckReport {
        var findings: [HealthCheckFinding] = []
        var passed = 0
        for result in results {
            let vector = result.vector
            var vectorFindings: [HealthCheckFinding] = []

            if let error = result.errorMessage, !error.isEmpty {
                vectorFindings.append(HealthCheckFinding(vectorID: vector.id,
                                                         vectorTitle: vector.title,
                                                         issue: .jsError,
                                                         detail: error,
                                                         frameDataURL: result.frameDataURL,
                                                         durationMs: result.durationMs))
            }
            if vector.expectedModalProgram != nil, result.hasRequiredProgram == false {
                let program = vector.expectedModalProgram.map(String.init) ?? "?"
                vectorFindings.append(HealthCheckFinding(vectorID: vector.id,
                                                         vectorTitle: vector.title,
                                                         issue: .missingModal,
                                                         detail: "该主题缺少 PROG \(program)，底栏页面无法显示（模拟器会回退到驾驶舱）。",
                                                         frameDataURL: result.frameDataURL,
                                                         durationMs: result.durationMs))
            }
            if let stats = result.stats {
                if !stats.decodable {
                    vectorFindings.append(HealthCheckFinding(vectorID: vector.id,
                                                             vectorTitle: vector.title,
                                                             issue: .frameCaptureFailed,
                                                             detail: "无法解码捕获的 PNG 帧。",
                                                             frameDataURL: result.frameDataURL,
                                                             durationMs: result.durationMs))
                } else if stats.luminanceMad < thresholds.blankLuminanceMad
                            && stats.distinctColorRatio < thresholds.blankDistinctColorRatio {
                    vectorFindings.append(HealthCheckFinding(vectorID: vector.id,
                                                             vectorTitle: vector.title,
                                                             issue: .blankFrame,
                                                             detail: String(format: "画面接近纯色（亮度偏差 %.2f / 颜色占比 %.1f%%）",
                                                                            stats.luminanceMad,
                                                                            stats.distinctColorRatio * 100),
                                                             frameDataURL: result.frameDataURL,
                                                             durationMs: result.durationMs))
                }
            } else if result.errorMessage == nil {
                vectorFindings.append(HealthCheckFinding(vectorID: vector.id,
                                                         vectorTitle: vector.title,
                                                         issue: .frameCaptureFailed,
                                                         detail: "未返回帧数据。",
                                                         frameDataURL: result.frameDataURL,
                                                         durationMs: result.durationMs))
            }
            if result.durationMs > thresholds.frameTimeOutlierMs {
                vectorFindings.append(HealthCheckFinding(vectorID: vector.id,
                                                         vectorTitle: vector.title,
                                                         issue: .frameTimeOutlier,
                                                         detail: String(format: "渲染耗时 %.0f ms，超过阈值 %.0f ms（仅警告，可能是低端设备或复杂特效）。",
                                                                        result.durationMs,
                                                                        thresholds.frameTimeOutlierMs),
                                                         frameDataURL: result.frameDataURL,
                                                         durationMs: result.durationMs))
            }
            if vectorFindings.isEmpty {
                passed += 1
            } else {
                findings.append(contentsOf: vectorFindings)
            }
        }
        let totalDuration = results.reduce(0) { $0 + $1.durationMs }
        return HealthCheckReport(total: results.count,
                                 passed: passed,
                                 findings: findings,
                                 durationMs: totalDuration)
    }

    /// Compute frame statistics from raw RGBA8 pixel bytes (called after decoding).
    public static func statsFromRGBA(_ pixels: [UInt8],
                                     width: Int,
                                     height: Int,
                                     sampleStep: Int = 4) -> HealthFrameStats {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else {
            return .undecodable
        }
        let step = Swift.max(1, sampleStep)
        var lums: [Double] = []
        var colors: Set<UInt32> = []
        var totalLum = 0.0
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let o = (y * width + x) * 4
                let r = Double(pixels[o])
                let g = Double(pixels[o + 1])
                let b = Double(pixels[o + 2])
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                lums.append(lum)
                totalLum += lum
                let key = (UInt32(pixels[o]) << 16) | (UInt32(pixels[o + 1]) << 8) | UInt32(pixels[o + 2])
                colors.insert(key)
                x += step
            }
            y += step
        }
        guard !lums.isEmpty else { return .undecodable }
        let mean = totalLum / Double(lums.count)
        let mad = lums.reduce(0.0) { $0 + abs($1 - mean) } / Double(lums.count)
        return HealthFrameStats(width: width,
                                height: height,
                                luminanceMad: mad,
                                distinctColorRatio: Double(colors.count) / Double(lums.count),
                                meanLuminance: mean,
                                decodable: true)
    }
}

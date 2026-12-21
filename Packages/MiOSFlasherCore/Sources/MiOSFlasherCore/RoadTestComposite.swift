import Foundation
import CoreGraphics
import CoreMedia

/// 路测视频合成（build35）：纯逻辑层 —— 画布布局、帧时序、相机跟随/重定位判定、叠加条格式化。
///
/// 画布 1280×720：左侧 426×720 为地图面板（轨迹折线 + 起点/终点 + 移动标记），
/// 右侧 854×480 为原生仪表画面（垂直居中，上下为深色留边），
/// 底部留边 854×120 为叠加条（速度 / 档位 / 已用时间）。
public struct RoadTestCompositeLayout: Equatable, Sendable {
    public static let canvasWidth: CGFloat = 1280
    public static let canvasHeight: CGFloat = 720
    public static let mapWidth: CGFloat = 426
    public static let dashboardWidth: CGFloat = 854
    public static let dashboardHeight: CGFloat = 480
    public static let overlayStripHeight: CGFloat = 120

    public let canvas: CGRect
    /// 左侧地图面板 (0, 0, 426, 720)。
    public let mapPanel: CGRect
    /// 右侧整列 (426, 0, 854, 720) —— 仪表居中、叠加条在底部。
    public let rightColumn: CGRect
    /// 原生仪表画面 (426, 120, 854, 480)，垂直居中。
    public let dashboardRect: CGRect
    /// 叠加条 (426, 600, 854, 120)，位于底部留边。
    public let overlayStrip: CGRect
    /// 顶部留边 (426, 0, 854, 120)。
    public let topLetterbox: CGRect

    public init() {
        let dashY = (Self.canvasHeight - Self.dashboardHeight) / 2
        self.canvas = CGRect(x: 0, y: 0, width: Self.canvasWidth, height: Self.canvasHeight)
        self.mapPanel = CGRect(x: 0, y: 0, width: Self.mapWidth, height: Self.canvasHeight)
        self.rightColumn = CGRect(x: Self.mapWidth, y: 0, width: Self.dashboardWidth, height: Self.canvasHeight)
        self.dashboardRect = CGRect(x: Self.mapWidth, y: dashY, width: Self.dashboardWidth, height: Self.dashboardHeight)
        self.overlayStrip = CGRect(x: Self.mapWidth,
                                   y: dashY + Self.dashboardHeight,
                                   width: Self.dashboardWidth,
                                   height: Self.overlayStripHeight)
        self.topLetterbox = CGRect(x: Self.mapWidth, y: 0, width: Self.dashboardWidth, height: dashY)
    }
}

// MARK: - Map camera & follow logic

/// 地图相机：中心坐标 + 固定跨度（跟随过程中跨度不变）。
public struct RoadTestMapCamera: Equatable, Sendable {
    public let centerLatitude: Double
    public let centerLongitude: Double
    public let latitudeDelta: Double
    public let longitudeDelta: Double

    public init(centerLatitude: Double,
                centerLongitude: Double,
                latitudeDelta: Double,
                longitudeDelta: Double) {
        self.centerLatitude = centerLatitude
        self.centerLongitude = centerLongitude
        self.latitudeDelta = latitudeDelta
        self.longitudeDelta = longitudeDelta
    }

    /// 缓存键：相机中心量化到 5 位小数 + 跨度，用于分段快照缓存。
    public var cacheKey: String {
        String(format: "%.5f,%.5f,%.6f,%.6f",
               centerLatitude, centerLongitude, latitudeDelta, longitudeDelta)
    }
}

public enum RoadTestMapFollow {
    /// 标记进入距边缘该比例（整幅跨度的比例）的区域时触发重定位。
    public static let edgeMarginFraction: Double = 0.25
    /// 最小纬度跨度（约 100 m），避免轨迹过短导致地图过度放大。
    public static let minimumLatitudeDelta: Double = 0.0009

    /// 依据轨迹范围与地图面板纵横比（426×720）计算固定跨度。
    public static func fixedSpan(for track: TelemetryGPSTrack) -> (latitudeDelta: Double, longitudeDelta: Double)? {
        let points = track.routePolyline
        guard let first = points.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for p in points {
            minLat = min(minLat, p.latitude)
            maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude)
            maxLon = max(maxLon, p.longitude)
        }
        let centerLat = (minLat + maxLat) / 2
        let lonScale = max(0.2, cos(centerLat * .pi / 180))
        let rangeLat = max(0, maxLat - minLat)
        let rangeLon = max(0, maxLon - minLon)
        let paddedLat = max(rangeLat * 1.4, minimumLatitudeDelta)
        let paddedLon = max(rangeLon * 1.4, minimumLatitudeDelta)
        let aspect = Double(RoadTestCompositeLayout.mapWidth / RoadTestCompositeLayout.canvasHeight)
        // 面板等比例：lonDelta * lonScale / latDelta = width / height。
        let latFromLon = paddedLon * lonScale / aspect
        let latitudeDelta = max(paddedLat, latFromLon)
        let longitudeDelta = latitudeDelta * aspect / lonScale
        return (latitudeDelta, longitudeDelta)
    }

    /// 初始相机：固定跨度，中心位于轨迹起点（随后跟随标记，靠近边缘时重定位）。
    public static func initialCamera(for track: TelemetryGPSTrack) -> RoadTestMapCamera? {
        guard let first = track.routePolyline.first,
              let span = fixedSpan(for: track) else { return nil }
        return RoadTestMapCamera(centerLatitude: first.latitude,
                                 centerLongitude: first.longitude,
                                 latitudeDelta: span.latitudeDelta,
                                 longitudeDelta: span.longitudeDelta)
    }

    /// 标记是否已靠近面板边缘（进入外围 `marginFraction` 区域）。
    public static func shouldRecenter(camera: RoadTestMapCamera,
                                      latitude: Double,
                                      longitude: Double,
                                      marginFraction: Double = edgeMarginFraction) -> Bool {
        let margin = min(max(marginFraction, 0), 0.49)
        let safeHalfLat = (camera.latitudeDelta / 2) * (1 - 2 * margin)
        let safeHalfLon = (camera.longitudeDelta / 2) * (1 - 2 * margin)
        return abs(latitude - camera.centerLatitude) > safeHalfLat
            || abs(longitude - camera.centerLongitude) > safeHalfLon
    }

    /// 必要时把相机中心移到标记位置（跨度保持不变）。
    public static func updatedCamera(current: RoadTestMapCamera,
                                     latitude: Double,
                                     longitude: Double,
                                     marginFraction: Double = edgeMarginFraction) -> RoadTestMapCamera {
        guard shouldRecenter(camera: current,
                             latitude: latitude,
                             longitude: longitude,
                             marginFraction: marginFraction) else { return current }
        return RoadTestMapCamera(centerLatitude: latitude,
                                 centerLongitude: longitude,
                                 latitudeDelta: current.latitudeDelta,
                                 longitudeDelta: current.longitudeDelta)
    }

    /// 经纬度投影到面板坐标（左上原点，y 向下）。
    public static func panelPoint(latitude: Double,
                                  longitude: Double,
                                  camera: RoadTestMapCamera,
                                  panelSize: CGSize) -> CGPoint {
        let nx = 0.5 + (longitude - camera.centerLongitude) / max(camera.longitudeDelta, 1e-9)
        let ny = 0.5 - (latitude - camera.centerLatitude) / max(camera.latitudeDelta, 1e-9)
        return CGPoint(x: CGFloat(nx) * panelSize.width, y: CGFloat(ny) * panelSize.height)
    }
}

// MARK: - Overlay formatting

public struct RoadTestOverlay: Equatable, Sendable {
    public let speedText: String
    public let gearText: String
    public let elapsedText: String
    public let batteryText: String
    public let progressText: String

    public init(speedText: String,
                gearText: String,
                elapsedText: String,
                batteryText: String,
                progressText: String) {
        self.speedText = speedText
        self.gearText = gearText
        self.elapsedText = elapsedText
        self.batteryText = batteryText
        self.progressText = progressText
    }
}

public enum RoadTestOverlayFormatter {
    public static func format(sample: TelemetrySample?,
                              elapsed: Double,
                              duration: Double) -> RoadTestOverlay {
        RoadTestOverlay(speedText: speedText(sample?.speedKmh),
                        gearText: gearText(sample: sample),
                        elapsedText: elapsedText(elapsed),
                        batteryText: batteryText(sample?.batteryPercent),
                        progressText: String(format: "%.1f / %.1f s", max(0, elapsed), max(0, duration)))
    }

    /// "42 km/h"；无速度时 "-- km/h"。
    public static func speedText(_ kmh: Double?) -> String {
        guard let kmh, kmh.isFinite else { return "-- km/h" }
        return "\(Int(max(0, kmh).rounded())) km/h"
    }

    /// 档位：优先字符串标签，其次固件档位码；都缺失时 "-"。
    public static func gearText(sample: TelemetrySample?) -> String {
        guard let sample else { return "-" }
        if let raw = sample.gear?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw.uppercased()
        }
        if let code = sample.gearCode {
            if let gear = TelemetryReplayInterpolator.gear(forCode: code) {
                return gear.rawValue
            }
            if let name = TelemetryRegisterProbe.gearName(code: Double(code)), !name.isEmpty {
                return name
            }
        }
        return "-"
    }

    public static func batteryText(_ percent: Double?) -> String {
        guard let percent, percent.isFinite else { return "--" }
        return "\(Int(min(100, max(0, percent)).rounded()))%"
    }

    /// "0:12.4" / "1:05.0"。
    public static func elapsedText(_ seconds: Double) -> String {
        let value = max(0, seconds.isFinite ? seconds : 0)
        let whole = Int(value)
        let minutes = whole / 60
        let secs = value - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, secs)
    }
}

// MARK: - Video plan & timing

public enum RoadTestVideoError: Error, Equatable, LocalizedError, Sendable {
    case noGPSTrack
    case invalidDuration

    public var errorDescription: String? {
        switch self {
        case .noGPSTrack:
            return "该遥测录制不含 GPS 轨迹，无法导出路测合成视频。"
        case .invalidDuration:
            return "录制时长无效，无法导出路测合成视频。"
        }
    }
}

/// 路测合成视频帧计划：固定 dt = 1/fps。
/// 录制段帧数 = round(录制时长 × fps)；可选在片尾追加静态数据图表页
/// （build47，默认 4 秒），`frameCount` 为含数据页的总帧数，
/// `duration` 为总时长（录制 + 数据页）。
public struct RoadTestVideoPlan: Equatable, Sendable {
    public static let fps = TourVideoPlan.fps
    /// 片尾数据图表页默认停留秒数。
    public static let defaultDataPageDuration: Double = 4

    /// 总时长（含数据页）。
    public let duration: Double
    /// 录制本身时长（不含数据页）。
    public let recordingDuration: Double
    public let fps: Int
    /// 总帧数（含数据页）。
    public let frameCount: Int
    /// 录制段帧数。
    public let recordingFrameCount: Int
    /// 数据页帧数（未启用为 0）。
    public let dataPageFrameCount: Int
    public let includeDataPage: Bool
    public let createdAt: Date

    public var dataPageDuration: Double {
        includeDataPage ? Double(dataPageFrameCount) / Double(fps) : 0
    }

    /// 由录制生成计划：无 GPS 轨迹时抛出 `.noGPSTrack`。
    public init(recording: TelemetryRecording,
                fps: Int = RoadTestVideoPlan.fps,
                includeDataPage: Bool = false,
                dataPageDuration: Double = RoadTestVideoPlan.defaultDataPageDuration) throws {
        guard recording.hasGPS else { throw RoadTestVideoError.noGPSTrack }
        guard recording.durationSeconds.isFinite, recording.durationSeconds > 0 else {
            throw RoadTestVideoError.invalidDuration
        }
        self.createdAt = recording.createdAt
        self.recordingDuration = recording.durationSeconds
        self.fps = max(1, fps)
        self.recordingFrameCount = max(1, Int((recording.durationSeconds * Double(max(1, fps))).rounded()))
        self.includeDataPage = includeDataPage
        self.dataPageFrameCount = includeDataPage
            ? max(1, Int((max(0, dataPageDuration) * Double(max(1, fps))).rounded()))
            : 0
        self.frameCount = recordingFrameCount + dataPageFrameCount
        self.duration = recordingDuration + Double(dataPageFrameCount) / Double(max(1, fps))
    }

    /// 自定义时长（测试用）。`duration` 为录制段时长。
    public init(duration: Double,
                fps: Int = RoadTestVideoPlan.fps,
                includeDataPage: Bool = false,
                dataPageDuration: Double = RoadTestVideoPlan.defaultDataPageDuration,
                createdAt: Date = Date(timeIntervalSince1970: 0)) throws {
        guard duration.isFinite, duration > 0 else { throw RoadTestVideoError.invalidDuration }
        self.createdAt = createdAt
        self.recordingDuration = duration
        self.fps = max(1, fps)
        self.recordingFrameCount = max(1, Int((duration * Double(max(1, fps))).rounded()))
        self.includeDataPage = includeDataPage
        self.dataPageFrameCount = includeDataPage
            ? max(1, Int((max(0, dataPageDuration) * Double(max(1, fps))).rounded()))
            : 0
        self.frameCount = recordingFrameCount + dataPageFrameCount
        self.duration = recordingDuration + Double(dataPageFrameCount) / Double(max(1, fps))
    }

    public var frameInterval: Double { 1.0 / Double(fps) }

    /// 该帧是否属于片尾数据页。
    public func isDataPageFrame(_ frame: Int) -> Bool {
        includeDataPage && frame >= recordingFrameCount && frame < frameCount
    }

    /// 录制时间（秒）：录制段内为 frame / fps；数据页帧钳制到录制末尾，
    /// 使采样/GPS 停留在最后一帧而不是越界。
    public func time(forFrame frame: Int) -> Double {
        let clamped = min(max(0, frame), max(0, recordingFrameCount - 1))
        return Double(clamped) / Double(fps)
    }

    /// 总时间轴时间（秒，含数据页）：frame / fps。
    public func totalTime(forFrame frame: Int) -> Double {
        Double(min(max(0, frame), max(0, frameCount - 1))) / Double(fps)
    }

    public func presentationTime(forFrame frame: Int) -> CMTime {
        CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
    }

    public func progress(forFrame frame: Int) -> Double {
        guard frameCount > 0 else { return 0 }
        return min(1, max(0, Double(frame) / Double(frameCount)))
    }

    /// 该帧采样的遥测（线性插值；录制无采样时返回 nil）。
    public func sample(in recording: TelemetryRecording, forFrame frame: Int) -> TelemetrySample? {
        TelemetryReplayInterpolator.sample(in: recording, at: time(forFrame: frame))
    }

    /// 该帧的 GPS 位置（`TelemetryGPSTrack.position(at:)`）。
    public func gpsPosition(in recording: TelemetryRecording, forFrame frame: Int) -> (latitude: Double, longitude: Double)? {
        recording.gpsTrack?.position(at: time(forFrame: frame))
    }
}

/// 路测合成导出进度状态机。
public struct RoadTestExportProgress: Equatable, Sendable {
    public let plan: RoadTestVideoPlan
    public private(set) var completedFrames: Int
    public private(set) var isCancelled: Bool
    public private(set) var isFinished: Bool

    public init(plan: RoadTestVideoPlan) {
        self.plan = plan
        self.completedFrames = 0
        self.isCancelled = false
        self.isFinished = false
    }

    public var fraction: Double {
        plan.frameCount > 0 ? Double(completedFrames) / Double(plan.frameCount) : 0
    }

    /// 当前录制时间（数据页阶段钳制在录制末尾）。
    public var currentTime: Double {
        plan.time(forFrame: min(max(0, completedFrames), max(0, plan.frameCount - 1)))
    }

    /// 是否已进入片尾数据页阶段。
    public var isDataPagePhase: Bool {
        plan.includeDataPage && completedFrames >= plan.recordingFrameCount && !isFinished
    }

    /// 数据页已生成的帧数。
    public var dataPageCompletedFrames: Int {
        max(0, min(plan.dataPageFrameCount, completedFrames - plan.recordingFrameCount))
    }

    public mutating func advanceFrame() {
        guard !isCancelled, !isFinished else { return }
        completedFrames = min(plan.frameCount, completedFrames + 1)
        if completedFrames >= plan.frameCount {
            isFinished = true
        }
    }

    public mutating func cancel() {
        isCancelled = true
    }
}

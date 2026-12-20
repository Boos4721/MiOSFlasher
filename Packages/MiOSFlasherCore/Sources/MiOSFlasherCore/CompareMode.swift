import Foundation

/// Which side of the A/B wipe comparison a canvas point belongs to.
public enum CompareSide: String, Equatable, Sendable {
    case a
    case b
}

/// Pure divider state for the simulator A/B wipe comparison.
///
/// The divider is normalized 0...1 across the canvas width. Touches within
/// `handleHalfWidthPoints` of the divider line are owned by the divider handle
/// (priority over canvas gesture driving); touches elsewhere keep driving
/// throttle/brake/swipe/long-press on both engines identically.
public struct CompareDividerState: Equatable, Sendable {
    public static let defaultFraction: Double = 0.5
    public static let minFraction: Double = 0.04
    public static let maxFraction: Double = 0.96
    /// Horizontal touch slop around the divider line, in rendered points.
    public static let handleHalfWidthPoints: Double = 24

    public private(set) var fraction: Double

    public init(fraction: Double = CompareDividerState.defaultFraction) {
        self.fraction = Self.clamp(fraction)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return defaultFraction }
        return Swift.min(maxFraction, Swift.max(minFraction, value))
    }

    public mutating func setFraction(_ value: Double) {
        fraction = Self.clamp(value)
    }

    /// Update from a drag location. `canvasWidth <= 0` is ignored.
    public mutating func drag(locationX: Double, canvasWidth: Double) {
        guard locationX.isFinite, canvasWidth.isFinite, canvasWidth > 0 else { return }
        fraction = Self.clamp(locationX / canvasWidth)
    }

    public var leftFraction: Double { fraction }
    public var rightFraction: Double { 1 - fraction }

    public func dividerX(canvasWidth: Double) -> Double {
        Swift.max(0, canvasWidth) * fraction
    }

    /// True when a touch at `locationX` falls on the divider handle hit zone.
    public func isOnHandle(locationX: Double,
                           canvasWidth: Double,
                           handleHalfWidth: Double = CompareDividerState.handleHalfWidthPoints) -> Bool {
        guard locationX.isFinite, canvasWidth.isFinite, canvasWidth > 0 else { return false }
        return abs(locationX - dividerX(canvasWidth: canvasWidth)) <= Swift.max(0, handleHalfWidth)
    }

    /// Canvas driving gestures only start when the touch is outside the handle.
    public func canStartCanvasGesture(locationX: Double,
                                      canvasWidth: Double,
                                      handleHalfWidth: Double = CompareDividerState.handleHalfWidthPoints) -> Bool {
        !isOnHandle(locationX: locationX, canvasWidth: canvasWidth, handleHalfWidth: handleHalfWidth)
    }

    /// Side for a touch outside the handle hit zone (nil on the handle itself).
    public func side(locationX: Double,
                     canvasWidth: Double,
                     handleHalfWidth: Double = CompareDividerState.handleHalfWidthPoints) -> CompareSide? {
        guard locationX.isFinite, canvasWidth.isFinite, canvasWidth > 0 else { return nil }
        if isOnHandle(locationX: locationX, canvasWidth: canvasWidth, handleHalfWidth: handleHalfWidth) {
            return nil
        }
        return (locationX / canvasWidth) < fraction ? .a : .b
    }
}

/// Perf guard for running two WKWebView engines in lockstep.
///
/// When sustained frame intervals fall below 20 fps (average interval
/// >= 1/20 s over the last `windowSize` host ticks), the monitor engages the
/// fallback: side B is stepped at 15 fps fixed-dt (`1/15` s) capture frames
/// instead of a live WKWebView.
public struct ComparePerformanceMonitor: Equatable, Sendable {
    public static let fallbackFPS: Double = 15
    public static let fallbackFrameInterval: Double = 1.0 / 15.0
    public static let fallbackFixedDt: Double = 1.0 / 15.0
    /// Average interval at or above this (<= 20 fps) counts as dropped frames.
    public static let slowFrameThreshold: Double = 1.0 / 20.0
    public static let windowSize: Int = 10
    /// Intervals longer than this are treated as app suspension / debugger pauses.
    public static let maxTrackedInterval: Double = 0.5

    public private(set) var samples: [Double] = []
    public private(set) var isFallbackEngaged: Bool = false
    private var lastCaptureAt: Double = -.infinity

    public init() {}

    public var latestFixedDt: Double { Self.fallbackFixedDt }
    public var captureInterval: Double { Self.fallbackFrameInterval }

    /// Record one host tick interval (seconds). Invalid / suspension gaps are ignored.
    public mutating func recordFrameInterval(_ interval: Double) {
        guard interval.isFinite, interval > 0, interval <= Self.maxTrackedInterval else { return }
        samples.append(interval)
        if samples.count > Self.windowSize {
            samples.removeFirst(samples.count - Self.windowSize)
        }
        guard !isFallbackEngaged, samples.count >= Self.windowSize else { return }
        let average = samples.reduce(0, +) / Double(samples.count)
        if average >= Self.slowFrameThreshold {
            isFallbackEngaged = true
        }
    }

    public var averageFrameInterval: Double? {
        guard !samples.isEmpty else { return nil }
        return samples.reduce(0, +) / Double(samples.count)
    }

    /// Gate for fixed-dt capture frames at 15 fps (monotonic host time, seconds).
    public mutating func shouldCaptureB(at now: Double) -> Bool {
        guard isFallbackEngaged, now.isFinite else { return false }
        if lastCaptureAt == -.infinity || now - lastCaptureAt >= Self.fallbackFrameInterval - 0.001 {
            lastCaptureAt = now
            return true
        }
        return false
    }

    public mutating func reset() {
        samples.removeAll()
        isFallbackEngaged = false
        lastCaptureAt = -.infinity
    }
}

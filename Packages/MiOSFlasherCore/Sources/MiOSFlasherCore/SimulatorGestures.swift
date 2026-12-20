import Foundation

/// Simulator canvas gesture vocabulary (F10).
public enum SimulatorGesture: Equatable, Sendable {
    /// Vertical drag changed by `delta` normalized units (-1...1; negative = brake, positive = throttle).
    case verticalDrag(delta: Double)
    case verticalDragEnded
    /// Horizontal swipe direction: -1 = right-to-left (right turn), +1 = left-to-right (left turn).
    case horizontalSwipe(direction: Int)
    case longPress
}

/// Pure gesture -> telemetry mapping with smoothing / inertia. The gesture
/// writes through to the same `ThemeSimulatorState` the sliders edit, so
/// sliders remain authoritative and always reflect gesture changes.
public struct SimulatorGestureController: Equatable, Sendable {
    /// Speed target 0...120 km/h, reached smoothly through `speedKmh`.
    public private(set) var targetSpeedKmh: Double
    /// Current smoothed speed written into telemetry.
    public private(set) var speedKmh: Double
    /// Accel / decel response constants (km/h per second).
    public static let throttleRate: Double = 48.0
    public static let brakeRate: Double = 96.0
    /// Drag pixel distance mapped to one full 0...120 sweep.
    public static let fullSweepDragPoints: Double = 240.0

    public init(initialSpeedKmh: Double = 0) {
        let clamped = Self.clampSpeed(initialSpeedKmh)
        self.targetSpeedKmh = clamped
        self.speedKmh = clamped
    }

    private static func clampSpeed(_ v: Double) -> Double {
        min(120, max(0, v))
    }

    /// Convert a vertical drag delta in points to a target-speed change.
    /// Dragging up (negative dy in UIKit) = throttle; dragging down = brake.
    public mutating func applyVerticalDrag(dyPoints: Double, currentSpeed: Double? = nil) {
        if let current = currentSpeed {
            let clamped = Self.clampSpeed(current)
            targetSpeedKmh = clamped
            speedKmh = clamped
        }
        let delta = -(dyPoints / Self.fullSweepDragPoints) * 120.0
        targetSpeedKmh = Self.clampSpeed(targetSpeedKmh + delta)
    }

    /// Explicit throttle/brake delta (normalized -1...1) for tests and external use.
    public mutating func applyVerticalDelta(_ normalizedDelta: Double) {
        targetSpeedKmh = Self.clampSpeed(targetSpeedKmh + normalizedDelta * 120.0)
    }

    /// Horizontal swipe: sets the corresponding turn signal (mutually exclusive),
    /// clearing hazard and the opposite side.
    public mutating func applySwipe(to state: inout ThemeSimulatorState, direction: Int) {
        guard direction != 0 else { return }
        state.hazard = false
        if direction > 0 {
            state.turnLeft = true
            state.turnRight = false
        } else {
            state.turnRight = true
            state.turnLeft = false
        }
    }

    public mutating func applyLongPress(to state: inout ThemeSimulatorState) {
        state.hazard.toggle()
        if state.hazard {
            state.turnLeft = false
            state.turnRight = false
        }
    }

    /// Smooth toward the target speed. Returns the new current speed.
    @discardableResult
    public mutating func tick(dt: Double) -> Double {
        guard dt.isFinite, dt > 0 else { return speedKmh }
        let diff = targetSpeedKmh - speedKmh
        if abs(diff) < 0.01 {
            speedKmh = targetSpeedKmh
            return speedKmh
        }
        let rate = diff > 0 ? Self.throttleRate : Self.brakeRate
        let step = rate * dt
        if abs(diff) <= step {
            speedKmh = targetSpeedKmh
        } else {
            speedKmh += diff > 0 ? step : -step
        }
        return speedKmh
    }

    /// Sync the controller to a speed changed by a slider (slider remains authoritative).
    public mutating func syncFromManualSpeed(_ speed: Double) {
        let clamped = Self.clampSpeed(speed)
        targetSpeedKmh = clamped
        speedKmh = clamped
    }

    public var isSettled: Bool { abs(targetSpeedKmh - speedKmh) < 0.01 }
}

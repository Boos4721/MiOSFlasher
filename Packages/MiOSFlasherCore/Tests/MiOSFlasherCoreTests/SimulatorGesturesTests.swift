import XCTest
@testable import MiOSFlasherCore

final class SimulatorGesturesTests: XCTestCase {
    func testVerticalDragMapsToThrottleAndBrakeTarget() {
        var controller = SimulatorGestureController(initialSpeedKmh: 0)
        // Drag up 120 pt = half sweep = +60 km/h target.
        controller.applyVerticalDrag(dyPoints: -120)
        XCTAssertEqual(controller.targetSpeedKmh, 60, accuracy: 0.001)
        // Drag down brakes.
        controller.applyVerticalDrag(dyPoints: 60)
        XCTAssertEqual(controller.targetSpeedKmh, 30, accuracy: 0.001)
        // Clamp high and low.
        controller.applyVerticalDrag(dyPoints: -1000)
        XCTAssertEqual(controller.targetSpeedKmh, 120, accuracy: 0.001)
        controller.applyVerticalDrag(dyPoints: 5000)
        XCTAssertEqual(controller.targetSpeedKmh, 0, accuracy: 0.001)
    }

    func testSmoothingIsMonotonicAndSlowerThanInstant() {
        var controller = SimulatorGestureController(initialSpeedKmh: 0)
        controller.applyVerticalDelta(0.5) // target 60
        XCTAssertEqual(controller.targetSpeedKmh, 60, accuracy: 0.001)
        var previous = 0.0
        // 0.1 s tick -> +4.8 km/h (throttleRate 48/s)
        let first = controller.tick(dt: 0.1)
        XCTAssertEqual(first, 4.8, accuracy: 0.001)
        XCTAssertGreaterThan(first, previous)
        previous = first
        for _ in 0..<20 {
            let next = controller.tick(dt: 0.1)
            XCTAssertGreaterThanOrEqual(next, previous)
            XCTAssertLessThanOrEqual(next, 60.0001)
            previous = next
        }
        XCTAssertTrue(controller.isSettled, "reaches target within 2s")
        XCTAssertEqual(controller.speedKmh, 60, accuracy: 0.001)

        // Braking is faster than throttle (brakeRate 96/s).
        controller.applyVerticalDelta(-0.5) // target 0
        let brake = controller.tick(dt: 0.1)
        XCTAssertEqual(brake, 60 - 9.6, accuracy: 0.001)
    }

    func testIgnoreInvalidTickDelta() {
        var controller = SimulatorGestureController(initialSpeedKmh: 20)
        controller.applyVerticalDelta(0.5)
        controller.tick(dt: 0)
        controller.tick(dt: -1)
        controller.tick(dt: .nan)
        XCTAssertEqual(controller.speedKmh, 20, accuracy: 0.001)
    }

    func testHorizontalSwipeSetsTurnSignalsExclusively() {
        var state = ThemeSimulatorState.cockpitDefault
        var controller = SimulatorGestureController()
        controller.applySwipe(to: &state, direction: 1)
        XCTAssertTrue(state.turnLeft)
        XCTAssertFalse(state.turnRight)
        XCTAssertFalse(state.hazard)
        controller.applySwipe(to: &state, direction: -1)
        XCTAssertFalse(state.turnLeft)
        XCTAssertTrue(state.turnRight)
        // Swipe while hazard clears hazard.
        state.hazard = true
        controller.applySwipe(to: &state, direction: 1)
        XCTAssertFalse(state.hazard)
        XCTAssertTrue(state.turnLeft)
        // Direction 0 is a no-op.
        let snapshot = state
        controller.applySwipe(to: &state, direction: 0)
        XCTAssertEqual(state, snapshot)
    }

    func testLongPressTogglesHazardAndClearsSignals() {
        var state = ThemeSimulatorState.cockpitDefault
        state.turnLeft = true
        var controller = SimulatorGestureController()
        controller.applyLongPress(to: &state)
        XCTAssertTrue(state.hazard)
        XCTAssertFalse(state.turnLeft)
        XCTAssertFalse(state.turnRight)
        controller.applyLongPress(to: &state)
        XCTAssertFalse(state.hazard)
    }

    func testManualSliderSyncIsAuthoritative() {
        var controller = SimulatorGestureController(initialSpeedKmh: 0)
        controller.applyVerticalDelta(0.25) // target 30
        controller.syncFromManualSpeed(77)
        XCTAssertEqual(controller.targetSpeedKmh, 77, accuracy: 0.001)
        XCTAssertEqual(controller.speedKmh, 77, accuracy: 0.001)
        XCTAssertTrue(controller.isSettled)
        controller.syncFromManualSpeed(500)
        XCTAssertEqual(controller.speedKmh, 120, accuracy: 0.001, "clamped to slider range")
    }

    func testDragUsesCurrentSpeedAsBase() {
        var controller = SimulatorGestureController(initialSpeedKmh: 10)
        controller.applyVerticalDrag(dyPoints: -120, currentSpeed: 42)
        XCTAssertEqual(controller.targetSpeedKmh, 102, accuracy: 0.001)
        XCTAssertEqual(controller.speedKmh, 42, accuracy: 0.001, "speed smooths from the manual base toward the new target")
        controller.tick(dt: 0.1)
        XCTAssertGreaterThan(controller.speedKmh, 42)
    }
}

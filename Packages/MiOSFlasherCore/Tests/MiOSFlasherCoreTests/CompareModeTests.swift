import XCTest
@testable import MiOSFlasherCore

final class CompareModeTests: XCTestCase {
    // MARK: Divider

    func testDividerDefaultsToMidpointAndClampsEdges() {
        let initial = CompareDividerState()
        XCTAssertEqual(initial.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(initial.leftFraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(initial.rightFraction, 0.5, accuracy: 0.0001)

        XCTAssertEqual(CompareDividerState(fraction: -1).fraction,
                       CompareDividerState.minFraction, accuracy: 0.0001)
        XCTAssertEqual(CompareDividerState(fraction: 5).fraction,
                       CompareDividerState.maxFraction, accuracy: 0.0001)
        XCTAssertEqual(CompareDividerState(fraction: .nan).fraction, 0.5, accuracy: 0.0001)
    }

    func testDividerDragMapsLocationToNormalizedFractionAndClamps() {
        var divider = CompareDividerState()
        divider.drag(locationX: 427, canvasWidth: 854)
        XCTAssertEqual(divider.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(divider.dividerX(canvasWidth: 854), 427, accuracy: 0.0001)

        divider.drag(locationX: 200, canvasWidth: 854)
        XCTAssertEqual(divider.fraction, 200.0 / 854.0, accuracy: 0.0001)

        divider.drag(locationX: -50, canvasWidth: 854)
        XCTAssertEqual(divider.fraction, CompareDividerState.minFraction, accuracy: 0.0001)
        divider.drag(locationX: 9999, canvasWidth: 854)
        XCTAssertEqual(divider.fraction, CompareDividerState.maxFraction, accuracy: 0.0001)

        let before = divider
        divider.drag(locationX: 400, canvasWidth: 0)
        divider.drag(locationX: 400, canvasWidth: -854)
        divider.drag(locationX: .nan, canvasWidth: 854)
        XCTAssertEqual(divider, before, "invalid drag input must not change the divider")
    }

    func testDividerHandleHasPriorityOverCanvasGestures() {
        let divider = CompareDividerState(fraction: 0.5)
        let width = 854.0
        let lineX = 427.0
        // Inside the handle slop (24 pt): divider owns the touch.
        XCTAssertTrue(divider.isOnHandle(locationX: lineX, canvasWidth: width))
        XCTAssertTrue(divider.isOnHandle(locationX: lineX + 24, canvasWidth: width))
        XCTAssertTrue(divider.isOnHandle(locationX: lineX - 24, canvasWidth: width))
        XCTAssertFalse(divider.canStartCanvasGesture(locationX: lineX + 10, canvasWidth: width))
        XCTAssertNil(divider.side(locationX: lineX, canvasWidth: width))

        // Outside the handle: canvas gestures still work and map to A / B.
        XCTAssertFalse(divider.isOnHandle(locationX: lineX + 25, canvasWidth: width))
        XCTAssertTrue(divider.canStartCanvasGesture(locationX: 100, canvasWidth: width))
        XCTAssertTrue(divider.canStartCanvasGesture(locationX: 800, canvasWidth: width))
        XCTAssertEqual(divider.side(locationX: 100, canvasWidth: width), .a)
        XCTAssertEqual(divider.side(locationX: 800, canvasWidth: width), .b)
        XCTAssertEqual(divider.side(locationX: lineX + 30, canvasWidth: width), .b)
        XCTAssertEqual(divider.side(locationX: lineX - 30, canvasWidth: width), .a)
        XCTAssertNil(divider.side(locationX: lineX, canvasWidth: 0))
    }

    func testDividerHitZoneScalesWithCanvasWidth() {
        let divider = CompareDividerState(fraction: 0.25)
        let small = 400.0
        XCTAssertEqual(divider.dividerX(canvasWidth: small), 100, accuracy: 0.0001)
        XCTAssertTrue(divider.isOnHandle(locationX: 110, canvasWidth: small))
        XCTAssertFalse(divider.isOnHandle(locationX: 140, canvasWidth: small))
    }

    // MARK: Performance fallback

    func testSteady30FPSDoesNotEngageFallback() {
        var monitor = ComparePerformanceMonitor()
        for _ in 0..<30 {
            monitor.recordFrameInterval(1.0 / 30.0)
        }
        XCTAssertFalse(monitor.isFallbackEngaged)
        XCTAssertEqual(monitor.latestFixedDt, 1.0 / 15.0, accuracy: 0.0001)
        XCTAssertEqual(monitor.captureInterval, 1.0 / 15.0, accuracy: 0.0001)
        XCTAssertFalse(monitor.shouldCaptureB(at: 100))
    }

    func testSustainedSlowFramesEngageFallbackAfterWindow() {
        var monitor = ComparePerformanceMonitor()
        // 12 fps for fewer than windowSize samples: not engaged yet.
        for _ in 0..<(ComparePerformanceMonitor.windowSize - 1) {
            monitor.recordFrameInterval(1.0 / 12.0)
        }
        XCTAssertFalse(monitor.isFallbackEngaged)
        monitor.recordFrameInterval(1.0 / 12.0)
        XCTAssertTrue(monitor.isFallbackEngaged)
        XCTAssertGreaterThanOrEqual(monitor.averageFrameInterval ?? 0,
                                    ComparePerformanceMonitor.slowFrameThreshold)
    }

    func testInvalidAndSuspensionIntervalsAreIgnored() {
        var monitor = ComparePerformanceMonitor()
        for _ in 0..<40 {
            monitor.recordFrameInterval(.nan)
            monitor.recordFrameInterval(0)
            monitor.recordFrameInterval(-0.1)
            monitor.recordFrameInterval(2.0) // app suspension gap
        }
        XCTAssertTrue(monitor.samples.isEmpty)
        XCTAssertFalse(monitor.isFallbackEngaged)
    }

    func testFallbackCaptureGateStepsAt15FPSFixedDt() {
        var monitor = ComparePerformanceMonitor()
        for _ in 0..<ComparePerformanceMonitor.windowSize {
            monitor.recordFrameInterval(0.1)
        }
        XCTAssertTrue(monitor.isFallbackEngaged)
        XCTAssertTrue(monitor.shouldCaptureB(at: 10.0), "first capture runs immediately")
        XCTAssertFalse(monitor.shouldCaptureB(at: 10.02), "too soon: less than 1/15 s")
        XCTAssertFalse(monitor.shouldCaptureB(at: 10.05))
        XCTAssertTrue(monitor.shouldCaptureB(at: 10.0 + 1.0 / 15.0 - 0.001))
        XCTAssertFalse(monitor.shouldCaptureB(at: 10.0 + 1.0 / 15.0))
        XCTAssertTrue(monitor.shouldCaptureB(at: 10.0 + 2.0 / 15.0))
        XCTAssertFalse(monitor.shouldCaptureB(at: .nan))
    }

    func testResetClearsSamplesFallbackAndCaptureClock() {
        var monitor = ComparePerformanceMonitor()
        for _ in 0..<ComparePerformanceMonitor.windowSize {
            monitor.recordFrameInterval(0.1)
        }
        XCTAssertTrue(monitor.isFallbackEngaged)
        XCTAssertTrue(monitor.shouldCaptureB(at: 5.0))
        monitor.reset()
        XCTAssertTrue(monitor.samples.isEmpty)
        XCTAssertFalse(monitor.isFallbackEngaged)
        XCTAssertNil(monitor.averageFrameInterval)
        XCTAssertFalse(monitor.shouldCaptureB(at: 100.0))
    }
}

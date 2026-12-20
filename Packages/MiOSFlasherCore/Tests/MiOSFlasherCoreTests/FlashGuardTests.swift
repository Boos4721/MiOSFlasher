import XCTest
@testable import MiOSFlasherCore

final class FlashGuardTests: XCTestCase {
    func testIdleGuardDoesNotBlockOrGuard() {
        var guardState = FlashGuard()
        XCTAssertFalse(guardState.isGuarding)
        XCTAssertFalse(guardState.shouldDisableIdleTimer)
        XCTAssertFalse(guardState.backNavigationRequiresConfirmation)
        XCTAssertNil(guardState.backConfirmationMessage)
        XCTAssertNil(guardState.noteLeftForeground())
        XCTAssertNil(guardState.batteryLevelChanged(10))
        XCTAssertNil(guardState.complete())
        XCTAssertNil(guardState.fail(reason: "x"))
        XCTAssertEqual(guardState.noteReturnedToForeground(), .idle)
    }

    func testBeginGuardsDisablesIdleTimerAndRequestsBackConfirmation() {
        var guardState = FlashGuard()
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(guardState.begin(.firmwareFlash, at: start))
        XCTAssertTrue(guardState.isGuarding)
        XCTAssertTrue(guardState.shouldDisableIdleTimer)
        XCTAssertTrue(guardState.backNavigationRequiresConfirmation)
        XCTAssertEqual(guardState.activeOperation, .firmwareFlash)
        XCTAssertEqual(guardState.startedAt, start)
        let copy = guardState.backConfirmationMessage ?? ""
        XCTAssertTrue(copy.contains("固件刷写"))
        XCTAssertTrue(copy.contains("iOS 无法阻止锁屏"))
        // A second begin while active is rejected.
        XCTAssertFalse(guardState.begin(.themeUpload, at: start))
        XCTAssertEqual(guardState.activeOperation, .firmwareFlash)
    }

    func testBackgroundWarningIsLoggedOnceAndReturnSurfacesStillActive() {
        var guardState = FlashGuard()
        guardState.begin(.firmwareFlash, at: Date(timeIntervalSince1970: 100))
        let warning = guardState.noteLeftForeground(at: Date(timeIntervalSince1970: 105))
        XCTAssertEqual(warning?.kind, .background)
        XCTAssertTrue(warning?.message.contains("进入后台或锁屏") ?? false)
        XCTAssertTrue(guardState.isInBackground)
        XCTAssertEqual(guardState.warnings.count, 1)
        // Duplicate transitions (inactive -> background) do not spam warnings.
        XCTAssertNil(guardState.noteLeftForeground(at: Date(timeIntervalSince1970: 106)))
        XCTAssertEqual(guardState.warnings.count, 1)

        let resume = guardState.noteReturnedToForeground(at: Date(timeIntervalSince1970: 120))
        XCTAssertEqual(resume, .stillActive(.firmwareFlash))
        XCTAssertFalse(guardState.isInBackground)
        XCTAssertTrue(resume.message?.contains("仍在进行") ?? false)
        // After returning, another background transition warns again.
        XCTAssertNotNil(guardState.noteLeftForeground(at: Date(timeIntervalSince1970: 125)))
        XCTAssertEqual(guardState.warnings.count, 2)
    }

    func testLowBatteryWarnsBelow20OnceAndResetsWhenCharging() {
        var guardState = FlashGuard()
        guardState.begin(.themeUpload, at: Date())
        XCTAssertNil(guardState.batteryLevelChanged(-1), "unknown battery ignored")
        XCTAssertNil(guardState.batteryLevelChanged(20.0), "20% is not below threshold")
        XCTAssertNil(guardState.batteryLevelChanged(20.1))
        let first = guardState.batteryLevelChanged(19.4)
        XCTAssertEqual(first?.kind, .lowBattery)
        XCTAssertEqual(first?.batteryPercent ?? 0, 19.4, accuracy: 0.001)
        XCTAssertTrue(first?.message.contains("19%") ?? false)
        XCTAssertTrue(first?.message.contains("主题上传") ?? false)
        XCTAssertNil(guardState.batteryLevelChanged(15), "duplicate low battery warning suppressed")
        XCTAssertEqual(guardState.warnings.filter { $0.kind == .lowBattery }.count, 1)

        // Recharged above threshold -> a later drop warns again.
        XCTAssertNil(guardState.batteryLevelChanged(30))
        XCTAssertFalse(guardState.lowBatteryWarned)
        XCTAssertNotNil(guardState.batteryLevelChanged(12))
        XCTAssertEqual(guardState.warnings.filter { $0.kind == .lowBattery }.count, 2)
    }

    func testCompleteEmitsSuccessNotificationAndClearsGuarding() {
        var guardState = FlashGuard()
        guardState.begin(.firmwareFlash, at: Date())
        guardState.noteLeftForeground()
        let notification = guardState.complete()
        XCTAssertEqual(notification?.operation, .firmwareFlash)
        XCTAssertEqual(notification?.success, true)
        XCTAssertTrue(notification?.title.contains("固件刷写完成") ?? false)
        XCTAssertFalse(guardState.isGuarding)
        XCTAssertFalse(guardState.shouldDisableIdleTimer)
        XCTAssertFalse(guardState.backNavigationRequiresConfirmation)
        XCTAssertNil(guardState.noteLeftForeground(), "no warnings after completion")
        XCTAssertNil(guardState.batteryLevelChanged(5))

        let consumed = guardState.consumeNotification()
        XCTAssertEqual(consumed, notification)
        XCTAssertNil(guardState.consumeNotification())

        XCTAssertEqual(guardState.noteReturnedToForeground(), .completed(.firmwareFlash))
    }

    func testFailEmitsFailureNotificationWithReasonAndHonestResumeStatus() {
        var guardState = FlashGuard()
        guardState.begin(.themeUpload, at: Date())
        guardState.noteLeftForeground()
        let failure = guardState.fail(reason: "TCP 连接车机超时")
        XCTAssertEqual(failure?.success, false)
        XCTAssertEqual(failure?.operation, .themeUpload)
        XCTAssertEqual(failure?.body, "TCP 连接车机超时")
        XCTAssertTrue(failure?.title.contains("主题上传失败") ?? false)
        XCTAssertFalse(guardState.isGuarding)
        XCTAssertEqual(guardState.lastFailureReason, "TCP 连接车机超时")

        let resume = guardState.noteReturnedToForeground()
        XCTAssertEqual(resume, .failed(.themeUpload, reason: "TCP 连接车机超时"))
        XCTAssertTrue(resume.message?.contains("主题上传已失败") ?? false)
        XCTAssertTrue(resume.message?.contains("TCP 连接车机超时") ?? false)

        // Starting a fresh operation clears prior failure/completion state.
        XCTAssertTrue(guardState.begin(.firmwareFlash, at: Date()))
        XCTAssertNil(guardState.lastFailureReason)
        XCTAssertNil(guardState.lastCompletedOperation)
        XCTAssertNil(guardState.pendingNotification)
        XCTAssertTrue(guardState.warnings.isEmpty)
    }

    func testHonestCopyMentionsIOSLimitation() {
        XCTAssertTrue(FlashGuard.honestLimitationCopy.contains("iOS 无法阻止锁屏"))
        XCTAssertTrue(FlashGuard.honestLimitationCopy.contains("来电"))
        XCTAssertEqual(FlashGuard.lowBatteryThresholdPercent, 20)
    }
}

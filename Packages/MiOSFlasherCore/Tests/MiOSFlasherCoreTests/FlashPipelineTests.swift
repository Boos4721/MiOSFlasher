import XCTest
@testable import MiOSFlasherCore

final class FlashPipelineTests: XCTestCase {
    private let serial = "23DG0000000001"

    private func target(serial: String? = nil,
                        ip: String = "192.168.1.1",
                        port: Int = 16868,
                        firmwareLabel: String = "米系 mios-tft v1.6.1",
                        firmwareVersion: String = "2.5.15",
                        tftVersionRaw: Int = NinebotVersion.tft215Raw) -> FlashPipelineTarget {
        FlashPipelineTarget(serial: serial ?? self.serial,
                            ip: ip,
                            port: port,
                            firmwareLabel: firmwareLabel,
                            firmwareVersion: firmwareVersion,
                            tftVersionRaw: tftVersionRaw)
    }

    // MARK: - Happy path

    func testHappyPathRunsEveryStageInOrderAndFinishes() {
        var machine = FlashPipelineMachine()
        XCTAssertFalse(machine.isActive)
        XCTAssertTrue(machine.start())
        XCTAssertEqual(machine.stage, .connect)
        XCTAssertFalse(machine.start(), "active pipeline cannot be restarted")

        XCTAssertTrue(machine.advance(to: .authenticate))
        XCTAssertTrue(machine.advance(to: .readWifi))
        XCTAssertTrue(machine.advance(to: .joinHotspot))
        XCTAssertTrue(machine.advance(to: .validateFirmware))
        XCTAssertTrue(machine.advance(to: .confirm))
        XCTAssertEqual(machine.stage, .confirm)
        XCTAssertFalse(machine.isAwaitingConfirmation, "confirmation target not set yet")

        XCTAssertTrue(machine.awaitConfirmation(for: target()))
        XCTAssertTrue(machine.isAwaitingConfirmation)
        XCTAssertFalse(machine.isConfirmed)
        XCTAssertTrue(machine.confirmFlash())
        XCTAssertTrue(machine.isConfirmed)
        XCTAssertEqual(machine.stage, .flash)
        XCTAssertFalse(machine.isAwaitingConfirmation)

        XCTAssertEqual(machine.completeCurrent(), .cooldown)
        XCTAssertEqual(machine.stage, .cooldown)
        XCTAssertEqual(machine.completeCurrent(), .reconnectVerify)
        XCTAssertEqual(machine.stage, .reconnectVerify)
        XCTAssertNil(machine.completeCurrent())
        XCTAssertTrue(machine.finished)
        XCTAssertFalse(machine.isActive)
        XCTAssertNil(machine.stage)
        XCTAssertEqual(machine.completed, Set(FlashPipelineStage.allCases), "every stage must be recorded as done")
    }

    func testStageOrderMatchesSpecTitleList() {
        XCTAssertEqual(FlashPipelineStage.allCases, [
            .connect, .authenticate, .readWifi, .joinHotspot, .validateFirmware,
            .confirm, .flash, .cooldown, .reconnectVerify,
        ])
        for (index, stage) in FlashPipelineStage.allCases.enumerated() {
            XCTAssertEqual(stage.orderIndex, index)
            XCTAssertFalse(stage.title.isEmpty)
        }
    }

    // MARK: - Pre-flash confirmation gate

    func testFlashCannotBeEnteredWithoutExplicitConfirmation() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.advance(to: .readWifi)
        machine.advance(to: .joinHotspot)
        machine.advance(to: .validateFirmware)
        machine.advance(to: .confirm)

        XCTAssertFalse(machine.advance(to: .flash), "advance must not skip confirmation")
        XCTAssertFalse(machine.confirmFlash(), "confirm without target must fail")
        XCTAssertNil(machine.completeCurrent(), "confirm stage cannot complete unconfirmed")
        XCTAssertEqual(machine.stage, .confirm)
        XCTAssertFalse(machine.advance(to: .cooldown), "cannot skip flash")

        XCTAssertTrue(machine.awaitConfirmation(for: target()))
        XCTAssertTrue(machine.confirmFlash())
        XCTAssertEqual(machine.stage, .flash)
        XCTAssertFalse(machine.confirmFlash(), "double confirm is rejected")
        XCTAssertFalse(machine.advance(to: .flash), "no duplicate flash transition")
    }

    func testAwaitingConfirmationRejectsInvalidTarget() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.advance(to: .readWifi)
        machine.advance(to: .joinHotspot)
        machine.advance(to: .validateFirmware)
        machine.advance(to: .confirm)

        XCTAssertFalse(machine.awaitConfirmation(for: target(serial: "123")))
        XCTAssertFalse(machine.awaitConfirmation(for: target(ip: "999.1.1.1")))
        XCTAssertFalse(machine.awaitConfirmation(for: target(port: 0)))
        XCTAssertFalse(machine.awaitConfirmation(for: target(firmwareVersion: "  ")))
        XCTAssertFalse(machine.awaitConfirmation(for: target(tftVersionRaw: 0x025E)))
        XCTAssertNil(machine.confirmation)

        XCTAssertTrue(machine.awaitConfirmation(for: target()))
        let updated = target(ip: "192.168.1.2")
        XCTAssertTrue(machine.awaitConfirmation(for: updated), "unconfirmed target can be refreshed")
        XCTAssertEqual(machine.confirmation, updated)
        XCTAssertTrue(machine.confirmFlash())
        XCTAssertFalse(machine.awaitConfirmation(for: target()), "confirmed target is locked")
    }

    func testConfirmationTargetRequiresEveryField() {
        XCTAssertNil(FlashPipelinePolicy.confirmationProblem(target()))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(serial: "")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(serial: "NOT-A-SERIAL")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(ip: "")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(ip: "192.168.1")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(port: 70000)))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(firmwareLabel: "")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(firmwareVersion: "")))
        XCTAssertNotNil(FlashPipelinePolicy.confirmationProblem(target(tftVersionRaw: 0x0260)))
    }

    // MARK: - Gates

    func testTFTVersionHardGate() {
        XCTAssertNil(FlashPipelinePolicy.tftGateError(versionRaw: NinebotVersion.tft215Raw))
        XCTAssertNotNil(FlashPipelinePolicy.tftGateError(versionRaw: nil))
        XCTAssertTrue(FlashPipelinePolicy.tftGateError(versionRaw: 0x025E)?.contains("2.5.15") ?? false)
        XCTAssertTrue(FlashPipelinePolicy.tftGateError(versionRaw: nil)?.contains("2.5.15") ?? false)
    }

    func testCanStartRespectsOperationMutexAndCooldown() {
        XCTAssertNil(FlashPipelinePolicy.canStart(operation: .idle, cooldownRemaining: 0))
        for state in [OperationState.connecting, .wifi, .flashing, .theme] {
            XCTAssertNotNil(FlashPipelinePolicy.canStart(operation: state, cooldownRemaining: 0),
                            "operation \(state) must block pipeline start")
        }
        let cooldown = FlashPipelinePolicy.canStart(operation: .idle, cooldownRemaining: 12.4)
        XCTAssertNotNil(cooldown)
        XCTAssertTrue(cooldown?.contains("13") ?? false, "remaining seconds rounded up")
        XCTAssertNotNil(FlashPipelinePolicy.canStart(operation: .wifi, cooldownRemaining: 5))
    }

    // MARK: - Failure stops and retry

    func testFailureStopsPipelineAndBlocksFurtherTransitions() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        let failure = machine.fail("临时配对超时")
        XCTAssertEqual(failure?.stage, .authenticate)
        XCTAssertEqual(failure?.reason, "临时配对超时")
        XCTAssertEqual(failure?.retryStage, .authenticate)
        XCTAssertEqual(machine.stage, .authenticate)
        XCTAssertFalse(machine.isRunning)
        XCTAssertTrue(machine.isActive)
        XCTAssertNotNil(machine.failure)

        XCTAssertNil(machine.completeCurrent())
        XCTAssertFalse(machine.advance(to: .readWifi))
        XCTAssertNil(machine.fail("again"), "already failed")
        XCTAssertEqual(machine.stage, .authenticate)
    }

    func testRetryPolicyReturnsToSafeStages() {
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .connect), .connect)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .authenticate), .authenticate)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .readWifi), .readWifi)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .joinHotspot), .joinHotspot)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .validateFirmware), .validateFirmware)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .confirm), .validateFirmware)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .flash), .validateFirmware)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .cooldown), .reconnectVerify)
        XCTAssertEqual(FlashPipelinePolicy.retryStage(after: .reconnectVerify), .reconnectVerify)
    }

    func testFlashFailureRetryRequiresFreshValidationAndConfirmation() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.advance(to: .readWifi)
        machine.advance(to: .joinHotspot)
        machine.advance(to: .validateFirmware)
        machine.advance(to: .confirm)
        machine.awaitConfirmation(for: target())
        machine.confirmFlash()
        XCTAssertEqual(machine.stage, .flash)
        XCTAssertTrue(machine.isConfirmed)

        let failure = machine.fail("TCP 断开")
        XCTAssertEqual(failure?.stage, .flash)
        XCTAssertEqual(failure?.retryStage, .validateFirmware)

        XCTAssertTrue(machine.retry())
        XCTAssertEqual(machine.stage, .validateFirmware)
        XCTAssertNil(machine.failure)
        XCTAssertFalse(machine.isConfirmed, "flash retry must re-confirm")
        XCTAssertNil(machine.confirmation)
        XCTAssertEqual(machine.completed, [.connect, .authenticate, .readWifi, .joinHotspot])
        XCTAssertTrue(machine.isRunning)
    }

    func testConfirmFailureRetryRewindsToValidation() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.advance(to: .readWifi)
        machine.advance(to: .joinHotspot)
        machine.advance(to: .validateFirmware)
        machine.advance(to: .confirm)
        machine.awaitConfirmation(for: target())
        machine.fail("目标信息已变更")
        XCTAssertTrue(machine.retry())
        XCTAssertEqual(machine.stage, .validateFirmware)
        XCTAssertNil(machine.confirmation)
    }

    func testRetryOverrideCanRewindFurtherButNeverForward() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.advance(to: .readWifi)
        machine.fail("蓝牙断开")
        XCTAssertFalse(machine.retry(to: .joinHotspot), "cannot retry forward")
        XCTAssertTrue(machine.retry(to: .connect))
        XCTAssertEqual(machine.stage, .connect)
        XCTAssertEqual(machine.completed, [])
    }

    func testRetryAtReconnectStageKeepsPriorCompletedStages() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.advance(to: .readWifi)
        machine.advance(to: .joinHotspot)
        machine.advance(to: .validateFirmware)
        machine.advance(to: .confirm)
        machine.awaitConfirmation(for: target())
        machine.confirmFlash()
        machine.completeCurrent()
        machine.completeCurrent()
        XCTAssertEqual(machine.stage, .reconnectVerify)
        machine.fail("未读到 TFT 版本")
        XCTAssertTrue(machine.retry())
        XCTAssertEqual(machine.stage, .reconnectVerify)
        XCTAssertEqual(machine.completed, Set(FlashPipelineStage.allCases.prefix(8)))
    }

    func testCancelResetsEverything() {
        var machine = FlashPipelineMachine()
        machine.start()
        machine.advance(to: .authenticate)
        machine.fail("x")
        machine.cancel()
        XCTAssertNil(machine.stage)
        XCTAssertNil(machine.failure)
        XCTAssertNil(machine.confirmation)
        XCTAssertFalse(machine.confirmed)
        XCTAssertFalse(machine.finished)
        XCTAssertFalse(machine.isActive)
        XCTAssertTrue(machine.completed.isEmpty)
        XCTAssertTrue(machine.start(), "can start fresh after cancel")
    }

    func testStartIsAllowedAfterCompletion() {
        var machine = FlashPipelineMachine()
        machine.start()
        for stage in [FlashPipelineStage.authenticate, .readWifi, .joinHotspot, .validateFirmware, .confirm] {
            XCTAssertTrue(machine.advance(to: stage))
        }
        XCTAssertTrue(machine.awaitConfirmation(for: target()))
        XCTAssertTrue(machine.confirmFlash())
        XCTAssertEqual(machine.completeCurrent(), .cooldown)
        XCTAssertEqual(machine.completeCurrent(), .reconnectVerify)
        XCTAssertNil(machine.completeCurrent())
        XCTAssertTrue(machine.finished)
        XCTAssertTrue(machine.start())
        XCTAssertEqual(machine.stage, .connect)
        XCTAssertFalse(machine.finished)
        XCTAssertTrue(machine.completed.isEmpty)
    }
}

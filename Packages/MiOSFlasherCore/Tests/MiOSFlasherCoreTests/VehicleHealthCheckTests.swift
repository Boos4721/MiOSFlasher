import XCTest
@testable import MiOSFlasherCore

final class VehicleHealthCheckTests: XCTestCase {
    private func greenInput(purpose: VehicleHealthPurpose = .firmwareFlash) -> VehicleHealthInput {
        VehicleHealthInput(purpose: purpose,
                           tftVersionRaw: NinebotVersion.tft215Raw,
                           batteryPercent: 78,
                           rssi: -52,
                           connectedSN: "2PDE1234567890",
                           targetSN: "2PDE1234567890",
                           activeSlot: 3,
                           activeSlotTitle: "EVA 战术蜂窝",
                           charging: true)
    }

    private func item(_ report: VehicleHealthReport, _ kind: VehicleHealthItemKind) -> VehicleHealthItem {
        report.items.first(where: { $0.kind == kind })!
    }

    func testAllGreenReportPassesWithoutConfirmation() {
        let report = VehicleHealthEvaluator.evaluate(greenInput(), now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(report.verdict, .ok)
        XCTAssertTrue(report.canProceedDirectly)
        XCTAssertFalse(report.isBlocked)
        XCTAssertFalse(report.requiresExplicitConfirmation)
        XCTAssertEqual(report.items.count, 6)
        XCTAssertEqual(report.verifiedCount, 6)
        XCTAssertFalse(report.hasUnverifiedItems)
        XCTAssertEqual(report.createdAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(item(report, .tftVersion).detail, "2.5.15 (0x025F)")
        XCTAssertEqual(item(report, .battery).detail, "78%")
        XCTAssertEqual(item(report, .activeSlot).detail, "槽位 #3 · EVA 战术蜂窝")
        XCTAssertEqual(item(report, .charging).detail, "充电中")
        XCTAssertEqual(report.summary, "正常 6 · 警告 0 · 未验证 0 · 异常 0")
    }

    // MARK: TFT version gate

    func testWrongTFTVersionIsHardBlockForBothPurposes() {
        for purpose in [VehicleHealthPurpose.firmwareFlash, .themeEnable] {
            var input = greenInput(purpose: purpose)
            input.tftVersionRaw = 0x0250
            let report = VehicleHealthEvaluator.evaluate(input)
            let tft = item(report, .tftVersion)
            XCTAssertEqual(tft.status, .abnormal)
            XCTAssertTrue(tft.hardBlock)
            XCTAssertTrue(tft.detail.contains("2.5.0"))
            XCTAssertTrue(report.isBlocked)
            XCTAssertEqual(report.blockingReasons.count, 1)
            XCTAssertTrue(report.blockingReasons[0].contains("2.5.15"))
        }
    }

    func testMissingTFTVersionIsUnverifiedAndNeverBlocks() {
        var input = greenInput()
        input.tftVersionRaw = nil
        let report = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(report, .tftVersion).status, .unverified)
        XCTAssertFalse(report.isBlocked)
        XCTAssertEqual(report.verdict, .warning(["TFT 固件版本：未验证：未读到 TFT 版本寄存器"]))
        XCTAssertTrue(report.requiresExplicitConfirmation)
    }

    // MARK: Battery

    func testBatteryCriticalOnlyBlocksFirmwareFlash() {
        var flash = greenInput(purpose: .firmwareFlash)
        flash.batteryPercent = 9.9
        let blocked = VehicleHealthEvaluator.evaluate(flash)
        XCTAssertEqual(item(blocked, .battery).status, .abnormal)
        XCTAssertTrue(item(blocked, .battery).detail.contains("低于 10%"))
        XCTAssertTrue(blocked.isBlocked)

        var theme = greenInput(purpose: .themeEnable)
        theme.batteryPercent = 5
        let notBlocked = VehicleHealthEvaluator.evaluate(theme)
        XCTAssertEqual(item(notBlocked, .battery).status, .warning, "battery <10% is a hard block only for firmware flash")
        XCTAssertFalse(notBlocked.isBlocked)
        XCTAssertTrue(notBlocked.requiresExplicitConfirmation)
    }

    func testBatteryWarningBandAndOK() {
        var low = greenInput()
        low.batteryPercent = 10
        let atTen = VehicleHealthEvaluator.evaluate(low)
        XCTAssertEqual(item(atTen, .battery).status, .warning)
        XCTAssertFalse(atTen.isBlocked)

        low.batteryPercent = 19.5
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(low), .battery).status, .warning)

        low.batteryPercent = 20
        let atTwenty = VehicleHealthEvaluator.evaluate(low)
        XCTAssertEqual(item(atTwenty, .battery).status, .ok)
        XCTAssertFalse(atTwenty.requiresExplicitConfirmation)
    }

    func testBatteryZeroWithMeteringAbsentIsWarningNotBlock() {
        // 换电车型：无计量模块，电量寄存器读 0%，其他寄存器正常应答。
        var flash = greenInput(purpose: .firmwareFlash)
        flash.batteryPercent = 0
        let report = VehicleHealthEvaluator.evaluate(flash)
        XCTAssertEqual(item(report, .battery).status, .warning)
        XCTAssertTrue(item(report, .battery).detail.contains("未检测到电量计量（换电车型）"))
        XCTAssertTrue(item(report, .battery).detail.contains("请自行确认电量充足"))
        XCTAssertFalse(item(report, .battery).isBlocking)
        XCTAssertFalse(report.isBlocked, "no-metering 0% must not hard-block the flash")
        XCTAssertTrue(report.requiresExplicitConfirmation, "swap-battery warning still needs explicit confirmation")

        var theme = greenInput(purpose: .themeEnable)
        theme.batteryPercent = 0
        let themeReport = VehicleHealthEvaluator.evaluate(theme)
        XCTAssertEqual(item(themeReport, .battery).status, .warning)
        XCTAssertTrue(item(themeReport, .battery).detail.contains("换电车型"))
        XCTAssertFalse(themeReport.isBlocked)
    }

    func testBatteryZeroWithoutOtherResponsesStillWarnsNotBlocks() {
        var input = VehicleHealthInput(purpose: .firmwareFlash, batteryPercent: 0)
        input.charging = nil
        let report = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(report, .battery).status, .warning)
        XCTAssertTrue(item(report, .battery).detail.contains("无法确认计量状态"))
        XCTAssertFalse(report.isBlocked)
    }

    func testMeteredBatteryFivePercentStillHardBlocksFlash() {
        var flash = greenInput(purpose: .firmwareFlash)
        flash.batteryPercent = 5
        let blocked = VehicleHealthEvaluator.evaluate(flash)
        XCTAssertEqual(item(blocked, .battery).status, .abnormal)
        XCTAssertTrue(item(blocked, .battery).detail.contains("低于 10%"))
        XCTAssertTrue(item(blocked, .battery).isBlocking)
        XCTAssertTrue(blocked.isBlocked)
    }

    func testMeteredBatteryFiftyPercentIsOK() {
        var flash = greenInput(purpose: .firmwareFlash)
        flash.batteryPercent = 50
        let report = VehicleHealthEvaluator.evaluate(flash)
        XCTAssertEqual(item(report, .battery).status, .ok)
        XCTAssertEqual(item(report, .battery).detail, "50%")
        XCTAssertFalse(report.isBlocked)
    }

    func testBatteryNilIsUnverified() {
        var input = greenInput()
        input.batteryPercent = nil
        let report = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(report, .battery).status, .unverified)
        XCTAssertFalse(report.isBlocked)
        XCTAssertTrue(report.requiresExplicitConfirmation)
    }

    // MARK: BLE link quality

    func testRSSIThresholdsNeverBlock() {
        var input = greenInput()
        input.rssi = -70
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .linkQuality).status, .ok)
        input.rssi = -71
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .linkQuality).status, .warning)
        input.rssi = -85
        let weak = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(weak, .linkQuality).status, .warning)
        XCTAssertTrue(item(weak, .linkQuality).detail.contains("很弱"))
        XCTAssertFalse(weak.isBlocked)

        input.rssi = nil
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .linkQuality).status, .unverified)
    }

    // MARK: SN match

    func testSNMismatchIsHardBlockAndMissingSNIsUnverified() {
        var input = greenInput()
        input.connectedSN = "2PDE1234567890"
        input.targetSN = "2PDE0000000000"
        let mismatch = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(mismatch, .serialMatch).status, .abnormal)
        XCTAssertTrue(mismatch.isBlocked)
        XCTAssertTrue(item(mismatch, .serialMatch).detail.contains("不一致"))

        // Case / whitespace normalisation still matches.
        input.targetSN = "  2pde1234567890 "
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .serialMatch).status, .ok)

        // Missing either side is unverified, not blocked.
        input.targetSN = nil
        let missing = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(missing, .serialMatch).status, .unverified)
        XCTAssertFalse(missing.isBlocked)
        input.connectedSN = "   "
        input.targetSN = "2PDE1234567890"
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .serialMatch).status, .unverified)
    }

    // MARK: Active slot + charging

    func testActiveSlotBuiltinAndUnverified() {
        var input = greenInput()
        input.activeSlot = MthClient.builtinSlot
        input.activeSlotTitle = "ignored"
        let builtin = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(builtin, .activeSlot).status, .ok)
        XCTAssertEqual(item(builtin, .activeSlot).detail, "内置默认主题")

        input.activeSlot = 2
        input.activeSlotTitle = ""
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .activeSlot).detail, "槽位 #2")

        input.activeSlot = nil
        let unverified = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(unverified, .activeSlot).status, .unverified)
        XCTAssertFalse(unverified.isBlocked)
    }

    func testChargingWarningOnlyForFirmwareFlash() {
        var flash = greenInput(purpose: .firmwareFlash)
        flash.charging = false
        let flashReport = VehicleHealthEvaluator.evaluate(flash)
        XCTAssertEqual(item(flashReport, .charging).status, .warning)
        XCTAssertFalse(flashReport.isBlocked)

        var theme = greenInput(purpose: .themeEnable)
        theme.charging = false
        let themeReport = VehicleHealthEvaluator.evaluate(theme)
        XCTAssertEqual(item(themeReport, .charging).status, .ok)

        theme.charging = nil
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(theme), .charging).status, .unverified)
    }

    // MARK: Unverified handling + combined verdicts + logs

    func testAllUnverifiedRequiresExplicitConfirmationButNeverBlocks() {
        let report = VehicleHealthEvaluator.evaluate(VehicleHealthInput(purpose: .firmwareFlash))
        XCTAssertFalse(report.isBlocked)
        XCTAssertTrue(report.requiresExplicitConfirmation)
        XCTAssertEqual(report.items.count, 6)
        XCTAssertTrue(report.items.allSatisfy { $0.status == .unverified })
        XCTAssertTrue(report.hasUnverifiedItems)
        XCTAssertEqual(report.verifiedCount, 0)
        if case .warning(let reasons) = report.verdict {
            XCTAssertEqual(reasons.count, 6)
        } else {
            XCTFail("expected warning verdict")
        }
    }

    func testBlockDominatesWarningsAndUnverified() {
        var input = greenInput()
        input.connectedSN = "2PDE0000000000"
        input.batteryPercent = 15
        input.rssi = nil
        let report = VehicleHealthEvaluator.evaluate(input)
        XCTAssertTrue(report.isBlocked)
        XCTAssertEqual(report.blockingReasons.count, 1)
        XCTAssertTrue(report.blockingReasons[0].contains("SN 一致性"))
        // Every item is still reported so the checklist is complete.
        XCTAssertEqual(item(report, .battery).status, .warning)
        XCTAssertEqual(item(report, .linkQuality).status, .unverified)
    }

    func testLogLinesIncludeVerdictItemsAndReasons() {
        var input = greenInput()
        input.tftVersionRaw = 0x024F
        let report = VehicleHealthEvaluator.evaluate(input)
        let lines = report.logLines()
        XCTAssertTrue(lines[0].contains("[刷前体检] 结论: 阻止"))
        XCTAssertTrue(lines[0].contains("异常 1"))
        XCTAssertTrue(lines.contains { $0.contains("[刷前体检] TFT版本 [异常]") })
        XCTAssertTrue(lines.contains { $0.contains("[刷前体检] SN一致性 [正常]") })
        XCTAssertTrue(lines.contains { $0.contains("[刷前体检] 阻止原因: TFT 固件版本") })

        let themeReport = VehicleHealthEvaluator.evaluate(greenInput(purpose: .themeEnable))
        XCTAssertTrue(themeReport.logLines()[0].contains("[启用前体检]"))
        let warningReport = VehicleHealthEvaluator.evaluate(VehicleHealthInput(purpose: .themeEnable))
        XCTAssertTrue(warningReport.logLines().contains { $0.contains("需确认") })
    }
}

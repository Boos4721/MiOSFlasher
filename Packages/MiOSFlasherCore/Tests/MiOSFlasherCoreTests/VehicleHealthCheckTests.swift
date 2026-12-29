import XCTest
@testable import MiOSFlasherCore

final class VehicleHealthCheckTests: XCTestCase {
    private func greenInput(purpose: VehicleHealthPurpose = .firmwareFlash) -> VehicleHealthInput {
        VehicleHealthInput(purpose: purpose,
                           tftVersionRaw: NinebotVersion.tft215Raw,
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
        XCTAssertEqual(report.items.count, 5)
        XCTAssertEqual(report.verifiedCount, 5)
        XCTAssertFalse(report.hasUnverifiedItems)
        XCTAssertEqual(report.createdAt, Date(timeIntervalSince1970: 100))
        XCTAssertTrue(item(report, .tftVersion).detail.hasPrefix("2.5.15 (0x025F)"))
        XCTAssertTrue(item(report, .tftVersion).detail.contains("A/B"))
        XCTAssertEqual(item(report, .activeSlot).detail, "槽位 #3 · EVA 战术蜂窝")
        XCTAssertEqual(item(report, .charging).detail, "充电中")
        XCTAssertEqual(report.summary, "正常 5 · 警告 0 · 未验证 0 · 异常 0")
        XCTAssertEqual(report.items.map(\.kind),
                       [.tftVersion, .linkQuality, .serialMatch, .activeSlot, .charging])
        XCTAssertFalse(report.items.contains { $0.title.contains("电量") })
    }

    // MARK: TFT version gate

    func testCrossVersionFlashStrongWarningAndThemeStillBlocks() {
        // 固件刷写：2.5.12 升级与 2.7.0 降级到 2.5.15 均为强警告需二次确认，不硬阻止
        for raw in [0x025C, 0x0270] {
            var input = greenInput(purpose: .firmwareFlash)
            input.tftVersionRaw = raw
            input.targetFirmwareVersionRaw = FirmwareValidator.tft215FirmwareVersion
            let report = VehicleHealthEvaluator.evaluate(input)
            let tft = item(report, .tftVersion)
            XCTAssertEqual(tft.status, .warning)
            XCTAssertFalse(tft.hardBlock)
            XCTAssertTrue(tft.detail.contains("强警告"), tft.detail)
            XCTAssertTrue(tft.detail.contains("保持供电"), tft.detail)
            XCTAssertTrue(tft.detail.contains("A/B"), tft.detail)
            XCTAssertFalse(report.isBlocked)
            XCTAssertTrue(report.requiresExplicitConfirmation)
        }
        // 主题启用：非 2.5.15 仍硬阻止
        var theme = greenInput(purpose: .themeEnable)
        theme.tftVersionRaw = 0x025C
        let themeReport = VehicleHealthEvaluator.evaluate(theme)
        XCTAssertEqual(item(themeReport, .tftVersion).status, .abnormal)
        XCTAssertTrue(themeReport.isBlocked)
        // 未知目标包版本且当前非 2.5.15：硬阻止
        var unknown = greenInput(purpose: .firmwareFlash)
        unknown.tftVersionRaw = 0x025C
        XCTAssertTrue(VehicleHealthEvaluator.evaluate(unknown).isBlocked)
        // A/B 激活显示
        for (active, target) in [(TftPartition.a, "目标 B"), (TftPartition.b, "目标 A")] {
            var input = greenInput(purpose: .firmwareFlash)
            input.activePartition = active
            let detail = item(VehicleHealthEvaluator.evaluate(input), .tftVersion).detail
            XCTAssertTrue(detail.contains(target), detail)
        }
    }

    func testMissingTFTVersionIsUnverifiedAndNeverBlocks() {
        var input = greenInput()
        input.tftVersionRaw = nil
        let report = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(report, .tftVersion).status, .unverified)
        XCTAssertFalse(report.isBlocked)
        XCTAssertEqual(report.verdict, .warning(["TFT 固件版本：未验证：未读到有效的 TFT 版本寄存器"]))
        XCTAssertTrue(report.requiresExplicitConfirmation)
    }

    // MARK: Battery removed (build46)

    func testBatteryIsNotCheckedForEitherPurpose() {
        // Pure 真机: 实际电量 89% 被误读为 9% 并硬阻止刷机，指示去掉电量检测。
        for purpose in [VehicleHealthPurpose.firmwareFlash, .themeEnable] {
            let report = VehicleHealthEvaluator.evaluate(greenInput(purpose: purpose))
            XCTAssertEqual(report.items.count, 5)
            XCTAssertFalse(report.items.contains { $0.title.contains("电量") })
            XCTAssertFalse(report.blockingReasons.contains { $0.contains("电量") })
            XCTAssertFalse(report.warningReasons.contains { $0.contains("电量") })
            XCTAssertFalse(report.isBlocked)
            XCTAssertFalse(report.logLines().contains { $0.contains("车辆电量") })
        }
        XCTAssertEqual(VehicleHealthItemKind.allCases.count, 5)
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

    func testSNMismatchAndNotConnectedAreHardBlocks() {
        var input = greenInput()
        input.connectedSN = "2PDE1234567890"
        input.targetSN = "2PDE0000000000"
        let mismatch = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(mismatch, .serialMatch).status, .abnormal)
        XCTAssertTrue(mismatch.isBlocked)
        XCTAssertTrue(item(mismatch, .serialMatch).detail.contains("不一致"))

        input.targetSN = "  2pde1234567890 "
        XCTAssertEqual(item(VehicleHealthEvaluator.evaluate(input), .serialMatch).status, .ok)

        input.targetSN = nil
        let missing = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(missing, .serialMatch).status, .unverified)
        XCTAssertFalse(missing.isBlocked)
        // Not connected at all: hard block (build61, Pure: 没连车还能一键刷入主题)。
        input.connectedSN = "   "
        input.targetSN = "2PDE1234567890"
        let disconnected = VehicleHealthEvaluator.evaluate(input)
        XCTAssertEqual(item(disconnected, .serialMatch).status, .abnormal)
        XCTAssertTrue(disconnected.isBlocked)
        input.connectedSN = nil
        input.targetSN = nil
        XCTAssertTrue(VehicleHealthEvaluator.evaluate(input).isBlocked)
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

    func testAllUnverifiedBlocksBecauseNotConnected() {
        // build61: 全未验证意味着没连车，SN 项硬阻止，其余项仍未验证；不再是可确认放行的警告。
        let report = VehicleHealthEvaluator.evaluate(VehicleHealthInput(purpose: .firmwareFlash))
        XCTAssertTrue(report.isBlocked)
        XCTAssertEqual(report.items.count, 5)
        XCTAssertEqual(item(report, .serialMatch).status, .abnormal)
        XCTAssertTrue(report.items.filter { $0.kind != .serialMatch }
            .allSatisfy { $0.status == .unverified })
        XCTAssertTrue(report.hasUnverifiedItems)
        XCTAssertEqual(report.verifiedCount, 1)
        XCTAssertEqual(report.blockingReasons.count, 1)
        XCTAssertTrue(report.blockingReasons[0].contains("未连接车辆"))
    }

    func testBlockDominatesWarningsAndUnverified() {
        var input = greenInput()
        input.connectedSN = "2PDE0000000000"
        input.rssi = nil
        input.charging = false
        let report = VehicleHealthEvaluator.evaluate(input)
        XCTAssertTrue(report.isBlocked)
        XCTAssertEqual(report.blockingReasons.count, 1)
        XCTAssertTrue(report.blockingReasons[0].contains("SN 一致性"))
        XCTAssertEqual(item(report, .charging).status, .warning)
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
        var warningInput = greenInput(purpose: .themeEnable)
        warningInput.rssi = nil
        let warningReport = VehicleHealthEvaluator.evaluate(warningInput)
        XCTAssertTrue(warningReport.logLines().contains { $0.contains("需确认") })
    }
}

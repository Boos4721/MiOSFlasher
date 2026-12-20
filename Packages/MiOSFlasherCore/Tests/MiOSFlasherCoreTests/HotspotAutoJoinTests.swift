import XCTest
@testable import MiOSFlasherCore

final class HotspotAutoJoinTests: XCTestCase {
    func testStoreDefaultsOnAndPersistsToggle() {
        let suite = "HotspotAutoJoinTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HotspotAutoJoinStore(defaults: defaults)
        XCTAssertTrue(store.autoJoinEnabled, "默认开启自动连接热点")
        store.autoJoinEnabled = false
        XCTAssertFalse(store.autoJoinEnabled)
        let reloaded = HotspotAutoJoinStore(defaults: defaults)
        XCTAssertFalse(reloaded.autoJoinEnabled)
        reloaded.autoJoinEnabled = true
        XCTAssertTrue(store.autoJoinEnabled)
    }

    func testMachineProgressesReadToReadyWhenEnabled() {
        var machine = HotspotAutoJoinMachine()
        XCTAssertEqual(machine.stage, .idle)
        XCTAssertTrue(machine.parametersRead(autoJoinEnabled: true))
        XCTAssertEqual(machine.stage, .parametersRead)
        machine.beginConnecting()
        XCTAssertEqual(machine.stage, .connecting)
        machine.beginVerifying()
        XCTAssertEqual(machine.stage, .verifying)
        machine.reachable()
        XCTAssertEqual(machine.stage, .ready)
        XCTAssertNil(machine.failure)
        XCTAssertFalse(machine.manualPollingActive)
        XCTAssertFalse(machine.showsFallbackGuidance)
    }

    func testDisabledAutoJoinStaysAtParametersReadUntilManualJoin() {
        var machine = HotspotAutoJoinMachine()
        XCTAssertFalse(machine.parametersRead(autoJoinEnabled: false))
        XCTAssertEqual(machine.stage, .parametersRead)
        machine.beginConnecting()
        machine.beginVerifying()
        machine.reachable()
        XCTAssertEqual(machine.stage, .ready)
    }

    func testFallbackThenManualConnectionReachesVerifyingAndReady() {
        var machine = HotspotAutoJoinMachine()
        machine.parametersRead(autoJoinEnabled: true)
        machine.beginConnecting()
        machine.enterFallback(.entitlementUnavailable)
        XCTAssertEqual(machine.stage, .fallback)
        XCTAssertEqual(machine.failure, .entitlementUnavailable)
        XCTAssertTrue(machine.manualPollingActive)
        XCTAssertTrue(machine.showsFallbackGuidance)
        machine.manualConnectionDetected()
        XCTAssertEqual(machine.stage, .verifying)
        XCTAssertTrue(machine.manualPollingActive)
        machine.reachable()
        XCTAssertEqual(machine.stage, .ready)
        XCTAssertNil(machine.failure)
        XCTAssertFalse(machine.manualPollingActive)
    }

    func testFallbackPollingTimeoutMovesToFailedAndKeepsGuidance() {
        var machine = HotspotAutoJoinMachine()
        machine.parametersRead(autoJoinEnabled: true)
        machine.beginConnecting()
        machine.enterFallback(.wrongSubnet)
        machine.manualPollingTimedOut(.wrongSubnet)
        XCTAssertEqual(machine.stage, .failed)
        XCTAssertEqual(machine.failure, .wrongSubnet)
        XCTAssertFalse(machine.manualPollingActive)
        XCTAssertTrue(machine.showsFallbackGuidance)
        machine.reset()
        XCTAssertEqual(machine.stage, .idle)
        XCTAssertNil(machine.failure)
    }

    func testClassifyApplyErrorsPerBranch() {
        XCTAssertEqual(HotspotJoinClassifier.classifyApply(domain: HotspotJoinClassifier.hotspotErrorDomain,
                                                           code: 8,
                                                           message: "internal error"),
                       .entitlementUnavailable, "缺少 HotspotConfiguration entitlement (code 8)")
        XCTAssertEqual(HotspotJoinClassifier.classifyApply(domain: HotspotJoinClassifier.timeoutErrorDomain,
                                                           code: 1,
                                                           message: "系统 30 秒内未返回加入结果"),
                       .timeout)
        XCTAssertEqual(HotspotJoinClassifier.classifyApply(domain: HotspotJoinClassifier.hotspotErrorDomain,
                                                           code: 13,
                                                           message: "already associated"),
                       .applied)
        XCTAssertEqual(HotspotJoinClassifier.classifyApply(domain: HotspotJoinClassifier.hotspotErrorDomain,
                                                           code: 7,
                                                           message: "user denied"),
                       .userDenied)
        XCTAssertEqual(HotspotJoinClassifier.classifyApply(domain: "OtherDomain",
                                                           code: 42,
                                                           message: "missing entitlement for HotspotConfiguration"),
                       .entitlementUnavailable)
        if case .other = HotspotJoinClassifier.classifyApply(domain: HotspotJoinClassifier.hotspotErrorDomain,
                                                            code: 0,
                                                            message: "配置无效") {
            // expected
        } else {
            XCTFail("config invalid should classify as other")
        }
    }

    func testClassifyLinkAndTimeoutBranches() {
        XCTAssertEqual(HotspotJoinClassifier.classifyLink(wifiAddress: nil, host: "192.168.1.1", reachable: true),
                       .applied)
        XCTAssertNil(HotspotJoinClassifier.classifyLink(wifiAddress: nil, host: "192.168.1.1", reachable: false))
        XCTAssertNil(HotspotJoinClassifier.classifyLink(wifiAddress: "192.168.1.23", host: "192.168.1.1", reachable: false),
                     "同网段但端口未通仍需继续探测")
        XCTAssertEqual(HotspotJoinClassifier.classifyLink(wifiAddress: "192.168.8.23", host: "192.168.1.1", reachable: false),
                       .wrongSubnet)
        XCTAssertEqual(HotspotJoinClassifier.classifyTimeout(wifiAddress: "192.168.8.23", host: "192.168.1.1"),
                       .wrongSubnet)
        XCTAssertEqual(HotspotJoinClassifier.classifyTimeout(wifiAddress: nil, host: "192.168.1.1"),
                       .timeout)
        XCTAssertEqual(HotspotJoinClassifier.classifyTimeout(wifiAddress: "192.168.1.23",
                                                             host: "192.168.1.1",
                                                             portUnreachable: true),
                       .portUnreachable)
    }

    func testPolicyAutoJoinEligibility() {
        XCTAssertTrue(HotspotAutoJoinPolicy.shouldAutoJoin(enabled: true, ssid: "Ninebot-TFT", host: "192.168.1.1", port: 16868))
        XCTAssertFalse(HotspotAutoJoinPolicy.shouldAutoJoin(enabled: false, ssid: "Ninebot-TFT", host: "192.168.1.1", port: 16868))
        XCTAssertFalse(HotspotAutoJoinPolicy.shouldAutoJoin(enabled: true, ssid: "  ", host: "192.168.1.1", port: 16868))
        XCTAssertFalse(HotspotAutoJoinPolicy.shouldAutoJoin(enabled: true, ssid: "Ninebot-TFT", host: "999.1.1.1", port: 16868))
        XCTAssertFalse(HotspotAutoJoinPolicy.shouldAutoJoin(enabled: true, ssid: "Ninebot-TFT", host: "192.168.1.1", port: 0))
        XCTAssertEqual(HotspotAutoJoinPolicy.fallbackPollTimeout, 45)
    }
}

import XCTest
@testable import MiOSFlasherCore

final class PairingMethodPolicyTests: XCTestCase {
    // MARK: 偏好持久化解析

    func testResolvePreferenceDefaultsToSavedKeyLogin() {
        XCTAssertEqual(PairingMethodPolicy.resolvePreference(rawValue: nil), .savedKeyLogin)
        XCTAssertEqual(PairingMethodPolicy.resolvePreference(rawValue: ""), .savedKeyLogin)
        XCTAssertEqual(PairingMethodPolicy.resolvePreference(rawValue: "unknown"), .savedKeyLogin)
    }

    func testResolvePreferenceRoundTripsRawValues() {
        for method in PairingMethod.allCases {
            XCTAssertEqual(PairingMethodPolicy.resolvePreference(rawValue: method.rawValue), method)
        }
        XCTAssertEqual(PairingMethodPolicy.resolvePreference(rawValue: "temporaryPairing"), .temporaryPairing)
        XCTAssertEqual(PairingMethodPolicy.resolvePreference(rawValue: "savedKeyLogin"), .savedKeyLogin)
    }

    func testPreferenceAfterTemporaryPairingSuccessIsSavedKeyLogin() {
        XCTAssertEqual(PairingMethodPolicy.preferenceAfterTemporaryPairingSuccess, .savedKeyLogin)
    }

    // MARK: 可用性

    func testSavedKeyLoginAvailableOnlyWhenAllConditionsMet() {
        XCTAssertTrue(PairingMethodPolicy.canUseSavedKeyLogin(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: true, authenticated: false))
        XCTAssertNil(PairingMethodPolicy.savedKeyLoginUnavailableReason(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: true, authenticated: false))

        // 未识别车辆
        XCTAssertFalse(PairingMethodPolicy.canUseSavedKeyLogin(
            identityRecognized: false, vehicleSavedKey: true, hasLocalKey: true, authenticated: false))
        // 车辆未保存密钥
        XCTAssertFalse(PairingMethodPolicy.canUseSavedKeyLogin(
            identityRecognized: true, vehicleSavedKey: false, hasLocalKey: true, authenticated: false))
        // 本机无密钥
        XCTAssertFalse(PairingMethodPolicy.canUseSavedKeyLogin(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: false, authenticated: false))
        // 已认证
        XCTAssertFalse(PairingMethodPolicy.canUseSavedKeyLogin(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: true, authenticated: true))
    }

    func testSavedKeyLoginUnavailableReasonsGuideToTemporaryPairing() {
        let noVehicleKey = PairingMethodPolicy.savedKeyLoginUnavailableReason(
            identityRecognized: true, vehicleSavedKey: false, hasLocalKey: true, authenticated: false)
        XCTAssertTrue(noVehicleKey?.contains("临时配对") ?? false)

        let noLocalKey = PairingMethodPolicy.savedKeyLoginUnavailableReason(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: false, authenticated: false)
        XCTAssertTrue(noLocalKey?.contains("临时配对") ?? false)

        let notRecognized = PairingMethodPolicy.savedKeyLoginUnavailableReason(
            identityRecognized: false, vehicleSavedKey: false, hasLocalKey: false, authenticated: false)
        XCTAssertTrue(notRecognized?.contains("连接车辆") ?? false)

        let authenticated = PairingMethodPolicy.savedKeyLoginUnavailableReason(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: true, authenticated: true)
        XCTAssertTrue(authenticated?.contains("已完成认证") ?? false)
    }

    func testTemporaryPairingAvailability() {
        XCTAssertTrue(PairingMethodPolicy.canUseTemporaryPairing(identityRecognized: true, authenticated: false))
        XCTAssertFalse(PairingMethodPolicy.canUseTemporaryPairing(identityRecognized: false, authenticated: false))
        XCTAssertFalse(PairingMethodPolicy.canUseTemporaryPairing(identityRecognized: true, authenticated: true))
        XCTAssertNotNil(PairingMethodPolicy.temporaryPairingUnavailableReason(
            identityRecognized: false, authenticated: false))
        XCTAssertNil(PairingMethodPolicy.temporaryPairingUnavailableReason(
            identityRecognized: true, authenticated: false))
    }

    // MARK: 推荐方式与自动登录

    func testRecommendedMethodPrefersSavedKeyLoginWhenAvailable() {
        XCTAssertEqual(PairingMethodPolicy.recommendedMethod(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: true, authenticated: false),
            .savedKeyLogin)
        XCTAssertEqual(PairingMethodPolicy.recommendedMethod(
            identityRecognized: true, vehicleSavedKey: false, hasLocalKey: true, authenticated: false),
            .temporaryPairing)
        XCTAssertEqual(PairingMethodPolicy.recommendedMethod(
            identityRecognized: true, vehicleSavedKey: true, hasLocalKey: false, authenticated: false),
            .temporaryPairing)
        XCTAssertEqual(PairingMethodPolicy.recommendedMethod(
            identityRecognized: false, vehicleSavedKey: false, hasLocalKey: false, authenticated: false),
            .temporaryPairing)
    }

    func testAutoLoginOnlyWhenPreferenceIsSavedKeyLogin() {
        // 默认偏好（本机密钥登录）+ 条件齐：自动登录，保持既有行为。
        XCTAssertTrue(PairingMethodPolicy.shouldAutoLoginOnIdentity(
            preference: .savedKeyLogin, identityRecognized: true,
            vehicleSavedKey: true, hasLocalKey: true, authenticated: false))
        // 选临时配对：连接后不自动登录，等手动。
        XCTAssertFalse(PairingMethodPolicy.shouldAutoLoginOnIdentity(
            preference: .temporaryPairing, identityRecognized: true,
            vehicleSavedKey: true, hasLocalKey: true, authenticated: false))
        // 偏好本机密钥但条件不齐：不自动登录。
        XCTAssertFalse(PairingMethodPolicy.shouldAutoLoginOnIdentity(
            preference: .savedKeyLogin, identityRecognized: true,
            vehicleSavedKey: true, hasLocalKey: false, authenticated: false))
        XCTAssertFalse(PairingMethodPolicy.shouldAutoLoginOnIdentity(
            preference: .savedKeyLogin, identityRecognized: true,
            vehicleSavedKey: false, hasLocalKey: true, authenticated: false))
    }

    // MARK: 手动重试

    func testManualRetryOnlyForTimeoutAndUnknown() {
        XCTAssertEqual(PairingMethodPolicy.manualRetryDelayMilliseconds, 500)
        XCTAssertTrue(PairingMethodPolicy.shouldRetryManualSavedKeyLogin(
            after: NinebotError.timeout("BLE 响应超时")))
        XCTAssertTrue(PairingMethodPolicy.shouldRetryManualSavedKeyLogin(
            after: NinebotError.validation("bad")))
        XCTAssertTrue(PairingMethodPolicy.shouldRetryManualSavedKeyLogin(
            after: NSError(domain: "test", code: 1)))
        XCTAssertFalse(PairingMethodPolicy.shouldRetryManualSavedKeyLogin(
            after: NinebotError.rejected("车辆拒绝密钥认证")))
        XCTAssertFalse(PairingMethodPolicy.shouldRetryManualSavedKeyLogin(
            after: NinebotError.crypto("本机已存密钥已过期（MAC 不匹配）")))
        XCTAssertFalse(PairingMethodPolicy.shouldRetryManualSavedKeyLogin(
            after: NinebotError.transport("车辆蓝牙已断开")))
    }

    // MARK: 失败回退与删密钥分类

    func testKeyInvalidFailureDeletesKeyAndGuidesToTemporaryPairing() {
        for error in [NinebotError.rejected("车辆拒绝密钥认证"),
                      NinebotError.crypto("本机已存密钥已过期（MAC 不匹配）")] {
            let guidance = PairingMethodPolicy.failureGuidance(for: error)
            XCTAssertEqual(guidance.fallbackMethod, .temporaryPairing)
            XCTAssertTrue(guidance.shouldDeleteSavedKey)
            XCTAssertTrue(guidance.statusText.contains("临时配对"))
            XCTAssertTrue(guidance.statusText.contains("清除无效密钥"))
        }
    }

    func testTimeoutAndTransportFailuresKeepKeyAndGuideToTemporaryPairing() {
        let errors: [Error] = [NinebotError.timeout("BLE 响应超时"),
                               NinebotError.transport("车辆蓝牙已断开"),
                               NinebotError.validation("bad"),
                               NSError(domain: "test", code: 2)]
        for error in errors {
            let guidance = PairingMethodPolicy.failureGuidance(for: error)
            XCTAssertEqual(guidance.fallbackMethod, .temporaryPairing)
            XCTAssertFalse(guidance.shouldDeleteSavedKey)
            XCTAssertTrue(guidance.statusText.contains("保留"))
            XCTAssertTrue(guidance.statusText.contains("临时配对"))
        }
    }

    func testMethodTitles() {
        XCTAssertEqual(PairingMethod.savedKeyLogin.title, "使用本机密钥登录")
        XCTAssertEqual(PairingMethod.temporaryPairing.title, "临时配对")
        XCTAssertEqual(PairingMethod.allCases.count, 2)
    }
}

import XCTest
@testable import MiOSFlasherCore

final class AutoLoginPolicyTests: XCTestCase {
    func testCryptoMacMismatchDeletesSavedKey() {
        let error = NinebotError.crypto("本机已存密钥已过期（MAC 不匹配）")
        XCTAssertEqual(AutoLoginPolicy.classify(error), .keyInvalid)
        XCTAssertTrue(AutoLoginPolicy.shouldDeleteSavedKey(for: error))
    }

    func testCryptoNonMacErrorKeepsSavedKey() {
        for message in ["session not established", "counter out of range", "frame too short"] {
            let error = NinebotError.crypto(message)
            XCTAssertEqual(AutoLoginPolicy.classify(error), .other, message)
            XCTAssertFalse(AutoLoginPolicy.shouldDeleteSavedKey(for: error), message)
        }
    }

    func testRejectedDeletesSavedKey() {
        for error in [NinebotError.rejected("本机已存密钥已过期（MAC 不匹配）"),
                      NinebotError.rejected("车辆拒绝密钥认证")] {
            XCTAssertEqual(AutoLoginPolicy.classify(error), .keyInvalid)
            XCTAssertTrue(AutoLoginPolicy.shouldDeleteSavedKey(for: error))
        }
    }

    func testTimeoutKeepsSavedKeyAndGivesRetryGuidance() {
        let error = NinebotError.timeout("BLE 响应超时")
        XCTAssertEqual(AutoLoginPolicy.classify(error), .timeout)
        XCTAssertFalse(AutoLoginPolicy.shouldDeleteSavedKey(for: error))
        XCTAssertTrue(AutoLoginPolicy.retryStatusText(for: error).contains("重试"))
        XCTAssertTrue(AutoLoginPolicy.retryStatusText(for: error).contains("保留"))
    }

    func testTransportKeepsSavedKey() {
        let error = NinebotError.transport("车辆蓝牙已断开")
        XCTAssertEqual(AutoLoginPolicy.classify(error), .transport)
        XCTAssertFalse(AutoLoginPolicy.shouldDeleteSavedKey(for: error))
        XCTAssertTrue(AutoLoginPolicy.retryStatusText(for: error).contains("保留"))
    }

    func testValidationAndUnknownErrorsKeepSavedKey() {
        let validation = NinebotError.validation("bad")
        XCTAssertEqual(AutoLoginPolicy.classify(validation), .other)
        XCTAssertFalse(AutoLoginPolicy.shouldDeleteSavedKey(for: validation))

        let generic = NSError(domain: "test", code: 1)
        XCTAssertEqual(AutoLoginPolicy.classify(generic), .other)
        XCTAssertFalse(AutoLoginPolicy.shouldDeleteSavedKey(for: generic))
        XCTAssertTrue(AutoLoginPolicy.retryStatusText(for: generic).contains("保留"))
    }
}

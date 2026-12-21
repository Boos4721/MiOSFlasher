import XCTest
@testable import MiOSFlasherCore

final class BackgroundLocationPolicyTests: XCTestCase {
    private func decide(_ auth: BackgroundLocationPolicy.Authorization,
                        _ background: Bool) -> BackgroundLocationPolicy.Decision {
        BackgroundLocationPolicy.decide(authorization: auth, backgroundEnabled: background)
    }

    // MARK: - Background toggle on, all four authorization states

    func testBackgroundOnNotDeterminedRequestsWhenInUseFirst() {
        let d = decide(.notDetermined, true)
        XCTAssertTrue(d.requestWhenInUse)
        XCTAssertFalse(d.requestAlways)
        XCTAssertFalse(d.allowsBackgroundUpdates)
        XCTAssertFalse(d.showsBackgroundIndicator)
    }

    func testBackgroundOnDeniedNeverPromptsAndStaysForegroundOff() {
        let d = decide(.deniedOrRestricted, true)
        XCTAssertFalse(d.requestWhenInUse)
        XCTAssertFalse(d.requestAlways)
        XCTAssertFalse(d.allowsBackgroundUpdates)
        XCTAssertFalse(d.showsBackgroundIndicator)
    }

    func testBackgroundOnWhenInUseEscalatesToAlways() {
        let d = decide(.whenInUse, true)
        XCTAssertFalse(d.requestWhenInUse)
        XCTAssertTrue(d.requestAlways)
        XCTAssertFalse(d.allowsBackgroundUpdates)
        XCTAssertFalse(d.showsBackgroundIndicator)
    }

    func testBackgroundOnAlwaysEnablesBackgroundUpdates() {
        let d = decide(.always, true)
        XCTAssertFalse(d.requestWhenInUse)
        XCTAssertFalse(d.requestAlways)
        XCTAssertTrue(d.allowsBackgroundUpdates)
        XCTAssertTrue(d.showsBackgroundIndicator)
    }

    // MARK: - Background toggle off

    func testBackgroundOffDisablesEverythingInEveryState() {
        for auth in [BackgroundLocationPolicy.Authorization.notDetermined,
                     .deniedOrRestricted, .whenInUse, .always] {
            let d = decide(auth, false)
            XCTAssertFalse(d.requestWhenInUse, "\(auth)")
            XCTAssertFalse(d.requestAlways, "\(auth)")
            XCTAssertFalse(d.allowsBackgroundUpdates, "\(auth)")
            XCTAssertFalse(d.showsBackgroundIndicator, "\(auth)")
        }
    }

    // MARK: - Escalation walk (toggle on, grants arrive step by step)

    func testEscalationWalkReachesBackgroundUpdatesOnlyAtAlways() {
        // notDetermined -> prompt when-in-use
        XCTAssertTrue(decide(.notDetermined, true).requestWhenInUse)
        // granted when-in-use -> escalate, background still off
        let escalated = decide(.whenInUse, true)
        XCTAssertTrue(escalated.requestAlways)
        XCTAssertFalse(escalated.allowsBackgroundUpdates)
        // granted always -> background updates on, no further prompts
        let granted = decide(.always, true)
        XCTAssertTrue(granted.allowsBackgroundUpdates)
        XCTAssertFalse(granted.requestWhenInUse)
        XCTAssertFalse(granted.requestAlways)
        // user later downgrades to when-in-use in Settings -> background off
        XCTAssertFalse(decide(.whenInUse, true).allowsBackgroundUpdates)
        // user revokes entirely -> background off, no prompt loop
        let revoked = decide(.deniedOrRestricted, true)
        XCTAssertFalse(revoked.allowsBackgroundUpdates)
        XCTAssertFalse(revoked.requestWhenInUse)
        XCTAssertFalse(revoked.requestAlways)
    }

    func testBackgroundUpdatesNeverEnabledWithoutAlways() {
        for auth in [BackgroundLocationPolicy.Authorization.notDetermined,
                     .deniedOrRestricted, .whenInUse] {
            XCTAssertFalse(decide(auth, true).allowsBackgroundUpdates, "\(auth)")
        }
    }
}

import Foundation

/// Pure decision logic for the GPS track recorder's authorization handling.
///
/// The recorder maps `CLAuthorizationStatus` onto `Authorization` and applies
/// the returned `Decision` verbatim. Keeping the decision pure lets every
/// authorization state be unit-tested without CoreLocation.
///
/// Crash background: setting `CLLocationManager.allowsBackgroundLocationUpdates`
/// to `true` requires the `location` entry in `UIBackgroundModes`; without it
/// iOS throws `NSInternalInconsistencyException`. The policy therefore only
/// enables background updates under `.always`, and the app's Info.plist
/// declares the `location` background mode.
public enum BackgroundLocationPolicy {
    public enum Authorization: Equatable {
        case notDetermined
        case deniedOrRestricted
        case whenInUse
        case always
    }

    public struct Decision: Equatable {
        public var requestWhenInUse: Bool
        public var requestAlways: Bool
        public var allowsBackgroundUpdates: Bool
        public var showsBackgroundIndicator: Bool

        public init(requestWhenInUse: Bool,
                    requestAlways: Bool,
                    allowsBackgroundUpdates: Bool,
                    showsBackgroundIndicator: Bool) {
            self.requestWhenInUse = requestWhenInUse
            self.requestAlways = requestAlways
            self.allowsBackgroundUpdates = allowsBackgroundUpdates
            self.showsBackgroundIndicator = showsBackgroundIndicator
        }
    }

    public static func decide(authorization: Authorization, backgroundEnabled: Bool) -> Decision {
        guard backgroundEnabled else {
            return Decision(requestWhenInUse: false,
                            requestAlways: false,
                            allowsBackgroundUpdates: false,
                            showsBackgroundIndicator: false)
        }
        switch authorization {
        case .notDetermined:
            // Ask for when-in-use first; iOS only escalates to "always"
            // after that grant, at which point the recorder re-applies
            // this policy and requests the escalation.
            return Decision(requestWhenInUse: true,
                            requestAlways: false,
                            allowsBackgroundUpdates: false,
                            showsBackgroundIndicator: false)
        case .deniedOrRestricted:
            // Never prompt again from here; the UI surfaces the
            // "allow in Settings" hint and recording stays foreground-off.
            return Decision(requestWhenInUse: false,
                            requestAlways: false,
                            allowsBackgroundUpdates: false,
                            showsBackgroundIndicator: false)
        case .whenInUse:
            return Decision(requestWhenInUse: false,
                            requestAlways: true,
                            allowsBackgroundUpdates: false,
                            showsBackgroundIndicator: false)
        case .always:
            return Decision(requestWhenInUse: false,
                            requestAlways: false,
                            allowsBackgroundUpdates: true,
                            showsBackgroundIndicator: true)
        }
    }
}

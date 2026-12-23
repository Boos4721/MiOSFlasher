import ActivityKit
import Foundation

/// Live Activity attributes shared by the app and the widget extension
/// (build54). This file is compiled into both targets; ActivityKit matches
/// the activity by this type, so the definition must stay identical in both.
@available(iOS 16.1, *)
struct FlashActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "固件刷写" / "主题上传"
        var title: String
        /// Bare stage text, e.g. "开始高速传输..."
        var stage: String
        /// 0...1
        var progress: Double
        /// Secondary line, e.g. rate / ETA / packet counts.
        var detail: String
        var finished: Bool
        var failed: Bool
    }

    /// Fixed for the lifetime of the activity, e.g. "固件刷写".
    var operation: String
}

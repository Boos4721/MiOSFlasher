import ActivityKit
import SwiftUI
import WidgetKit

/// Dynamic Island + Lock Screen Live Activity for firmware flash / theme
/// upload progress (build54). Rendered by the system from the ContentState
/// the app publishes; tapping it returns to MiOSFlasher.
@available(iOS 16.1, *)
struct FlashLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlashActivityAttributes.self) { context in
            // Lock Screen / banner presentation.
            LockScreenView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.title, systemImage: iconName(context.state))
                        .font(.caption.bold())
                        .lineLimit(1)
                        .foregroundStyle(statusColor(context.state))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(percentText(context.state))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(statusColor(context.state))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: context.state.progress)
                            .progressViewStyle(.linear)
                            .tint(statusColor(context.state))
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(context.state.stage)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            if !context.state.detail.isEmpty {
                                Text(context.state.detail)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .truncationMode(.tail)
                                    .layoutPriority(1)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: iconName(context.state))
                    .foregroundStyle(statusColor(context.state))
            } compactTrailing: {
                Text(percentText(context.state))
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(statusColor(context.state))
            } minimal: {
                Image(systemName: iconName(context.state))
                    .foregroundStyle(statusColor(context.state))
            }
            .keylineTint(statusColor(context.state))
        }
    }
}

@available(iOS 16.1, *)
private struct LockScreenView: View {
    let state: FlashActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(state.title, systemImage: iconName(state))
                    .font(.headline)
                    .foregroundStyle(statusColor(state))
                Spacer()
                Text(percentText(state))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(statusColor(state))
            }
            ProgressView(value: state.progress)
                .progressViewStyle(.linear)
                .tint(statusColor(state))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(state.stage)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if !state.detail.isEmpty {
                    Text(state.detail)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                }
            }
        }
        .padding(14)
        .foregroundStyle(.white)
    }
}

@available(iOS 16.1, *)
private func iconName(_ state: FlashActivityAttributes.ContentState) -> String {
    if state.failed { return "exclamationmark.triangle.fill" }
    if state.finished { return "checkmark.circle.fill" }
    if state.title.contains("视频") { return "video.fill" }
    return state.title.contains("主题") ? "paintpalette.fill" : "bolt.horizontal.circle.fill"
}

@available(iOS 16.1, *)
private func statusColor(_ state: FlashActivityAttributes.ContentState) -> Color {
    if state.failed { return .red }
    if state.finished { return .green }
    return .orange
}

@available(iOS 16.1, *)
private func percentText(_ state: FlashActivityAttributes.ContentState) -> String {
    "\(Int((min(1, max(0, state.progress)) * 100).rounded()))%"
}

@main
struct MiOSFlasherWidgets: WidgetBundle {
    var body: some Widget {
        if #available(iOS 16.1, *) {
            FlashLiveActivityWidget()
        }
    }
}

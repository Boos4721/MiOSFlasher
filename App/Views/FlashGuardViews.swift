import SwiftUI
import MiOSFlasherCore

/// Strong banner + resume status shown while FlashGuard is active or after the app returns from background during…
struct FlashGuardBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let text = model.flashGuardBannerText {
                MessageBanner(tone: model.flashGuardLowBattery || model.flashGuardBackgrounded ? .error : .warning,
                              message: text,
                              title: "中断守护 · \(model.flashGuardActiveTitle)")
                    .accessibilityIdentifier("flashguard-active-banner")
                    .operationExpand(active: model.flashGuardBannerText != nil)
                if model.flashGuardLowBattery {
                    StatusBadge(text: "电量 < 20% · 请连接电源", icon: "battery.25", color: Palette.red, filled: true)
                }
                if model.flashGuardBackgrounded {
                    StatusBadge(text: "已进入过后台/锁屏", icon: "lock.fill", color: Palette.red, filled: true)
                }
            }
            if let resume = model.flashGuardResumeMessage {
                HStack(alignment: .top, spacing: 8) {
                    MessageBanner(tone: resumeTone, message: resume, title: "会话状态（返回前台）")
                        .accessibilityIdentifier("flashguard-resume-banner")
                    .operationExpand(active: model.flashGuardResumeMessage != nil)
                    Button {
                        model.acknowledgeFlashGuardResume()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.footnote)
                            .foregroundColor(Palette.textSecondary)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("关闭会话状态提示")
                }
            }
        }
    }

    private var resumeTone: BannerTone {
        switch model.flashGuardResumeStatus {
        case .failed: return .error
        case .completed: return .success
        default: return .warning
        }
    }
}

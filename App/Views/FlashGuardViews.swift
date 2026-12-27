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
            if let message = model.recoveryMessage {
                recoveryCard(message: message)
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

    @ViewBuilder
    private func recoveryCard(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                MessageBanner(tone: recoveryTone, message: message,
                              title: model.recoveryJournal.map { "中断恢复 · \($0.kind.title)" } ?? "中断恢复")
                    .accessibilityIdentifier("operation-recovery-banner")
                if model.recoveryJournal == nil {
                    Button {
                        model.dismissRecoveryMessage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.footnote)
                            .foregroundColor(Palette.textSecondary)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("关闭恢复提示")
                }
            }
            if model.recoveryJournal != nil {
                recoveryActions
            }
        }
    }

    @ViewBuilder
    private var recoveryActions: some View {
        switch model.recoveryDecision {
        case .themeUploadedPendingActivate(let slot):
            AppButton(title: "启用该槽位 #\(slot)", icon: "checkmark.circle.fill",
                      tone: .accent, filled: true, compact: true,
                      disabled: model.themeBusy || model.recoveryChecking) {
                model.activateRecoveredTheme(slot: slot)
            }
        case .themeNotWritten:
            AppButton(title: "重新上传同一主题", icon: "arrow.up.circle.fill",
                      tone: .accent, filled: true, compact: true,
                      disabled: model.themeBusy || model.recoveryChecking) {
                model.restartRecoveredThemeUpload()
            }
        case .firmwareMayResume:
            AppButton(title: "恢复同一固件包（需重新确认）", icon: "arrow.counterclockwise.circle.fill",
                      tone: .warning, filled: true, compact: true,
                      disabled: model.flashing || model.recoveryChecking) {
                model.prepareRecoveredFirmwareResume()
            }
        case .firmwareResetSentObserveOnly:
            AppButton(title: "我已确认仪表正常，清除记录", icon: "checkmark.circle",
                      tone: .neutral, compact: true,
                      disabled: model.recoveryChecking) {
                model.acknowledgeResetSentRecovery()
            }
        case .themeCompleted:
            EmptyView()
        case .unknown, .needsManualConfirmation, .none:
            AppButton(title: model.recoveryChecking ? "正在只读核对..." : "重新核对（只读）",
                      icon: "magnifyingglass.circle", tone: .accent, compact: true,
                      disabled: model.recoveryChecking || model.themeBusy || model.flashing,
                      showsProgress: model.recoveryChecking) {
                model.reconcileOperationRecoveryIfNeeded()
            }
        }
        AppButton(title: "放弃断点记录", icon: "trash", tone: .danger, compact: true,
                  disabled: model.themeBusy || model.flashing || model.recoveryChecking) {
            model.abandonOperationRecovery()
        }
    }

    private var recoveryTone: BannerTone {
        switch model.recoveryDecision {
        case .themeCompleted: return .success
        case .unknown, .needsManualConfirmation: return .error
        default: return .warning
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

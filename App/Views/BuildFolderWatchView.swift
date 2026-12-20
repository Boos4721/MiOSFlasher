import SwiftUI
import UIKit
import MiOSFlasherCore

/// F2 构建文件夹热重载设置页：选择文件夹（安全作用域书签持久化）、列出 .ntm、
/// 显示更新徽标（HH:MM）、一键打开模拟器，以及 Mac 侧工作流说明。
struct BuildFolderWatchView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showFolderPicker = false

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    folderCard
                    macWorkflowCard
                    if model.watchFolderConfigured {
                        watchedList
                    }
                    AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                        dismiss()
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker(onPick: { url in
                showFolderPicker = false
                model.pickWatchFolder(url: url)
            }, onCancel: {
                showFolderPicker = false
                model.log("已取消选择构建文件夹")
            })
        }
        .onAppear {
            model.restoreWatchFolderIfNeeded()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("构建文件夹热重载")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("监听 .ntm 构建输出，改动后模拟器就地重载并保留遥测状态")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("关闭构建文件夹热重载")
        }
    }

    private var folderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.gearshape")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("监听的文件夹")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                if model.watchFolderConfigured {
                    StatusBadge(text: "监听中", icon: "dot.radiowaves.left.and.right", color: Palette.green, filled: true)
                } else {
                    StatusBadge(text: "未选择", icon: "folder", color: Palette.textSecondary)
                }
            }
            if let name = model.watchFolderName {
                KeyValueRow(key: "文件夹", value: name, monospaced: false)
                if !model.watchFolderAvailable {
                    MessageBanner(tone: .warning,
                                  message: "该文件夹当前不可访问（可能已被移动或 iCloud 未下载），请重新选择。")
                }
                if let last = model.watchLastScanAt {
                    KeyValueRow(key: "上次扫描", value: WatchedFolderState.updatedTimeLabel(last), monospaced: true)
                }
            } else {
                Text("尚未选择构建文件夹。点下方按钮从「文件」App 选择（推荐使用 iCloud 云盘里的共享文件夹）。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AdaptiveActionRow {
                AppButton(title: model.watchFolderConfigured ? "更换文件夹" : "选择构建文件夹",
                          icon: "folder.badge.plus",
                          tone: .accent,
                          filled: true,
                          compact: true,
                          expand: true) {
                    showFolderPicker = true
                }
                if model.watchFolderConfigured {
                    AppButton(title: "刷新", icon: "arrow.clockwise", tone: .secondary, compact: true, expand: false) {
                        model.refreshWatchedThemes(force: true)
                    }
                    AppButton(title: "移除", icon: "xmark.circle", tone: .danger, compact: true, expand: false) {
                        model.clearWatchFolder()
                    }
                }
            }
            if model.watchFolderConfigured {
                MessageBanner(tone: .info,
                              message: "修改文件后约 1.5 秒内自动检测；校验通过且模拟器正打开该文件时，会就地热重载并提示「已热重载」。")
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var macWorkflowCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "desktopcomputer")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneA)
                Text("Mac 工作流")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
            }
            Text("1. 在 Mac 上把主题构建输出目录（或 `ln -s ~/build/themes \"$HOME/Library/Mobile Documents/com~apple~CloudDocs/MiOSBuild\"` 建一个符号链接）放进 iCloud 云盘 /「文件」App 同步的文件夹。\n2. 在 App 点「选择构建文件夹」，选中这个文件夹并允许访问。\n3. Mac 上重新构建 `.ntm` 后，文件同步到手机即出现「更新 HH:MM」徽标。\n4. 如果模拟器正打开该文件，会就地热重载，车速/档位/电量等遥测保持不变。\n5. 在监听列表点卡片即可一键在模拟器打开。")
                .font(.caption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var watchedList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.toneB)
                Text("监听的主题（\(model.watchedThemes.count)）")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            if model.watchedThemes.isEmpty {
                Text("文件夹里还没有 .ntm 文件。把构建输出放进来后会自动出现。")
                    .font(.caption)
                    .foregroundColor(Palette.textSecondary)
            } else {
                ForEach(model.watchedThemes) { entry in
                    watchedRow(entry)
                }
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func watchedRow(_ entry: WatchedThemeEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((entry.isValid ? Palette.green : Palette.red).opacity(0.14))
                    Image(systemName: entry.isValid ? "doc.text.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(entry.isValid ? Palette.green : Palette.red)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                    Text("\(entry.fileName) · \(FileSizeText.format(entry.size))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        StatusBadge(text: entry.isValid ? "有效" : "无效",
                                    icon: entry.isValid ? "checkmark.shield.fill" : "xmark.octagon.fill",
                                    color: entry.isValid ? Palette.green : Palette.red)
                        if let badge = entry.updatedBadgeText {
                            StatusBadge(text: badge, icon: "clock.arrow.circlepath", color: Palette.toneB, filled: true)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            if let reason = entry.failureReason {
                Text(reason)
                    .font(.caption)
                    .foregroundColor(Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AdaptiveActionRow {
                AppButton(title: "模拟器打开",
                          icon: "play.rectangle",
                          tone: .accent,
                          filled: true,
                          compact: true,
                          expand: true,
                          disabled: !entry.isValid) {
                    model.openSimulator(watched: entry)
                }
                AppButton(title: "一键预览",
                          icon: "play.fill",
                          tone: .secondary,
                          compact: true,
                          expand: false,
                          disabled: !entry.isValid) {
                    model.openSimulator(watched: entry, autoPlayTour: true)
                }
                AppButton(title: "体检",
                          icon: "stethoscope",
                          tone: .neutral,
                          compact: true,
                          expand: false) {
                    model.runHealthCheck(watched: entry)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surfaceInset))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }
}

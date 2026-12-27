import Photos
import SwiftUI
import UIKit

/// 保存到相册（仅写入权限 `.addOnly`）：- 演示 MP4 导出完成页「保存到相册」- 主题分享二维码卡片「保存到相册」不读取用户相册内容，仅请求添加权限。
enum PhotoLibrarySaveError: Error, Equatable {
    case permissionDenied
    case failed(String)

    var message: String {
        switch self {
        case .permissionDenied:
            return "未获得相册写入权限。请前往系统设置 → MIOS Flasher → 照片 → 允许添加照片。"
        case .failed(let reason):
            return "保存到相册失败：\(reason)"
        }
    }
}

@MainActor
enum PhotoLibrarySaver {
    static func requestAddOnlyAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func saveImage(_ image: UIImage) async throws {
        try await ensureAuthorized()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }, completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibrarySaveError.failed(error.map { FriendlyError.message(for: $0, context: "保存到相册") } ?? "没能保存到相册：请确认已允许本 App 添加照片、存储空间充足后重试"))
                }
            })
        }
    }

    static func saveVideo(at url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PhotoLibrarySaveError.failed("视频文件不存在")
        }
        try await ensureAuthorized()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }, completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibrarySaveError.failed(error.map { FriendlyError.message(for: $0, context: "保存到相册") } ?? "没能保存到相册：请确认已允许本 App 添加照片、存储空间充足后重试"))
                }
            })
        }
    }

    private static func ensureAuthorized() async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            status = await requestAddOnlyAuthorization()
        }
        switch status {
        case .authorized, .limited:
            return
        default:
            throw PhotoLibrarySaveError.permissionDenied
        }
    }
}

/// 相册保存权限被拒绝时的引导弹窗（含「去设置」按钮打开 App 设置页）。
struct PhotoSaveAlert: Identifiable, Equatable {
    enum Kind: Equatable {
        case permissionDenied
    }

    let id = UUID()
    let kind: Kind
    var title: String { "无法保存到相册" }
    var message: String { PhotoLibrarySaveError.permissionDenied.message }
}

private struct PhotoSaveAlertModifier: ViewModifier {
    @Binding var alert: PhotoSaveAlert?

    func body(content: Content) -> some View {
        content.alert(item: $alert) { item in
            Alert(title: Text(item.title),
                  message: Text(item.message),
                  primaryButton: .default(Text("去设置"), action: openSettings),
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

extension View {
    func photoSaveAlert(_ alert: Binding<PhotoSaveAlert?>) -> some View {
        modifier(PhotoSaveAlertModifier(alert: alert))
    }
}

/// 保存成功 / 失败的轻量 toast 条。
struct PhotoSaveToast: View {
    let text: String
    var isError: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption.weight(.bold))
            Text(text)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(isError ? Palette.red : Palette.green)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .fill((isError ? Palette.red : Palette.green).opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous)
            .stroke((isError ? Palette.red : Palette.green).opacity(0.4), lineWidth: 1))
        .accessibilityLabel(text)
    }
}

import SwiftUI
import AVFoundation
import MiOSFlasherCore

/// W3 主题分享面板：生成深链 + 二维码、扫码、校验预览（SHA-256/大小/名称）、
/// 一键模拟器预览，只有用户显式确认后才导入 Documents。
struct ThemeShareSheet: View {
    enum Mode: Identifiable {
        case generate(entry: ThemeFileEntry)
        case scan

        var id: String {
            switch self {
            case .generate(let entry): return "gen-\(entry.path)"
            case .scan: return "scan"
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let mode: Mode

    @State private var httpsURLText = ""
    @State private var generatedLink: String?
    @State private var showScanner = false

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    switch mode {
                    case .generate(let entry):
                        generateContent(entry)
                    case .scan:
                        scanContent
                    }
                    if model.shareDownloading {
                        HStack(spacing: 8) {
                            ProgressView().progressViewStyle(CircularProgressViewStyle(tint: Palette.toneA))
                            Text("正在通过 HTTPS 下载并校验分享主题…")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Palette.text)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: Layout.innerRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
                    }
                    if let error = model.shareError {
                        MessageBanner(tone: .error, message: error, title: "分享主题已拒绝")
                    }
                    if let notice = model.shareNotice {
                        MessageBanner(tone: .success, message: notice, title: "提示")
                    }
                    if let preview = model.sharePreview {
                        previewCard(preview)
                    }
                    AppButton(title: "关闭", icon: "xmark", tone: .neutral) {
                        dismiss()
                    }
                }
                .padding(Layout.screenPadding)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $showScanner) {
            QRScannerView { code in
                showScanner = false
                model.handleIncomingThemeLink(code)
            } onCancel: {
                showScanner = false
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("主题分享 · 二维码 / 深链")
                    .font(.headline)
                    .foregroundColor(Palette.text)
                Text("miosflasher://theme?url=<https-url> · 仅 HTTPS 下载，校验后需显式确认才导入")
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
            .accessibilityLabel("关闭分享面板")
        }
    }

    private func generateContent(_ entry: ThemeFileEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            InsetPanel {
                VStack(alignment: .leading, spacing: 4) {
                    KeyValueRow(key: "主题", value: entry.displayName, monospaced: false)
                    KeyValueRow(key: "文件", value: entry.fileName)
                    KeyValueRow(key: "大小", value: FileSizeText.format(entry.size))
                }
            }
            Text("填写该主题的 HTTPS 托管地址，生成深链与二维码：")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.text)
            HStack(spacing: 8) {
                TextField("https://example.com/theme.ntm", text: $httpsURLText)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundColor(Palette.text)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
                    .accessibilityLabel("主题 HTTPS 地址")
            }
            AppButton(title: "生成深链与二维码", icon: "qrcode", tone: .accent, filled: true,
                      disabled: httpsURLText.trimmingCharacters(in: .whitespaces).isEmpty) {
                generateLink()
            }
            if let link = generatedLink {
                InsetPanel {
                    KeyValueRow(key: "深链", value: link, copyable: true)
                }
                if let image = AppModel.qrCodeImage(for: link) {
                    VStack(spacing: 6) {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 190, height: 190)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                            .accessibilityLabel("主题分享二维码")
                        Text("扫码后只会在 App 内下载校验，导入前需你手动确认")
                            .font(.caption2)
                            .foregroundColor(Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                AdaptiveActionRow {
                    AppButton(title: "复制深链", icon: "doc.on.doc", tone: .secondary, compact: true, expand: true) {
                        UIPasteboard.general.string = link
                        model.shareNotice = "已复制深链"
                    }
                    AppButton(title: "分享", icon: "square.and.arrow.up", tone: .accent, filled: true, compact: true, expand: true) {
                        shareLink(link)
                    }
                }
            }
            MessageBanner(tone: .info,
                          message: "本 App 不会上传你的 .ntm 文件；请自行把 .ntm 放到 HTTPS 地址后把地址填入这里。链接中的非 HTTPS 地址会被拒绝。")
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private var scanContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageBanner(tone: .info,
                          message: "扫描主题分享二维码（miosflasher://theme?url=<https-url>）。非 HTTPS 链接与无效主题包会被拒绝；校验通过后展示 SHA-256 / 大小 / 主题名，只有你点「确认导入」才会保存到 Documents，绝不会自动启用或刷写。")
            AppButton(title: "打开相机扫码", icon: "qrcode.viewfinder", tone: .accent, filled: true) {
                if model.sharePreview != nil { model.dismissSharePreview() }
                model.shareError = nil
                model.shareNotice = nil
                showScanner = true
            }
            HStack(spacing: 8) {
                TextField("或粘贴 miosflasher://theme?url=https://…", text: $httpsURLText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(Palette.text)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surfaceInset))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
                    .accessibilityLabel("粘贴主题分享深链")
            }
            AppButton(title: "解析链接", icon: "link", tone: .secondary, compact: true,
                      disabled: httpsURLText.trimmingCharacters(in: .whitespaces).isEmpty) {
                model.handleIncomingThemeLink(httpsURLText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }

    private func previewCard(_ preview: ThemeSharePreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.green)
                Text("分享主题校验通过")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
            }
            InsetPanel {
                VStack(alignment: .leading, spacing: 4) {
                    KeyValueRow(key: "主题名", value: preview.themeName, monospaced: false)
                    if let slug = preview.slug {
                        KeyValueRow(key: "slug", value: slug)
                    }
                    KeyValueRow(key: "大小", value: "\(preview.size) B · \(preview.sizeLabel)")
                    KeyValueRow(key: "SHA-256", value: preview.sha256, copyable: true)
                    KeyValueRow(key: "来源", value: preview.sourceURL.absoluteString, monospaced: false)
                }
            }
            MessageBanner(tone: .warning,
                          message: "导入只会保存到本机 Documents，不会自动启用或刷写；需要你之后在主题页手动「一键启用」。")
            AdaptiveActionRow {
                AppButton(title: "模拟器预览", icon: "play.fill", tone: .secondary, compact: true, expand: true) {
                    model.previewSharedTheme(preview)
                    dismiss()
                }
                AppButton(title: "确认导入", icon: "square.and.arrow.down", tone: .accent, filled: true, compact: true, expand: false) {
                    model.confirmImportSharedTheme(preview)
                }
            }
            AppButton(title: "取消", icon: "xmark", tone: .neutral, compact: true) {
                model.dismissSharePreview()
            }
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous).stroke(Palette.green.opacity(0.45), lineWidth: 1))
        .accessibilityIdentifier("theme-share-preview")
    }

    private func generateLink() {
        let trimmed = httpsURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let link = ThemeShareLink.make(urlString: trimmed) else {
            model.shareError = ThemeShareLink.ParseError.insecureScheme(URL(string: trimmed)?.scheme ?? "unknown").message
            generatedLink = nil
            return
        }
        model.shareError = nil
        generatedLink = link
        model.log("已生成主题分享深链: \(link)")
    }

    private func shareLink(_ link: String) {
        let image = AppModel.qrCodeImage(for: link)
        let sheet = UIActivityViewController(activityItems: [link as Any, image as Any].compactMap { $0 },
                                             applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
            var top = root
            while let presented = top.presentedViewController { top = presented }
            sheet.popoverPresentationController?.sourceView = top.view
            top.present(sheet, animated: true)
        }
    }
}

/// 相机二维码扫描器（HTTPS 仅供本地扫码，不上传任何画面）。
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        controller.onCancel = onCancel
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        var onCancel: (() -> Void)?
        private let session = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var handled = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            setup()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        private func setup() {
            let close = UIButton(type: .system)
            close.setTitle("关闭扫码", for: .normal)
            close.setTitleColor(.white, for: .normal)
            close.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
            close.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            close.layer.cornerRadius = 18
            close.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
            close.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(close)
            NSLayoutConstraint.activate([
                close.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
                close.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                close.widthAnchor.constraint(equalToConstant: 140),
                close.heightAnchor.constraint(equalToConstant: 40)
            ])
            guard AVCaptureDevice.default(for: .video) != nil else {
                let label = UILabel()
                label.text = "相机不可用或被拒绝访问"
                label.textColor = .white
                label.textAlignment = .center
                label.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(label)
                NSLayoutConstraint.activate([
                    label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                    label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
                ])
                return
            }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard granted, let self else { return }
                    self.configureSession()
                }
            }
        }

        private func configureSession() {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.beginConfiguration()
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }
            session.commitConfiguration()
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.insertSublayer(layer, at: 0)
            previewLayer = layer
            DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
        }

        @objc private func cancelTapped() {
            session.stopRunning()
            onCancel?()
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput,
                            didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard !handled,
                  let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject),
                  code.type == .qr,
                  let value = code.stringValue else { return }
            handled = true
            session.stopRunning()
            onCode?(value)
        }
    }
}

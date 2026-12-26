import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UIKit 文档选择器封装。
struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void
    var allowsMultipleSelection = false
    var onPickMultiple: (([URL]) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [UTType.item, UTType.data]
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.allowsMultipleSelection = allowsMultipleSelection
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel, onPickMultiple: onPickMultiple)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        private let onCancel: () -> Void
        private let onPickMultiple: (([URL]) -> Void)?

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void,
             onPickMultiple: (([URL]) -> Void)? = nil) {
            self.onPick = onPick
            self.onCancel = onCancel
            self.onPickMultiple = onPickMultiple
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                onCancel()
                return
            }
            if let onPickMultiple { onPickMultiple(urls) } else { onPick(url) }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}


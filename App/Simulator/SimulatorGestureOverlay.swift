import SwiftUI
import UIKit

/// 透明手势捕获层：画布上的垂直拖动 / 水平滑动 / 长按。
/// 只处理手势本身，不绘制界面；桥接层不拦截画布外控件。
struct SimulatorGestureOverlay: UIViewRepresentable {
    let onVerticalDrag: (Double) -> Void
    let onSwipe: (Int) -> Void
    let onLongPress: () -> Void

    func makeUIView(context: Context) -> GestureCaptureView {
        let view = GestureCaptureView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        let coordinator = context.coordinator
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = coordinator
        let longPress = UILongPressGestureRecognizer(target: coordinator,
                                                     action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.delegate = coordinator
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(longPress)
        coordinator.overlay = view
        return view
    }

    func updateUIView(_ uiView: GestureCaptureView, context: Context) {
        context.coordinator.onVerticalDrag = onVerticalDrag
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onLongPress = onLongPress
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onVerticalDrag: onVerticalDrag, onSwipe: onSwipe, onLongPress: onLongPress)
    }

    final class GestureCaptureView: UIView {}

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onVerticalDrag: (Double) -> Void
        var onSwipe: (Int) -> Void
        var onLongPress: () -> Void
        weak var overlay: UIView?
        private var lastTranslation: CGPoint = .zero
        private var horizontalSwiped = false

        init(onVerticalDrag: @escaping (Double) -> Void,
             onSwipe: @escaping (Int) -> Void,
             onLongPress: @escaping () -> Void) {
            self.onVerticalDrag = onVerticalDrag
            self.onSwipe = onSwipe
            self.onLongPress = onLongPress
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = overlay else { return }
            let translation = recognizer.translation(in: view)
            switch recognizer.state {
            case .began:
                lastTranslation = .zero
                horizontalSwiped = false
            case .changed:
                let dx = translation.x - lastTranslation.x
                let dy = translation.y - lastTranslation.y
                if !horizontalSwiped {
                    if abs(dx) > abs(dy) * 1.5, abs(dx) > 18 {
                        horizontalSwiped = true
                        onSwipe(dx > 0 ? 1 : -1)
                    } else if abs(dy) > 0.5 {
                        onVerticalDrag(dy)
                    }
                }
                lastTranslation = translation
            case .ended, .cancelled:
                if !horizontalSwiped {
                    let totalDx = translation.x
                    if abs(totalDx) > 40, abs(totalDx) > abs(translation.y) * 1.5 {
                        onSwipe(totalDx > 0 ? 1 : -1)
                    }
                }
                lastTranslation = .zero
                horizontalSwiped = false
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            if recognizer.state == .began {
                onLongPress()
            }
        }
    }
}

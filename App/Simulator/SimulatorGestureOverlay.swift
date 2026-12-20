import SwiftUI
import UIKit
import MiOSFlasherCore

/// 透明手势捕获层：画布上的垂直拖动 / 水平滑动 / 长按。
/// 只处理手势本身，不绘制界面；桥接层不拦截画布外控件。
/// N2 对比模式：靠近中间分隔线的触摸由分隔线手柄优先接管，其余区域仍可驱动主题。
struct SimulatorGestureOverlay: UIViewRepresentable {
    var divider: CompareDividerState? = nil
    var onDividerDrag: (Double, Bool) -> Void = { _, _ in }
    let onVerticalDrag: (Double) -> Void
    let onSwipe: (Int) -> Void
    /// Called when a horizontal swipe gesture ends (release) after `onSwipe`.
    var onSwipeEnded: () -> Void = {}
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
        coordinator.divider = divider
        coordinator.onDividerDrag = onDividerDrag
        return view
    }

    func updateUIView(_ uiView: GestureCaptureView, context: Context) {
        context.coordinator.divider = divider
        context.coordinator.onDividerDrag = onDividerDrag
        context.coordinator.onVerticalDrag = onVerticalDrag
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onSwipeEnded = onSwipeEnded
        context.coordinator.onLongPress = onLongPress
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(divider: divider,
                    onDividerDrag: onDividerDrag,
                    onVerticalDrag: onVerticalDrag,
                    onSwipe: onSwipe,
                    onSwipeEnded: onSwipeEnded,
                    onLongPress: onLongPress)
    }

    final class GestureCaptureView: UIView {}

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var divider: CompareDividerState?
        var onDividerDrag: (Double, Bool) -> Void
        var onVerticalDrag: (Double) -> Void
        var onSwipe: (Int) -> Void
        var onSwipeEnded: () -> Void
        var onLongPress: () -> Void
        weak var overlay: UIView?
        private var lastTranslation: CGPoint = .zero
        private var horizontalSwiped = false
        private var draggingDivider = false

        init(divider: CompareDividerState?,
             onDividerDrag: @escaping (Double, Bool) -> Void,
             onVerticalDrag: @escaping (Double) -> Void,
             onSwipe: @escaping (Int) -> Void,
             onSwipeEnded: @escaping () -> Void,
             onLongPress: @escaping () -> Void) {
            self.divider = divider
            self.onDividerDrag = onDividerDrag
            self.onVerticalDrag = onVerticalDrag
            self.onSwipe = onSwipe
            self.onSwipeEnded = onSwipeEnded
            self.onLongPress = onLongPress
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        private func isOnDividerHandle(_ location: CGPoint, in view: UIView) -> Bool {
            guard let divider = divider else { return false }
            return divider.isOnHandle(locationX: Double(location.x),
                                      canvasWidth: Double(max(view.bounds.width, 1)))
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = overlay else { return }
            let location = recognizer.location(in: view)
            let width = Double(max(view.bounds.width, 1))
            switch recognizer.state {
            case .began:
                lastTranslation = .zero
                horizontalSwiped = false
                if isOnDividerHandle(location, in: view) {
                    // Divider handle has priority over driving gestures.
                    draggingDivider = true
                    onDividerDrag(Double(location.x) / width, true)
                    return
                }
                draggingDivider = false
            case .changed:
                if draggingDivider {
                    onDividerDrag(Double(location.x) / width, true)
                    return
                }
                let translation = recognizer.translation(in: view)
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
            case .ended, .cancelled, .failed:
                if draggingDivider {
                    draggingDivider = false
                    onDividerDrag(Double(location.x) / width, false)
                } else if recognizer.state == .ended {
                    if horizontalSwiped {
                        onSwipeEnded()
                    } else {
                        let translation = recognizer.translation(in: view)
                        let totalDx = translation.x
                        if abs(totalDx) > 40, abs(totalDx) > abs(translation.y) * 1.5 {
                            onSwipe(totalDx > 0 ? 1 : -1)
                            onSwipeEnded()
                        }
                    }
                }
                lastTranslation = .zero
                horizontalSwiped = false
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = overlay else { return }
            if isOnDividerHandle(recognizer.location(in: view), in: view) { return }
            if recognizer.state == .began {
                onLongPress()
            }
        }
    }
}

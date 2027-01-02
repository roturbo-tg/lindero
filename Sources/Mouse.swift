import SwiftUI

enum MouseButton: CaseIterable {
    case middle, back, forward

    fileprivate var mask: UIEvent.ButtonMask {
        switch self {
        case .middle: return .button(3)
        case .back: return .button(4)
        case .forward: return .button(5)
        }
    }
}

/// Goes behind a view and notices clicks on it with the extra buttons of a mouse. Fingers and normal clicks pass it by.
struct MouseButtons: UIViewRepresentable {
    let clicked: (MouseButton) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Watcher {
        let view = Watcher()
        view.isUserInteractionEnabled = false
        view.recognizers = MouseButton.allCases.map { button in
            let tap = ButtonTap(target: context.coordinator, action: #selector(Coordinator.tapped))
            tap.button = button
            tap.buttonMaskRequired = button.mask
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            tap.cancelsTouchesInView = false
            tap.delegate = context.coordinator
            return tap
        }
        context.coordinator.view = view
        return view
    }
    func updateUIView(_ view: Watcher, context: Context) { context.coordinator.clicked = clicked }
    static func dismantleUIView(_ view: Watcher, coordinator: Coordinator) { view.leave() }

    final class ButtonTap: UITapGestureRecognizer { var button = MouseButton.middle }

    /// The recognizers sit on the window, which sees every click before anything else does.
    final class Watcher: UIView {
        var recognizers: [UIGestureRecognizer] = []
        override func didMoveToWindow() {
            super.didMoveToWindow()
            leave()
            if let window { recognizers.forEach(window.addGestureRecognizer) }
        }
        func leave() { recognizers.forEach { $0.view?.removeGestureRecognizer($0) } }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var clicked: (MouseButton) -> Void = { _ in }
        weak var view: UIView?

        @objc func tapped(_ tap: UITapGestureRecognizer) { if let tap = tap as? ButtonTap { clicked(tap.button) } }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view, view.window != nil else { return false }
            // Not when it has scrolled out of sight.
            var box: UIView? = view
            while let one = box {
                if one === view || one.clipsToBounds, !one.bounds.contains(touch.location(in: one)) { return false }
                box = one.superview
            }
            return true
        }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Swipes that start at the very edge of the screen.
struct EdgeSwipes: UIViewRepresentable {
    let left: Bool
    let right: Bool
    let swiped: (_ isLeft: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Watcher {
        let view = Watcher()
        view.isUserInteractionEnabled = false
        for (edge, swipe) in [(UIRectEdge.left, view.left), (.right, view.right)] {
            swipe.edges = edge
            swipe.addTarget(context.coordinator, action: #selector(Coordinator.moved))
            swipe.delegate = context.coordinator
        }
        return view
    }
    func updateUIView(_ view: Watcher, context: Context) {
        context.coordinator.swiped = swiped
        view.left.isEnabled = left
        view.right.isEnabled = right
    }
    static func dismantleUIView(_ view: Watcher, coordinator: Coordinator) { view.leave() }

    final class Watcher: UIView {
        let left = UIScreenEdgePanGestureRecognizer(), right = UIScreenEdgePanGestureRecognizer()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            leave()
            window?.addGestureRecognizer(left)
            window?.addGestureRecognizer(right)
        }
        func leave() { for swipe in [left, right] { swipe.view?.removeGestureRecognizer(swipe) } }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var swiped: (Bool) -> Void = { _ in }
        private var isDone = false

        @objc func moved(_ swipe: UIScreenEdgePanGestureRecognizer) {
            if swipe.state == .began { isDone = false }
            // As soon as it's clear, without waiting for the finger to leave.
            guard !isDone, swipe.state == .changed || swipe.state == .ended, abs(swipe.translation(in: swipe.view).x) > 36 else { return }
            isDone = true
            swiped(swipe.edges == .left)
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { (recognizer.view as? UIWindow)?.rootViewController?.presentedViewController == nil }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
}

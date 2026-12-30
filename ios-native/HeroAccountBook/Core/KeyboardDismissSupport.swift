import SwiftUI
import UIKit

extension UIApplication {
    static func hideKeyboard() {
        for scene in shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene {
                for window in windowScene.windows where window.isKeyWindow {
                    window.endEditing(true)
                }
            }
        }
    }
}

private final class WindowProbeView: UIView {
    var onWindowChange: ((UIWindow?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window)
    }
}

private struct KeyboardTapOutsideBridge: UIViewRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var attachedWindow: UIWindow?
        var tapRecognizer: UITapGestureRecognizer?

        func attach(to window: UIWindow?) {
            guard attachedWindow !== window else { return }
            detach()
            guard let window else { return }

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            attachedWindow = window
            tapRecognizer = tap
        }

        func detach() {
            if let tap = tapRecognizer, let win = attachedWindow {
                win.removeGestureRecognizer(tap)
            }
            tapRecognizer = nil
            attachedWindow = nil
        }

        @objc private func handleTap() {
            attachedWindow?.endEditing(true)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var current: UIView? = touch.view
            while let view = current {
                if view is UITextField || view is UITextView {
                    return false
                }
                let className = NSStringFromClass(type(of: view))
                if className.contains("Keyboard") {
                    return false
                }
                current = view.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WindowProbeView {
        let view = WindowProbeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        view.onWindowChange = { window in
            guard let window else { return }
            coordinator.attach(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: WindowProbeView, context: Context) {
        context.coordinator.attach(to: uiView.window)
    }

    static func dismantleUIView(_ uiView: WindowProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }
}

extension View {
    func dismissKeyboardOnTapOutside() -> some View {
        self
            .scrollDismissesKeyboard(.interactively)
            .background(
                KeyboardTapOutsideBridge()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            )
    }
}

import SwiftUI
import UIKit

final class PassiveInteractionRecognizer: UIGestureRecognizer {
    var onInteraction: (@MainActor () -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        requiresExclusiveTouchType = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onInteraction?()
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

private final class InteractionObserverView: UIView {
    private weak var installedWindow: UIWindow?
    private var recognizer: PassiveInteractionRecognizer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window !== installedWindow else { return }
        if let recognizer { installedWindow?.removeGestureRecognizer(recognizer) }
        installedWindow = window
        guard let window else {
            recognizer = nil
            return
        }
        let recognizer = PassiveInteractionRecognizer(target: nil, action: nil)
        recognizer.onInteraction = { AppPerformanceSystem.shared.lifecycle.noteUserInteraction() }
        window.addGestureRecognizer(recognizer)
        self.recognizer = recognizer
    }
}

struct UserInteractionObserver: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = InteractionObserverView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

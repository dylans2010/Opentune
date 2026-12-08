import AVFoundation
import AVKit
import SwiftUI
import UIKit

@MainActor
@Observable
final class VideoPlayback {
    static let shared = VideoPlayback()

    var isPresented = false
    private(set) var hasVideo = false

    private init() {}

    func update(hasVideo: Bool) {
        let started = hasVideo && !self.hasVideo
        self.hasVideo = hasVideo
        if started { isPresented = true }
        if !hasVideo { isPresented = false }
    }

    func present() {
        guard hasVideo else { return }
        isPresented = true
    }

    func dismiss() {
        isPresented = false
    }
}

@MainActor
enum OrientationController {
    private(set) static var allowsLandscape = false

    static var mask: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return allowsLandscape ? .allButUpsideDown : .portrait
    }

    static func setAllowsLandscape(_ allowed: Bool) {
        guard allowsLandscape != allowed else { return }
        allowsLandscape = allowed
        refresh(preferred: allowed ? nil : .portrait)
    }

    static func rotate(to orientation: UIInterfaceOrientationMask) {
        refresh(preferred: orientation)
    }

    private static func refresh(preferred: UIInterfaceOrientationMask?) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                var controller = window.rootViewController?.presentedViewController
                while let presented = controller {
                    presented.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = presented.presentedViewController
                }
            }
            if let preferred {
                windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: preferred)) { _ in }
            }
        }
    }
}

import AppKit
import Foundation

extension Notification.Name {
    static let openTuneSettingsDestination = Notification.Name("OpenTuneSettingsDestination")
}

enum MacSettingsDestination: String, CaseIterable, Identifiable {
    case general
    case playback
    case appearance
    case deviceSync
    case openShare
    case social

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .playback: return "Playback"
        case .appearance: return "Appearance"
        case .deviceSync: return "Device Sync"
        case .openShare: return "Open Share"
        case .social: return "Social"
        }
    }
}

/// Opens the native Settings scene directly on a page, without touching the
/// main window or any in-flight pairing session.
@MainActor
enum MacSettingsRouter {
    private(set) static var pendingDestination: MacSettingsDestination?

    static func consumePendingDestination() -> MacSettingsDestination? {
        defer { pendingDestination = nil }
        return pendingDestination
    }

    static func open(_ destination: MacSettingsDestination) {
        pendingDestination = destination
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NotificationCenter.default.post(
                name: .openTuneSettingsDestination,
                object: destination.rawValue
            )
        }
    }
}

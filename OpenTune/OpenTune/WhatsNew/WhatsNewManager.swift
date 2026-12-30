import SwiftUI

@MainActor
final class WhatsNewManager: ObservableObject {
    static let shared = WhatsNewManager()

    @Published var presented: WhatsNewAnnouncement?

    private(set) var activeID: String?
    private let defaults: UserDefaults
    private let seenKey = "whatsNew.seenAnnouncements"
    static let enabledKey = "whatsNew.enabled"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// What's New sheets are opt-in: they stay off until the user turns them
    /// on in Settings → General.
    var isEnabled: Bool {
        defaults.bool(forKey: Self.enabledKey)
    }

    private var seen: Set<String> {
        get { Set(defaults.stringArray(forKey: seenKey) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: seenKey) }
    }

    func hasSeen(_ announcement: WhatsNewAnnouncement) -> Bool {
        seen.contains(announcement.id)
    }

    @discardableResult
    func presentIfNeeded(_ announcement: WhatsNewAnnouncement) -> Bool {
        guard isEnabled, presented == nil, !hasSeen(announcement) else { return false }
        presented = announcement
        return true
    }

    func present(_ announcement: WhatsNewAnnouncement) {
        guard isEnabled else { return }
        presented = announcement
    }

    func markSeen(_ announcement: WhatsNewAnnouncement) {
        seen.insert(announcement.id)
        if activeID == announcement.id { activeID = nil }
    }

    func claim(_ announcement: WhatsNewAnnouncement) -> Bool {
        guard isEnabled, activeID == nil, presented == nil, !hasSeen(announcement) else { return false }
        activeID = announcement.id
        return true
    }

    func release(_ announcement: WhatsNewAnnouncement) {
        if activeID == announcement.id { activeID = nil }
    }

    func reset(_ announcement: WhatsNewAnnouncement) {
        seen.remove(announcement.id)
    }

    func resetAll() {
        defaults.removeObject(forKey: seenKey)
        activeID = nil
    }
}

private struct WhatsNewHostModifier: ViewModifier {
    @ObservedObject private var manager = WhatsNewManager.shared

    func body(content: Content) -> some View {
        content.sheet(item: $manager.presented) { announcement in
            WhatsNewSheet(announcement: announcement)
                .onDisappear { manager.markSeen(announcement) }
        }
    }
}

private struct WhatsNewOnFirstOpenModifier: ViewModifier {
    let announcement: WhatsNewAnnouncement
    let isActive: Bool

    @State private var shown: WhatsNewAnnouncement?
    @State private var pending: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onAppear { schedule() }
            .onChange(of: isActive) { _, _ in schedule() }
            .onDisappear {
                pending?.cancel()
                pending = nil
            }
            .sheet(item: $shown, onDismiss: { WhatsNewManager.shared.markSeen(announcement) }) { item in
                WhatsNewSheet(announcement: item)
            }
    }

    private func schedule() {
        pending?.cancel()
        pending = nil
        guard isActive, shown == nil, !WhatsNewManager.shared.hasSeen(announcement) else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, WhatsNewManager.shared.claim(announcement) else { return }
            shown = announcement
        }
    }
}

extension View {
    func whatsNewHost() -> some View {
        modifier(WhatsNewHostModifier())
    }

    func whatsNew(_ announcement: WhatsNewAnnouncement, isActive: Bool = true) -> some View {
        modifier(WhatsNewOnFirstOpenModifier(announcement: announcement, isActive: isActive))
    }
}

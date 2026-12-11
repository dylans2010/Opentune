import SwiftUI
import UIKit

/// Powers intelligent keyboard suggestions on every text input in the app using UIKit's
/// `UIConversationContext` (iOS 18.4+). The keyboard reads the context attached to the focused
/// text input and primes its smart replies and suggestions with the conversation's real content.
///
/// Listenify is not a messaging-first app, so context comes in two honest tiers:
/// - Screens with a genuine conversation (Social messages) register a provider that maps the
///   real thread — participants, message text, sender and date — into a
///   `UIMessageConversationContext`. Replies are generated from what the other person actually wrote.
/// - Every other input still receives a context so the feature is present app-wide: a self-thread
///   built from the user's own recent real input (their latest searches), never fabricated text.
///
/// Nothing is invented: entries come only from stored user-generated content, and when there is
/// none the input is left untouched. The whole manager is gated by the
/// `com.Listenify.IntelligentKeyboardSuggestions.isEnabled` feature flag and the user's
/// "Keyboard Suggestions" toggle (`keyboardSuggestions.isEnabled`, default on).
@MainActor
final class UIConversationContextManager {
    static let shared = UIConversationContextManager()

    static let preferenceKey = "keyboardSuggestions.isEnabled"

    /// A real conversation snapshot supplied by a screen. Every field must come from genuine data.
    struct Snapshot {
        var threadIdentifier: String
        var selfIdentifiers: Set<String>
        /// Entries in chronological order. Each tuple: (entryId, text, senderId, sentDate, recipientIds, replyThreadId).
        var entries: [(id: String, text: String, senderId: String, sentDate: Date, recipients: Set<String>, replyThreadId: String?)]
        var participants: [String: PersonNameComponents]

        static func == (lhs: Snapshot, rhs: Snapshot) -> Bool {
            lhs.threadIdentifier == rhs.threadIdentifier
                && lhs.selfIdentifiers == rhs.selfIdentifiers
                && lhs.entries.count == rhs.entries.count
                && lhs.entries.last?.id == rhs.entries.last?.id
        }
    }

    private var providers: [UUID: () -> Snapshot?] = [:]
    private var providerOrder: [UUID] = []
    private var appliedEntryCount: [ObjectIdentifier: Int] = [:]
    private var started = false
    private var observers: [NSObjectProtocol] = []

    private var isActive: Bool {
        guard FeatureFlags.isEnabled(FeatureFlags.intelligentKeyboardSuggestions) else { return false }
        if UserDefaults.standard.object(forKey: Self.preferenceKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: Self.preferenceKey)
    }

    func start() {
        guard !started else { return }
        started = true
        // The keyboard snapshots conversationContext when the input becomes first responder,
        // which can precede keyboardWillShow — so attach as soon as editing begins and again
        // when the keyboard appears as a safety net.
        let names: [Notification.Name] = [
            UITextField.textDidBeginEditingNotification,
            UITextView.textDidBeginEditingNotification,
            UIResponder.keyboardWillShowNotification
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.attachContextToFirstResponder()
                }
            }
        }
    }

    /// Registers (or replaces) the conversation provider for a screen. The most recently
    /// registered provider wins. Returns a token the screen passes to `removeProvider(token:)`.
    @discardableResult
    func registerProvider(_ provider: @escaping () -> Snapshot?) -> UUID {
        let token = UUID()
        providers[token] = provider
        providerOrder.append(token)
        refreshFirstResponderContext()
        return token
    }

    func removeProvider(token: UUID) {
        providers.removeValue(forKey: token)
        providerOrder.removeAll { $0 == token }
    }

    /// Re-evaluates the focused input's context — call it when a provider's underlying data changes
    /// (for example when new messages arrive) so the keyboard stays current.
    func refreshFirstResponderContext() {
        guard isActive else { return }
        attachContextToFirstResponder()
    }

    // MARK: - Attachment

    private func attachContextToFirstResponder() {
        guard isActive, #available(iOS 18.4, *) else { return }
        guard let window = activeKeyWindow(), let responder = firstResponder(in: window) else { return }
        let context = makeContext()
        if let field = responder as? UITextField {
            apply(context, objectId: ObjectIdentifier(field), read: { field.conversationContext }, write: { field.conversationContext = $0 }, notify: {
                if let context { field.inputDelegate?.conversationContext(context, didChange: field) }
            })
        } else if let textView = responder as? UITextView {
            apply(context, objectId: ObjectIdentifier(textView), read: { textView.conversationContext }, write: { textView.conversationContext = $0 }, notify: {
                if let context { textView.inputDelegate?.conversationContext(context, didChange: textView) }
            })
        } else if let searchBar = responder as? UISearchBar {
            // UISearchBar conforms to UITextInputTraits but not UITextInput, so there is no
            // inputDelegate to notify; the assignment still lands before the keyboard finishes
            // appearing, which is when it reads the context.
            apply(context, objectId: ObjectIdentifier(searchBar), read: { searchBar.conversationContext }, write: { searchBar.conversationContext = $0 }, notify: {})
        }
    }

    @available(iOS 18.4, *)
    private func apply(
        _ context: UIConversationContext?,
        objectId: ObjectIdentifier,
        read: () -> UIConversationContext?,
        write: (UIConversationContext?) -> Void,
        notify: () -> Void
    ) {
        guard let context else {
            if read() != nil {
                write(nil)
                appliedEntryCount.removeValue(forKey: objectId)
            }
            return
        }
        let entryCount = context.entries.count
        let existing = read()
        if existing?.threadIdentifier == context.threadIdentifier,
           appliedEntryCount[objectId] == entryCount {
            return
        }
        write(context)
        appliedEntryCount[objectId] = entryCount
        notify()
    }

    private func activeKeyWindow() -> UIWindow? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene, scene.activationState != .unattached else { continue }
            if let key = windowScene.windows.first(where: { $0.isKeyWindow }) {
                return key
            }
            if let first = windowScene.windows.first {
                return first
            }
        }
        return nil
    }

    private func firstResponder(in view: UIView) -> UIResponder? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let found = firstResponder(in: subview) { return found }
        }
        return nil
    }

    // MARK: - Context construction

    @available(iOS 18.4, *)
    private func makeContext() -> UIConversationContext? {
        if let snapshot = currentSnapshot() {
            return conversationContext(for: snapshot)
        }
        return fallbackContext()
    }

    private func currentSnapshot() -> Snapshot? {
        for token in providerOrder.reversed() {
            if let snapshot = providers[token]?() {
                return snapshot
            }
        }
        return nil
    }

    @available(iOS 18.4, *)
    private func conversationContext(for snapshot: Snapshot) -> UIConversationContext? {
        guard !snapshot.entries.isEmpty else { return nil }
        let context = UIMessageConversationContext()
        context.threadIdentifier = snapshot.threadIdentifier
        context.selfIdentifiers = snapshot.selfIdentifiers
        // Smart reply requires UIMessageConversationContext.MessageEntry objects — the plain
        // base-class entries are ignored by the keyboard.
        context.entries = snapshot.entries.map { entry in
            let item = UIMessageConversationContext.MessageEntry()
            item.dataKind = .text
            item.wasSentBySelf = snapshot.selfIdentifiers.contains(entry.senderId)
            item.entryIdentifier = entry.id
            item.text = entry.text
            item.senderIdentifier = entry.senderId
            item.sentDate = entry.sentDate
            item.primaryRecipientIdentifiers = entry.recipients
            item.replyThreadIdentifier = entry.replyThreadId
            return item
        }
        // Replies are addressed to the other participants — the most recent non-self sender
        // when there is one, otherwise the recipients of the last entry.
        let otherSenders = snapshot.entries.reversed()
            .map(\.senderId)
            .filter { !snapshot.selfIdentifiers.contains($0) }
        let responseRecipients: Set<String> = otherSenders.first.map { [$0] }
            ?? snapshot.entries.last?.recipients
            ?? []
        context.responsePrimaryRecipientIdentifiers = responseRecipients
        // Every participant seen in the thread needs a name entry so the keyboard can
        // resolve sender/recipient identifiers.
        var participants = snapshot.participants
        for entry in snapshot.entries {
            if participants[entry.senderId] == nil {
                participants[entry.senderId] = PersonNameComponents()
            }
            for recipient in entry.recipients where participants[recipient] == nil {
                participants[recipient] = PersonNameComponents()
            }
        }
        for selfId in snapshot.selfIdentifiers where participants[selfId] == nil {
            participants[selfId] = PersonNameComponents()
        }
        context.participantNameByIdentifier = participants
        return context
    }

    /// Generic tier for inputs outside a conversation: a self-thread of the user's own recent
    /// searches — real stored input, so the keyboard still has genuine vocabulary to work with.
    /// Returns nil when there is no real content at all.
    @available(iOS 18.4, *)
    private func fallbackContext() -> UIConversationContext? {
        let terms = recentRealInputTerms()
        guard !terms.isEmpty else { return nil }
        let context = UIMessageConversationContext()
        context.threadIdentifier = "listenify.self.input"
        context.selfIdentifiers = ["self"]
        context.participantNameByIdentifier = ["self": PersonNameComponents()]
        let now = Date()
        context.entries = terms.enumerated().map { index, term in
            let item = UIMessageConversationContext.MessageEntry()
            item.dataKind = .text
            item.wasSentBySelf = true
            item.entryIdentifier = "self-\(index)"
            item.text = term
            item.senderIdentifier = "self"
            item.sentDate = now.addingTimeInterval(Double(index))
            item.primaryRecipientIdentifiers = ["self"]
            return item
        }
        context.responsePrimaryRecipientIdentifiers = ["self"]
        return context
    }

    private func recentRealInputTerms() -> [String] {
        Array(SearchHistoryStore.shared.entries.prefix(8).map(\.title).reversed())
    }
}

// MARK: - SwiftUI integration

private struct KeyboardConversationContextModifier: ViewModifier {
    let provider: () -> UIConversationContextManager.Snapshot?
    @State private var token: UUID?

    func body(content: Content) -> some View {
        content
            .onAppear {
                token = UIConversationContextManager.shared.registerProvider(provider)
            }
            .onDisappear {
                if let token {
                    UIConversationContextManager.shared.removeProvider(token: token)
                }
                token = nil
            }
    }
}

extension View {
    /// Supplies the keyboard's intelligent suggestions for inputs on this screen with a real
    /// conversation. The provider is re-read on every keyboard appearance, so it always sees
    /// the screen's latest genuine content.
    func keyboardConversationContext(_ provider: @escaping () -> UIConversationContextManager.Snapshot?) -> some View {
        modifier(KeyboardConversationContextModifier(provider: provider))
    }
}

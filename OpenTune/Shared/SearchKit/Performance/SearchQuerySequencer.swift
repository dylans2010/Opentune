import Foundation

/// How a newly dispatched query relates to the one it replaces.
enum SearchQuerySupersession: String, Hashable, Sendable {
    /// Same normalized text — the redispatch adds nothing.
    case none
    /// The new text extends the in-flight one; its partial results may seed the new UI.
    case `extension`
    /// The new text is a strict prefix of the in-flight one (the user is deleting).
    case backtrack
    /// Unrelated text — the in-flight request is worthless.
    case replacement
}

/// Query pipelining: each dispatch supersedes the previous in-flight search, which
/// is cancelled before the new work item starts. Consumers hold a `Ticket` and ask
/// `mayPublish(_:)` before applying results, so a stale request can never paint.
actor SearchQuerySequencer {
    struct Ticket: Hashable, Sendable {
        var generation: UInt64
        var text: String
        var supersession: SearchQuerySupersession
    }

    private(set) var generation: UInt64 = 0
    private(set) var supersededCount = 0
    private var inFlightText = ""
    private var current: Task<Void, Never>?

    /// Cancel the pending dispatch (if any) and run `work` as the newest query.
    @discardableResult
    func dispatch(_ text: String, work: @escaping @Sendable (Ticket) async -> Void) -> Ticket {
        let supersession = Self.classify(text, relativeTo: inFlightText)
        if let current, !current.isCancelled {
            supersededCount += 1
            current.cancel()
        }
        generation += 1
        inFlightText = text
        let ticket = Ticket(generation: generation, text: text, supersession: supersession)
        current = Task { await work(ticket) }
        return ticket
    }

    /// Whether `ticket` still describes the newest dispatch.
    func isCurrent(_ ticket: Ticket) -> Bool {
        ticket.generation == generation
    }

    /// Whether a result produced for `ticket` may still be published.
    func mayPublish(_ ticket: Ticket) -> Bool {
        isCurrent(ticket)
    }

    func cancelPending() {
        current?.cancel()
        current = nil
    }

    static func classify(_ newText: String, relativeTo oldText: String) -> SearchQuerySupersession {
        let new = SearchText.normalizedKey(newText)
        let old = SearchText.normalizedKey(oldText)
        if new == old { return .none }
        if new.isEmpty || old.isEmpty { return .replacement }
        if new.hasPrefix(old) { return .extension }
        if old.hasPrefix(new) { return .backtrack }
        return .replacement
    }

    /// Characters appended when `newText` purely extends `oldText`, else nil.
    static func extensionDepth(of newText: String, over oldText: String) -> Int? {
        let new = SearchText.normalizedKey(newText)
        let old = SearchText.normalizedKey(oldText)
        guard new.hasPrefix(old), new.count > old.count else { return nil }
        return new.count - old.count
    }
}

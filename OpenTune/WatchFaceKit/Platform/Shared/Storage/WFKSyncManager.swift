import Foundation
import WatchFaceKitCore

/// Durable outbox for WatchConnectivity changes. The adapter drains pending
/// messages whenever the existing session becomes reachable; messages stay on
/// disk until `markSent` so nothing is lost while the devices are apart.
public actor WFKSyncManager {
    private struct StoredMessage {
        var message: WFKSyncMessage
        var attempts: Int
    }

    private let outboxURL: URL
    private var items: [StoredMessage] = []
    private var loaded = false

    public init(outboxURL: URL) {
        self.outboxURL = outboxURL
    }

    public func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: outboxURL) else {
            items = []
            return
        }
        let document = WFKOutboxCodec.decode(from: data)
        items = document.entries.compactMap { entry in
            guard let payload = entry.payload,
                  let message = WFKConnectivityCodec.decode(payload) else { return nil }
            return StoredMessage(message: message, attempts: entry.attempts)
        }
    }

    public var pendingCount: Int { items.count }

    public func pendingMessages() -> [WFKSyncMessage] {
        items.map(\.message)
    }

    /// Adds a message with coalescing: replaceable state (settings, snapshot,
    /// favorites, hello) keeps only the newest copy; design upserts and deletes
    /// for the same design collapse to the latest intent.
    public func enqueue(_ message: WFKSyncMessage) {
        switch message.kind {
        case .settingsUpdate, .snapshotUpdate, .favoriteTemplates, .hello:
            items.removeAll { $0.message.kind == message.kind }
        case .designUpsert:
            if let designID = message.designID ?? message.design?.id {
                items.removeAll {
                    ($0.message.kind == .designUpsert || $0.message.kind == .designDelete)
                        && ($0.message.designID == designID || $0.message.design?.id == designID)
                }
            }
        case .designDelete:
            if let designID = message.designID {
                items.removeAll {
                    ($0.message.kind == .designUpsert || $0.message.kind == .designDelete)
                        && ($0.message.designID == designID || $0.message.design?.id == designID)
                }
            }
        case .artworkRequest:
            if let artworkID = message.artworkID {
                items.removeAll {
                    $0.message.kind == .artworkRequest
                        && $0.message.artworkID == artworkID
                        && $0.message.artworkDesignID == message.artworkDesignID
                }
            }
        case .artworkAvailable, .nativeTemplateAvailable, .syncAck:
            break
        }
        items.append(StoredMessage(message: message, attempts: 0))
        if items.count > WFKOutboxCodec.maximumEntries {
            items = Array(items.suffix(WFKOutboxCodec.maximumEntries))
        }
        persist()
    }

    public func markSent(_ id: String) {
        let before = items.count
        items.removeAll { $0.message.id == id }
        if items.count != before { persist() }
    }

    /// Increments the attempt counter. After repeated failures the entry is
    /// dropped so a corrupted message cannot block the outbox forever.
    public func markFailed(_ id: String) {
        guard let index = items.firstIndex(where: { $0.message.id == id }) else { return }
        items[index].attempts += 1
        if items[index].attempts >= 24 {
            items.remove(at: index)
        }
        persist()
    }

    public func removeAll() {
        items.removeAll()
        persist()
    }

    private func persist() {
        let entries: [WFKOutboxEntry] = items.compactMap { stored in
            guard let payload = WFKConnectivityCodec.encode(stored.message) else { return nil }
            return WFKOutboxEntry(
                id: stored.message.id,
                createdAt: stored.message.createdAt,
                operation: stored.message.kind.outboxOperation,
                designID: stored.message.designID ?? stored.message.design?.id,
                templateID: stored.message.nativeTemplate?.presetID,
                attempts: stored.attempts,
                payload: payload
            )
        }
        let document = WFKOutboxDocument(entries: entries)
        guard let data = WFKOutboxCodec.encode(document) else { return }
        try? FileManager.default.createDirectory(at: outboxURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: outboxURL, options: .atomic)
    }
}

private extension WFKSyncMessage.Kind {
    var outboxOperation: WFKOutboxEntry.Operation {
        switch self {
        case .designUpsert: return .upsertDesign
        case .designDelete: return .deleteDesign
        case .settingsUpdate, .snapshotUpdate: return .settings
        case .favoriteTemplates, .hello: return .favoriteTemplates
        case .artworkRequest, .artworkAvailable: return .artwork
        case .nativeTemplateAvailable, .syncAck: return .settings
        }
    }
}

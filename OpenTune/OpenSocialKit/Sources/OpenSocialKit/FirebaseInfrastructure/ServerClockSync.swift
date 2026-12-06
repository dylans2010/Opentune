import Foundation
@preconcurrency import FirebaseDatabase

/// Tracks server-vs-local clock offset via RTDB `.info/serverTimeOffset` with monotonic fallback
/// so synchronized listening sessions stay tightly aligned across devices.
public actor ServerClockSync {
    private var offsetMs: Int64 = 0
    private var hasServerOffset: Bool = false
    private var lastAnchorMonotonicNanos: UInt64 = DispatchTime.now().uptimeNanoseconds
    private var lastAnchorServerMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)

    private var listenerToken: SocialListenerToken?
    private let listenerRegistry: ListenerRegistry
    private let diagnostics: SocialDiagnostics

    private static let scopeKey = "infrastructure:serverClockSync"

    public init(
        listenerRegistry: ListenerRegistry,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.listenerRegistry = listenerRegistry
        self.diagnostics = diagnostics
    }

    /// Starts observing RTDB `.info/serverTimeOffset`. No-ops safely if Firebase is unconfigured.
    public func start() async {
        guard listenerToken == nil else { return }
        let database: Database? = await MainActor.run {
            try? FirebaseBootstrap.shared.database()
        }
        guard let database else {
            SocialLogger.sync.debug("ServerClockSync skipped start: Firebase database not configured.")
            return
        }

        let offsetRef = database.reference(withPath: ".info/serverTimeOffset")
        let handle = offsetRef.observe(.value) { [weak self] snapshot in
            guard let offsetValue = snapshot.value as? NSNumber else { return }
            let serverOffsetMs = offsetValue.int64Value
            Task { [weak self] in
                await self?.applyServerOffset(serverOffsetMs)
            }
        }

        listenerToken = await listenerRegistry.registerDatabaseObserver(
            scope: Self.scopeKey,
            reference: offsetRef,
            handle: handle
        )
    }

    /// Stops observing `.info/serverTimeOffset`.
    public func stop() async {
        if let token = listenerToken {
            await listenerRegistry.remove(token)
            listenerToken = nil
        }
    }

    /// Applies an observed server offset (in milliseconds) and updates the monotonic anchor.
    public func applyServerOffset(_ newOffsetMs: Int64) async {
        let wallNowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let driftDelta = hasServerOffset ? Double(newOffsetMs - offsetMs) : 0
        offsetMs = newOffsetMs
        hasServerOffset = true
        lastAnchorMonotonicNanos = DispatchTime.now().uptimeNanoseconds
        lastAnchorServerMs = wallNowMs + newOffsetMs
        await diagnostics.recordSyncDrift(milliseconds: driftDelta)
    }

    /// Manually calibrates against a known server timestamp (e.g., from an HTTP/Firestore response).
    public func calibrate(serverTimestampMs: Int64) async {
        let localNowMs = Int64(Date().timeIntervalSince1970 * 1000)
        await applyServerOffset(serverTimestampMs - localNowMs)
    }

    /// Returns the estimated current server time in Unix epoch milliseconds.
    public func estimatedServerTimeMs() -> Int64 {
        let nowMonotonic = DispatchTime.now().uptimeNanoseconds
        if hasServerOffset && nowMonotonic >= lastAnchorMonotonicNanos {
            let elapsedMs = Int64((nowMonotonic - lastAnchorMonotonicNanos) / 1_000_000)
            return lastAnchorServerMs + elapsedMs
        }
        let wallNowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return wallNowMs + offsetMs
    }

    /// Current known offset in milliseconds (`serverTime - localWallTime`).
    public func currentOffsetMs() -> Int64 {
        offsetMs
    }

    /// Indicates whether at least one server offset sample has been received.
    public func isCalibrated() -> Bool {
        hasServerOffset
    }
}

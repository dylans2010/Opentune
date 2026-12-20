import Foundation

/// Coalesces rapid Sing seek requests so only the newest lyric tap drives a
/// real-time restart. Every request carries the playback generation it was
/// submitted under; older asynchronous activations detect the mismatch and stop.
@MainActor
final class SingSeekCoordinator {
    struct Request: Equatable {
        var seconds: Double
        var playWhenReady: Bool
    }

    private(set) var pending: Request?
    private(set) var isRunning = false
    private(set) var acceptedRequests = 0
    private(set) var coalescedRequests = 0

    /// Stores a request and returns true when the caller must start the worker loop.
    func enqueue(_ request: Request) -> Bool {
        acceptedRequests += 1
        if isRunning, pending != nil { coalescedRequests += 1 }
        pending = request
        if isRunning { return false }
        isRunning = true
        return true
    }

    /// Returns the newest pending request, dropping any intermediate taps.
    func takeLatest() -> Request? {
        let request = pending
        pending = nil
        return request
    }

    /// Ends the loop and releases any pending work.
    func cancel() {
        pending = nil
        isRunning = false
    }

    func finishIfDrained() -> Bool {
        if pending == nil {
            isRunning = false
            return true
        }
        return false
    }
}

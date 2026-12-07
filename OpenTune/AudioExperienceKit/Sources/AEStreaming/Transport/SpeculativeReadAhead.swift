import Foundation
import AEFoundation

/// Bounded read-ahead planner. It hands out at most `maximumInFlight` byte ranges within a fixed
/// window ahead of the playback position, so a slow link never triggers unbounded buffering.
public actor AESpeculativeReadAhead {
    public struct Request: Sendable, Hashable {
        public var id: UInt64
        public var range: ClosedRange<Int64>
        public init(id: UInt64, range: ClosedRange<Int64>) {
            self.id = id
            self.range = range
        }
    }

    private let windowBytes: Int64
    private let chunkBytes: Int64
    private let maximumInFlight: Int
    private let totalLength: Int64?

    private var position: Int64 = 0
    private var nextID: UInt64 = 1
    private var inFlight: [Request] = []
    private var creditedThrough: Int64 = -1
    private var cancelled = false
    private var issued = 0

    public init(
        windowBytes: Int64 = 2 * 1024 * 1024,
        chunkBytes: Int64 = 256 * 1024,
        maximumInFlight: Int = 4,
        totalLength: Int64? = nil
    ) {
        self.windowBytes = max(1, windowBytes)
        self.chunkBytes = max(1, chunkBytes)
        self.maximumInFlight = max(1, maximumInFlight)
        self.totalLength = totalLength
    }

    public func setPosition(_ byte: Int64) {
        position = max(0, byte)
    }

    public func cancel() {
        cancelled = true
        inFlight.removeAll()
    }

    /// Returns the next range to fetch, or nil when the window is full or the resource is complete.
    public func nextRequest() -> Request? {
        guard !cancelled, inFlight.count < maximumInFlight else { return nil }
        if let totalLength, position >= totalLength { return nil }

        let windowEnd = position + windowBytes - 1
        let highest = max(inFlight.map(\.range.upperBound).max() ?? (position - 1), creditedThrough)
        if highest >= windowEnd { return nil }
        if let totalLength, highest >= totalLength - 1 { return nil }

        let start = max(position, highest + 1)
        var end = start + chunkBytes - 1
        if let totalLength { end = min(end, totalLength - 1) }
        guard end >= start else { return nil }

        let request = Request(id: nextID, range: start...end)
        nextID += 1
        issued += 1
        inFlight.append(request)
        return request
    }

    public func complete(_ id: UInt64) {
        if let request = inFlight.first(where: { $0.id == id }) {
            creditedThrough = max(creditedThrough, request.range.upperBound)
        }
        inFlight.removeAll { $0.id == id }
    }

    public func issuedCount() -> Int { issued }
    public func inFlightCount() -> Int { inFlight.count }
}

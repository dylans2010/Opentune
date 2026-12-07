import Foundation
import AEFoundation

/// A packet queued for playback. `arrivalMicros` is a monotonic host timestamp supplied by the
/// transport; the buffer uses it to learn arrival variance, never to lie about media time.
public struct AEJitterPacket: Sendable, Hashable {
    public var sequence: UInt64
    public var mediaTimestampMicros: Int64
    public var arrivalMicros: Int64
    public var data: Data

    public init(sequence: UInt64, mediaTimestampMicros: Int64, arrivalMicros: Int64, data: Data) {
        self.sequence = sequence
        self.mediaTimestampMicros = mediaTimestampMicros
        self.arrivalMicros = arrivalMicros
        self.data = data
    }
}

public struct AEJitterStatistics: Sendable, Hashable, Codable {
    public var enqueued: Int
    public var dequeued: Int
    public var droppedOverflow: Int
    public var starvationEvents: Int
    public var targetDepth: Int
    public var currentDepth: Int
    public var bufferedBytes: Int
    public var maximumBytes: Int
    public var arrivalJitterMicros: Double

    public var isStarving: Bool { starvationEvents > 0 }
}

/// Bounded, lock-protected jitter buffer with an adaptive target depth.
///
/// The target grows when observed inter-arrival variance (EWMA) is high, but never beyond the hard
/// byte ceiling. It never grows the backing storage: the ceiling is enforced on every enqueue.
public final class AEAdaptiveJitterBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let maximumBytes: Int
    private let maximumPackets: Int
    private let minimumTargetDepth: Int
    private let maximumTargetDepth: Int

    private var packets: [AEJitterPacket] = []
    private var bufferedBytes = 0
    private var lastArrivalMicros: Int64?
    private var arrivalMean: Double = 0
    private var arrivalVariance: Double = 0
    private var targetDepth: Int

    private var enqueued = 0
    private var dequeued = 0
    private var droppedOverflow = 0
    private var starvationEvents = 0
    private var bytesPeak = 0

    public init(
        maximumBytes: Int = 8 * 1024 * 1024,
        maximumPackets: Int = 2_048,
        minimumTargetDepth: Int = 2,
        maximumTargetDepth: Int = 64
    ) {
        self.maximumBytes = max(1, maximumBytes)
        self.maximumPackets = max(1, maximumPackets)
        self.minimumTargetDepth = max(1, minimumTargetDepth)
        self.maximumTargetDepth = max(minimumTargetDepth, maximumTargetDepth)
        targetDepth = self.minimumTargetDepth
    }

    /// Adds a packet. Returns false when the packet was rejected to keep the buffer bounded.
    @discardableResult
    public func enqueue(_ packet: AEJitterPacket) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard packets.count < maximumPackets, bufferedBytes + packet.data.count <= maximumBytes else {
            droppedOverflow += 1
            return false
        }

        if let previous = lastArrivalMicros {
            let delta = Double(max(0, packet.arrivalMicros - previous))
            // Exponentially weighted mean and variance of inter-arrival time.
            let alpha = 0.125
            let difference = delta - arrivalMean
            arrivalMean += alpha * difference
            arrivalVariance = (1 - alpha) * (arrivalVariance + alpha * difference * difference)
            let depth = Int((arrivalVariance.squareRoot() / 1_000 * 2).rounded(.up)) + minimumTargetDepth
            targetDepth = min(maximumTargetDepth, max(minimumTargetDepth, depth))
        }
        lastArrivalMicros = packet.arrivalMicros

        // Keep packets ordered by media timestamp; out-of-order arrivals are a fact of life.
        if let index = packets.firstIndex(where: { $0.mediaTimestampMicros > packet.mediaTimestampMicros }) {
            packets.insert(packet, at: index)
        } else {
            packets.append(packet)
        }
        bufferedBytes += packet.data.count
        bytesPeak = max(bytesPeak, bufferedBytes)
        enqueued += 1
        return true
    }

    /// Removes the next packet. `nil` with a non-empty buffer means the queue has not reached its
    /// adaptive target depth yet; `nil` with an empty buffer is a starvation event.
    public func dequeue(requireTargetDepth: Bool = true) -> AEJitterPacket? {
        lock.lock()
        defer { lock.unlock() }
        if requireTargetDepth, packets.count < targetDepth, !packets.isEmpty {
            return nil
        }
        guard !packets.isEmpty else {
            starvationEvents += 1
            return nil
        }
        let packet = packets.removeFirst()
        bufferedBytes -= packet.data.count
        dequeued += 1
        return packet
    }

    public func statistics() -> AEJitterStatistics {
        lock.lock()
        defer { lock.unlock() }
        return AEJitterStatistics(
            enqueued: enqueued,
            dequeued: dequeued,
            droppedOverflow: droppedOverflow,
            starvationEvents: starvationEvents,
            targetDepth: targetDepth,
            currentDepth: packets.count,
            bufferedBytes: bufferedBytes,
            maximumBytes: maximumBytes,
            arrivalJitterMicros: arrivalVariance.squareRoot()
        )
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        packets.removeAll(keepingCapacity: true)
        bufferedBytes = 0
        lastArrivalMicros = nil
        arrivalMean = 0
        arrivalVariance = 0
        targetDepth = minimumTargetDepth
    }
}

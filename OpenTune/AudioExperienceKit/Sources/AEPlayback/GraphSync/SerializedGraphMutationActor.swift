import Foundation
import AEFoundation
import AEDSP

/// Serializes render-graph topology changes and crossfades between the old and new graphs.
///
/// The actor is the only writer of the active graph. A compiled graph is fully allocated before it is
/// published; the render path reads it and writes into preallocated storage.
public actor SerializedGraphMutationActor {
    private var current: CompiledRenderGraph?
    private var retiring: CompiledRenderGraph?
    private var crossfadeTotal: Int = 0
    private var crossfadeRemaining: Int = 0
    private var channelCount: Int = 2
    private var maximumBlockFrames: Int = 512
    private var inputStorage: [UnsafeMutablePointer<Double>] = []
    private var outputStorage: [UnsafeMutablePointer<Double>] = []
    private var oldStorage: [UnsafeMutablePointer<Double>] = []

    public init() {}

    public var activeGraph: CompiledRenderGraph? { current }
    public var isCrossfading: Bool { crossfadeRemaining > 0 }

    /// Installs a new graph. The previous graph keeps rendering during the equal-power fade.
    public func install(_ graph: CompiledRenderGraph, crossfadeFrames: Int = 256) {
        if let current {
            retiring = current
            crossfadeTotal = max(1, crossfadeFrames)
            crossfadeRemaining = crossfadeTotal
        }
        current = graph
        channelCount = max(1, graph.description.nodes.last?.outputChannelCount ?? 2)
        maximumBlockFrames = graph.maximumBlockFrames
        ensureStorage()
    }

    /// Removes the active graph (used when a session ends).
    public func clear() {
        current = nil
        retiring = nil
        crossfadeRemaining = 0
    }

    /// Releases the preallocated scratch storage. Call once when the playback session ends; the
    /// actor remains usable and will allocate fresh storage on the next `install`.
    public func shutdown() {
        for pointer in inputStorage { pointer.deallocate() }
        for pointer in outputStorage { pointer.deallocate() }
        for pointer in oldStorage { pointer.deallocate() }
        inputStorage = []
        outputStorage = []
        oldStorage = []
        current = nil
        retiring = nil
    }

    /// Renders one block through the active graph, crossfading during topology changes.
    ///
    /// Returns `nil` when no graph is installed or the block is larger than the compiled maximum.
    public func render(_ input: [[Double]], frames: Int) -> [[Double]]? {
        guard let current, frames > 0, frames <= maximumBlockFrames else { return nil }
        ensureStorage()
        let channels = max(1, min(channelCount, max(input.count, 1)))

        load(input, into: inputStorage, frames: frames, channels: channels)
        guard process(current, input: inputStorage, output: outputStorage, frames: frames) else { return nil }

        if let retiring, crossfadeRemaining > 0,
           process(retiring, input: inputStorage, output: oldStorage, frames: frames) {
            let elapsed = crossfadeTotal - crossfadeRemaining
            let progress = min(1, max(0, (Double(elapsed) + 0.5) / Double(crossfadeTotal)))
            let newWeight = sin(progress * .pi / 2)
            let oldWeight = cos(progress * .pi / 2)
            var blended = [[Double]](repeating: [Double](repeating: 0, count: frames), count: channels)
            for channel in 0..<channels {
                for frame in 0..<frames {
                    blended[channel][frame] = outputStorage[channel][frame] * newWeight
                        + oldStorage[channel][frame] * oldWeight
                }
            }
            crossfadeRemaining = max(0, crossfadeRemaining - frames)
            if crossfadeRemaining == 0 { self.retiring = nil }
            return blended
        }

        var result = [[Double]](repeating: [Double](repeating: 0, count: frames), count: channels)
        for channel in 0..<channels {
            for frame in 0..<frames { result[channel][frame] = outputStorage[channel][frame] }
        }
        return result
    }

    // MARK: Internals

    private func ensureStorage() {
        guard inputStorage.count != channelCount || (inputStorage.first.map { _ in false } ?? true) else { return }
        for pointer in inputStorage { pointer.deallocate() }
        for pointer in outputStorage { pointer.deallocate() }
        for pointer in oldStorage { pointer.deallocate() }
        inputStorage = (0..<channelCount).map { _ in .allocate(capacity: maximumBlockFrames) }
        outputStorage = (0..<channelCount).map { _ in .allocate(capacity: maximumBlockFrames) }
        oldStorage = (0..<channelCount).map { _ in .allocate(capacity: maximumBlockFrames) }
        for storage in [inputStorage, outputStorage, oldStorage] {
            for pointer in storage { pointer.initialize(repeating: 0, count: maximumBlockFrames) }
        }
    }

    private func load(_ input: [[Double]], into storage: [UnsafeMutablePointer<Double>], frames: Int, channels: Int) {
        for channel in 0..<channels {
            let source = channel < input.count ? input[channel] : []
            let count = min(frames, source.count)
            for frame in 0..<count { storage[channel][frame] = source[frame] }
            if count < frames {
                for frame in count..<frames { storage[channel][frame] = 0 }
            }
        }
    }

    private func process(
        _ graph: CompiledRenderGraph,
        input: [UnsafeMutablePointer<Double>],
        output: [UnsafeMutablePointer<Double>],
        frames: Int
    ) -> Bool {
        let channels = min(input.count, output.count)
        var inputPointers: [UnsafePointer<Double>?] = (0..<channels).map { UnsafePointer(input[$0]) }
        var outputPointers: [UnsafeMutablePointer<Double>?] = (0..<channels).map { output[$0] }
        return inputPointers.withUnsafeMutableBufferPointer { inputBuffer in
            outputPointers.withUnsafeMutableBufferPointer { outputBuffer in
                guard let inputBase = inputBuffer.baseAddress, let outputBase = outputBuffer.baseAddress else {
                    return false
                }
                return graph.process(input: inputBase, output: outputBase, frames: frames)
            }
        }
    }
}

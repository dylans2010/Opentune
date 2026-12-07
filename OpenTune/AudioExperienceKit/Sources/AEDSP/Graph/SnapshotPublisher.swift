import AEFoundation
import CAERuntime
import Foundation

/// Publishes immutable compiled graphs to the real-time thread without locks.
///
/// The control thread compiles a graph, then publishes a pointer into a triple-buffered epoch cell
/// from `CAERuntime`. `acquire()` on the render thread performs one atomic load and one pointer
/// dereference; it never allocates and never blocks. Older graphs stay alive in `retained` until
/// well after they can no longer be observed.
public final class AEGraphSnapshotPublisher: @unchecked Sendable {
    private let cell: OpaquePointer
    private let controlLock = NSLock()
    private var retained: [CompiledRenderGraph] = []
    private var generation: UInt64 = 0

    public init(initial: CompiledRenderGraph) {
        guard let cell = ae_epoch_create(8, 8) else {
            fatalError("Unable to allocate the graph snapshot cell.")
        }
        self.cell = cell
        publish(initial)
    }

    deinit {
        ae_epoch_destroy(cell)
    }

    /// Control-thread publish. Keeps the previous graphs alive for a generous grace period.
    public func publish(_ graph: CompiledRenderGraph) {
        controlLock.lock()
        defer { controlLock.unlock() }
        retained.append(graph)
        if retained.count > 8 { retained.removeFirst(retained.count - 8) }

        guard let slot = ae_epoch_begin_write(cell) else { return }
        let pointer = Unmanaged.passUnretained(graph).toOpaque()
        slot.assumingMemoryBound(to: UInt64.self).pointee = UInt64(UInt(bitPattern: pointer))
        ae_epoch_publish(cell)
        generation = ae_epoch_generation(cell)
    }

    /// Real-time safe read of the current graph.
    public func acquire() -> CompiledRenderGraph? {
        guard let slot = ae_epoch_acquire(cell) else { return nil }
        let bits = slot.assumingMemoryBound(to: UInt64.self).pointee
        guard bits != 0, let pointer = UnsafeRawPointer(bitPattern: UInt(bits)) else { return nil }
        return Unmanaged<CompiledRenderGraph>.fromOpaque(pointer).takeUnretainedValue()
    }

    public var publishedGeneration: UInt64 {
        controlLock.lock()
        defer { controlLock.unlock() }
        return generation
    }
}

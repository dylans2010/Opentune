import Foundation
#if canImport(Metal)
import Metal
#endif

/// Optional Metal scorer for large exact cosine batches.
///
/// Dispatch overhead dominates for small candidate sets, so the scorer refuses
/// to run below `minimumRows`. Callers keep a CPU path and compare results in
/// the package tests.
public final class VectorScoringMetal: @unchecked Sendable {
    public static let shared = VectorScoringMetal()
    /// Measured crossover on Apple silicon at 96 dimensions: 4k rows favour the
    /// CPU (1.3 ms vs 1.4 ms), 32k rows favour the GPU (3.4 ms vs 12.4 ms).
    public static let minimumRows = 16_384

    #if canImport(Metal)
    private let queue: MTLCommandQueue?
    private let pipeline: MTLComputePipelineState?
    private let device: MTLDevice?
    #endif

    private let lock = NSLock()
    private(set) var lastUsedGPU = false
    private(set) var dispatchCount = 0

    public init() {
        #if canImport(Metal)
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        self.queue = device?.makeCommandQueue()
        self.pipeline = VectorScoringMetal.makePipeline(device: device)
        #endif
    }

    public var isAvailable: Bool {
        #if canImport(Metal)
        return pipeline != nil
        #else
        return false
        #endif
    }

    #if canImport(Metal)
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    kernel void cosine_batch(
        device const float *query [[buffer(0)]],
        device const float *matrix [[buffer(1)]],
        device float *output [[buffer(2)]],
        constant uint &rows [[buffer(3)]],
        constant uint &dim [[buffer(4)]],
        uint gid [[thread_position_in_grid]])
    {
        if (gid >= rows) { return; }
        float dot = 0.0f;
        float nq = 0.0f;
        float nr = 0.0f;
        for (uint d = 0; d < dim; ++d) {
            float q = query[d];
            float r = matrix[gid * dim + d];
            dot += q * r;
            nq += q * q;
            nr += r * r;
        }
        output[gid] = (nq <= 1e-9f || nr <= 1e-9f) ? 0.0f : dot / sqrt(nq * nr);
    }
    """

    private static func makePipeline(device: MTLDevice?) -> MTLComputePipelineState? {
        guard let device else { return nil }
        guard let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        guard let function = library.makeFunction(name: "cosine_batch") else { return nil }
        return try? device.makeComputePipelineState(function: function)
    }
    #endif

    /// Returns one cosine score per row, or nil when GPU use is not justified.
    public func scores(query: [Float], matrix: [Float], rows: Int, dim: Int) -> [Float]? {
        guard rows >= Self.minimumRows, dim > 0, matrix.count >= rows * dim, query.count >= dim else { return nil }
        #if canImport(Metal)
        guard let device, let queue, let pipeline else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let byteCount = rows * dim * MemoryLayout<Float>.stride
        guard let queryBuffer = device.makeBuffer(bytes: query, length: dim * MemoryLayout<Float>.stride, options: .storageModeShared),
              let matrixBuffer = device.makeBuffer(bytes: matrix, length: byteCount, options: .storageModeShared),
              let outputBuffer = device.makeBuffer(length: rows * MemoryLayout<Float>.stride, options: .storageModeShared),
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return nil }

        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(queryBuffer, offset: 0, index: 0)
        encoder.setBuffer(matrixBuffer, offset: 0, index: 1)
        encoder.setBuffer(outputBuffer, offset: 0, index: 2)
        var rowsValue = UInt32(rows)
        var dimValue = UInt32(dim)
        encoder.setBytes(&rowsValue, length: MemoryLayout<UInt32>.size, index: 3)
        encoder.setBytes(&dimValue, length: MemoryLayout<UInt32>.size, index: 4)
        let width = pipeline.threadExecutionWidth
        let threads = MTLSize(width: width, height: 1, depth: 1)
        let grid = MTLSize(width: (rows + width - 1) / width * width, height: 1, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: threads)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { return nil }
        let pointer = outputBuffer.contents().bindMemory(to: Float.self, capacity: rows)
        lastUsedGPU = true
        dispatchCount += 1
        return Array(UnsafeBufferPointer(start: pointer, count: rows))
        #else
        return nil
        #endif
    }
}

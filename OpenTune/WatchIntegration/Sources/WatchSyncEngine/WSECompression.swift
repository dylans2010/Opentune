import Compression
import Foundation

public struct WSECompressionBenchmark: Sendable, Equatable {
    public var algorithm: WSECompressionAlgorithm
    public var compressedBytes: Int
    public var compressSeconds: TimeInterval
    public var decompressSeconds: TimeInterval

    public init(algorithm: WSECompressionAlgorithm, compressedBytes: Int, compressSeconds: TimeInterval, decompressSeconds: TimeInterval) {
        self.algorithm = algorithm
        self.compressedBytes = compressedBytes
        self.compressSeconds = compressSeconds
        self.decompressSeconds = decompressSeconds
    }
}

/// Apple Compression framework wrapper. File APIs stream in 64 KB chunks so a
/// large library never has to sit in memory twice.
public enum WSECompression {
    private static let chunkSize = 64 * 1024

    private static func rawAlgorithm(_ algorithm: WSECompressionAlgorithm) -> compression_algorithm {
        switch algorithm {
        case .lzfse: return COMPRESSION_LZFSE
        case .lz4: return COMPRESSION_LZ4
        case .zlib: return COMPRESSION_ZLIB
        }
    }

    public static func compressData(_ data: Data, algorithm: WSECompressionAlgorithm = .lzfse) throws -> Data {
        var output = Data()
        output.reserveCapacity(max(64, data.count / 2))
        try stream(input: data, algorithm: algorithm, encode: true) { chunk in
            output.append(contentsOf: chunk)
        }
        return output
    }

    public static func decompressData(_ data: Data, algorithm: WSECompressionAlgorithm = .lzfse, maximumSize: Int) throws -> Data {
        var output = Data()
        try stream(input: data, algorithm: algorithm, encode: false) { chunk in
            guard output.count + chunk.count <= maximumSize else {
                throw WSEError.snapshotTooLarge(Int64(output.count + chunk.count))
            }
            output.append(contentsOf: chunk)
        }
        return output
    }

    /// Compresses a file into another file and returns both sizes.
    public static func compressFile(at source: URL, to destination: URL, algorithm: WSECompressionAlgorithm = .lzfse) throws -> (compressedSize: Int64, uncompressedSize: Int64) {
        let sourceHandle = try FileHandle(forReadingFrom: source)
        defer { try? sourceHandle.close() }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let destinationHandle = try FileHandle(forWritingTo: destination)
        defer { try? destinationHandle.close() }
        var inputBytes: Int64 = 0
        var outputBytes: Int64 = 0
        var streamState = try makeStream(algorithm: algorithm, encode: true)
        defer { compression_stream_destroy(&streamState) }

        var finished = false
        while !finished {
            autoreleasepool {
                let chunk = (try? sourceHandle.read(upToCount: chunkSize)) ?? Data()
                if chunk.isEmpty { finished = true }
                inputBytes += Int64(chunk.count)
                let isFinal = finished
                do {
                    try pump(stream: &streamState, input: chunk, isFinal: isFinal) { produced in
                        try destinationHandle.write(contentsOf: produced)
                        outputBytes += Int64(produced.count)
                    }
                } catch {
                    finished = true
                }
            }
        }
        return (outputBytes, inputBytes)
    }

    /// Decompresses a file into another file. Refuses output larger than
    /// `expectedUncompressedSize` (when given) or `maximumSize`.
    public static func decompressFile(at source: URL, to destination: URL, algorithm: WSECompressionAlgorithm = .lzfse, expectedUncompressedSize: Int64? = nil, maximumSize: Int64 = WSEConstants.maximumSnapshotBytes) throws -> Int64 {
        let sourceHandle = try FileHandle(forReadingFrom: source)
        defer { try? sourceHandle.close() }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let destinationHandle = try FileHandle(forWritingTo: destination)
        defer { try? destinationHandle.close() }
        var streamState = try makeStream(algorithm: algorithm, encode: false)
        defer { compression_stream_destroy(&streamState) }
        var outputBytes: Int64 = 0
        let limit = expectedUncompressedSize ?? maximumSize
        var finished = false
        while !finished {
            try autoreleasepool {
                let chunk = try sourceHandle.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { finished = true }
                try pump(stream: &streamState, input: chunk, isFinal: finished) { produced in
                    outputBytes += Int64(produced.count)
                    guard outputBytes <= limit, outputBytes <= maximumSize else {
                        throw WSEError.snapshotTooLarge(outputBytes)
                    }
                    try destinationHandle.write(contentsOf: produced)
                }
            }
        }
        return outputBytes
    }

    /// Measures compression on representative data. Used by tests and the
    /// debug diagnostics screen; never run at launch in release builds.
    public static func benchmark(_ data: Data, algorithms: [WSECompressionAlgorithm] = WSECompressionAlgorithm.allCases) -> [WSECompressionBenchmark] {
        algorithms.compactMap { algorithm in
            let startEncode = DispatchTime.now().uptimeNanoseconds
            guard let compressed = try? compressData(data, algorithm: algorithm) else { return nil }
            let encodeEnd = DispatchTime.now().uptimeNanoseconds
            _ = try? decompressData(compressed, algorithm: algorithm, maximumSize: max(data.count * 4, 1))
            let decodeEnd = DispatchTime.now().uptimeNanoseconds
            return WSECompressionBenchmark(
                algorithm: algorithm,
                compressedBytes: compressed.count,
                compressSeconds: Double(encodeEnd - startEncode) / 1_000_000_000,
                decompressSeconds: Double(decodeEnd - encodeEnd) / 1_000_000_000
            )
        }
    }

    // MARK: - Stream plumbing

    private static func makeStream(algorithm: WSECompressionAlgorithm, encode: Bool) throws -> compression_stream {
        let placeholder = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { placeholder.deallocate() }
        var streamState = compression_stream(
            dst_ptr: placeholder,
            dst_size: 0,
            src_ptr: placeholder,
            src_size: 0,
            state: nil
        )
        let status = compression_stream_init(
            &streamState,
            encode ? COMPRESSION_STREAM_ENCODE : COMPRESSION_STREAM_DECODE,
            rawAlgorithm(algorithm)
        )
        guard status == COMPRESSION_STATUS_OK else { throw WSEError.compressionFailed }
        return streamState
    }

    private static func stream(input: Data, algorithm: WSECompressionAlgorithm, encode: Bool, sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        var streamState = try makeStream(algorithm: algorithm, encode: encode)
        defer { compression_stream_destroy(&streamState) }
        try pump(stream: &streamState, input: input, isFinal: true, sink: sink)
    }

    private static func pump(stream streamState: inout compression_stream, input: Data, isFinal: Bool, sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { buffer.deallocate() }
        try input.withUnsafeBytes { raw in
            let base: UnsafePointer<UInt8> = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(buffer)
            streamState.src_ptr = base
            streamState.src_size = raw.count
            var iterations = 0
            while true {
                iterations += 1
                guard iterations < 100_000 else { throw WSEError.compressionFailed }
                let finalizing = isFinal && streamState.src_size == 0
                streamState.dst_ptr = buffer
                streamState.dst_size = chunkSize
                let flags = finalizing ? Int(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
                let status = compression_stream_process(&streamState, Int32(flags))
                if status == COMPRESSION_STATUS_ERROR { throw WSEError.compressionFailed }
                let produced = chunkSize - streamState.dst_size
                if produced > 0 {
                    try sink(UnsafeRawBufferPointer(start: buffer, count: produced))
                }
                if status == COMPRESSION_STATUS_END { break }
                if streamState.src_size == 0 {
                    if !isFinal { break }
                    // After a finalize call that produced nothing, the stream is done.
                    if finalizing && produced == 0 { break }
                    continue
                }
                if produced == 0 {
                    // Input remains but no progress was made.
                    throw WSEError.compressionFailed
                }
            }
        }
    }
}

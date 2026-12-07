import Foundation
import AEFoundation

/// A content-addressed partial download store with atomic chunk writes and resume support.
///
/// The partial file is the source of truth for the resume offset: a crash can lose at most the
/// in-flight chunk, and the next attempt continues at the exact byte that was last durably written.
public actor AEResumablePartialStreamStore {
    public let identifier: String
    public let partialURL: URL
    public let finalURL: URL

    private var handle: FileHandle?
    private var writtenBytes: Int64 = 0
    private var closed = false

    public init(root: URL, identifier: String, fileExtension: String = "ae") throws(AEError) {
        let sanitized = Self.sanitizeIdentifier(identifier)
        let directory = root.appendingPathComponent("PartialStreams", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .io("Unable to create the partial stream directory.", url: directory)
        }
        self.identifier = identifier
        partialURL = directory.appendingPathComponent("\(sanitized).part")
        finalURL = directory.appendingPathComponent("\(sanitized).\(fileExtension)")

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: partialURL.path) {
            guard fileManager.createFile(atPath: partialURL.path, contents: nil, attributes: [
                .posixPermissions: 0o600,
            ]) else {
                throw .io("Unable to create the partial stream file.", url: partialURL)
            }
        }
        let attributes = try? fileManager.attributesOfItem(atPath: partialURL.path)
        writtenBytes = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Durable bytes already present.
    public func resumeOffset() -> Int64 { writtenBytes }

    /// Appends bytes at the current end. Rejects a gap rather than fabricating data.
    public func append(_ data: Data) throws(AEError) {
        try append(data, at: writtenBytes)
    }

    /// Writes bytes at a specific offset. Re-writing an existing byte range replaces it (safe retry).
    public func append(_ data: Data, at offset: Int64) throws(AEError) {
        guard !closed else { throw AEError(code: .invalidState, message: "The partial store is closed.") }
        guard offset >= 0, offset <= writtenBytes else {
            throw AEError(
                code: .invalidArgument,
                message: "Refusing to write at \(offset); next contiguous byte is \(writtenBytes)."
            )
        }
        let fileHandle = try openHandle()
        do {
            try fileHandle.seek(toOffset: UInt64(offset))
            try fileHandle.write(contentsOf: data)
            try fileHandle.synchronize()
        } catch {
            throw .io("Failed while writing the partial stream.", url: partialURL)
        }
        writtenBytes = max(writtenBytes, offset + Int64(data.count))
    }

    /// Closes the partial file and atomically promotes it to its final name.
    @discardableResult
    public func finish(expectedLength: Int64? = nil) throws(AEError) -> URL {
        guard !closed else { throw AEError(code: .invalidState, message: "The partial store is closed.") }
        if let expectedLength, writtenBytes != expectedLength {
            throw AEError(
                code: .malformedContainer,
                message: "Partial stream has \(writtenBytes) of \(expectedLength) bytes.",
                context: ["received": "\(writtenBytes)", "expected": "\(expectedLength)"]
            )
        }
        try? handle?.close()
        handle = nil
        closed = true
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: finalURL.path) {
                try fileManager.removeItem(at: finalURL)
            }
            try fileManager.moveItem(at: partialURL, to: finalURL)
        } catch {
            throw .io("Unable to finalize the streamed file.", url: finalURL)
        }
        return finalURL
    }

    /// Deletes partial state. Never touches finalized files.
    public func discard() {
        try? handle?.close()
        handle = nil
        closed = true
        try? FileManager.default.removeItem(at: partialURL)
    }

    private func openHandle() throws(AEError) -> FileHandle {
        if let handle { return handle }
        do {
            let fileHandle = try FileHandle(forUpdating: partialURL)
            handle = fileHandle
            return fileHandle
        } catch {
            throw .io("Unable to open the partial stream file.", url: partialURL)
        }
    }

    // MARK: Naming

    static func sanitizeIdentifier(_ identifier: String) -> String {
        let digest = AESHA256.hexDigest(identifier)
        let prefix = String(digest.prefix(32))
        return prefix.isEmpty ? "stream" : prefix
    }
}

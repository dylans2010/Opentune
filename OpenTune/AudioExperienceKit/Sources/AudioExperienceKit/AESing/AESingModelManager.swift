import Foundation

/// The Listenify Engine is fully native and has no downloadable or on-disk
/// model. This small type is kept for API compatibility and never reads,
/// compiles or touches any third-party model files.
public final class AESingModelManager: @unchecked Sendable {
    private let lock = NSLock()
    private var modelsDirectory: URL?

    public init(modelsDirectory: URL? = nil) {
        self.modelsDirectory = modelsDirectory
    }

    public func configure(modelsDirectory: URL?) {
        lock.withLock { self.modelsDirectory = modelsDirectory }
    }

    public var directory: URL? {
        lock.withLock { modelsDirectory }
    }

    public func packageURL(for descriptor: AESingModelDescriptor = .listenifyNative) -> URL? {
        nil
    }

    public func compiledModelURL(for descriptor: AESingModelDescriptor = .listenifyNative) -> URL? {
        nil
    }

    public func isModelAvailable() -> Bool { true }

    public func prepareModel(for descriptor: AESingModelDescriptor = .listenifyNative) async throws -> URL {
        URL(fileURLWithPath: "/dev/null")
    }
}

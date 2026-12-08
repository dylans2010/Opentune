import Foundation
import os

/// Generated audio, kept so nothing is synthesized twice.
///
/// A cue is looked for in memory, then on disk, and only then rendered — off
/// the main thread, once, however many callers ask at the same time. Files
/// live in a directory named after the synthesis configuration, so audio from
/// another synthesis version or sample rate is never read and is removed the
/// first time this cache touches the disk. A file that is truncated, altered
/// or otherwise unreadable is deleted and rendered again.
public actor SonicAudioCache {
    public typealias Renderer = @Sendable (SonicCue, Double) -> SonicBuffer

    public nonisolated let configuration: SonicConfiguration

    private nonisolated let memory = OSAllocatedUnfairLock<[SonicCue: SonicPCMStorage]>(initialState: [:])
    private let renderer: Renderer
    private var inFlight: [SonicCue: Task<SonicPCMStorage, Never>] = [:]
    private var didPrune = false

    public init(configuration: SonicConfiguration, renderer: @escaping Renderer = { $0.render(sampleRate: $1) }) {
        self.configuration = configuration
        self.renderer = renderer
    }

    /// Where this configuration's audio is persisted, if anywhere.
    public nonisolated var directory: URL? {
        configuration.persistentCacheDirectory?.appendingPathComponent(configuration.fingerprint, isDirectory: true)
    }

    /// The cue if it is already in memory. Never blocks on synthesis.
    public nonisolated func cached(_ cue: SonicCue) -> SonicPCMStorage? {
        memory.withLock { $0[cue] }
    }

    /// The cue, from memory, from disk, or freshly rendered.
    public func storage(for cue: SonicCue) async -> SonicPCMStorage {
        if let cached = cached(cue) { return cached }
        if let pending = inFlight[cue] { return await pending.value }
        pruneStaleConfigurations()
        let file = directory?.appendingPathComponent(cue.cacheName).appendingPathExtension("sonic")
        let sampleRate = configuration.sampleRate
        let renderer = renderer
        let task = Task.detached(priority: .userInitiated) {
            if let file, let buffer = Self.read(file, sampleRate: sampleRate) {
                return SonicPCMStorage(buffer)
            }
            let buffer = renderer(cue, sampleRate)
            if let file { Self.write(buffer, to: file) }
            return SonicPCMStorage(buffer)
        }
        inFlight[cue] = task
        let storage = await task.value
        inFlight[cue] = nil
        memory.withLock { $0[cue] = storage }
        return storage
    }

    /// Makes `cues` ready, in order, stopping early if the task is cancelled.
    public func prepare(_ cues: [SonicCue]) async {
        for cue in cues {
            guard !Task.isCancelled else { return }
            _ = await storage(for: cue)
        }
    }

    /// Drops everything held in memory; persisted audio stays.
    public nonisolated func purgeMemory() {
        memory.withLock { $0.removeAll() }
    }

    /// Deletes every persisted file, of this configuration and any other,
    /// once any render still under way has written its own.
    public func removePersistedAudio() async {
        for task in Array(inFlight.values) {
            _ = await task.value
        }
        guard let base = configuration.persistentCacheDirectory else { return }
        try? FileManager.default.removeItem(at: base)
    }

    /// Removes audio persisted for any other synthesis version or sample rate.
    private func pruneStaleConfigurations() {
        guard !didPrune, let base = configuration.persistentCacheDirectory else { return }
        didPrune = true
        let manager = FileManager.default
        let entries = (try? manager.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent != configuration.fingerprint {
            try? manager.removeItem(at: entry)
        }
    }

    // MARK: File format

    private static let magic: UInt32 = 0x534E_4B31 // "SNK1"
    private static let headerSize = 4 + 4 + 8 + 8 + 4 + 8

    /// Header (magic, synthesis version, sample rate, frame count, channel
    /// count, checksum of the samples), then the left channel, then the right,
    /// as native 32-bit floats.
    static func encode(_ buffer: SonicBuffer) -> Data {
        var samples = Data(capacity: buffer.frameCount * 8)
        buffer.left.withUnsafeBytes { samples.append(contentsOf: $0) }
        buffer.right.withUnsafeBytes { samples.append(contentsOf: $0) }
        var data = Data(capacity: headerSize + samples.count)
        func append<T>(_ value: T) {
            withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
        }
        append(magic)
        append(UInt32(SonicConfiguration.synthesisVersion))
        append(buffer.sampleRate)
        append(UInt64(buffer.frameCount))
        append(UInt32(2))
        append(checksum(samples))
        data.append(samples)
        return data
    }

    static func decode(_ data: Data, sampleRate: Double) -> SonicBuffer? {
        guard data.count > headerSize else { return nil }
        var cursor = 0
        func read<T>(_ type: T.Type) -> T {
            defer { cursor += MemoryLayout<T>.size }
            return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: cursor, as: T.self) }
        }
        guard read(UInt32.self) == magic,
              read(UInt32.self) == UInt32(SonicConfiguration.synthesisVersion),
              read(Double.self) == sampleRate else { return nil }
        let frames = read(UInt64.self)
        guard read(UInt32.self) == 2, frames > 0, frames < 1 << 28 else { return nil }
        let stored = read(UInt64.self)
        let count = Int(frames)
        let samples = data.subdata(in: headerSize..<data.count)
        guard samples.count == count * 8, checksum(samples) == stored else { return nil }
        let channels = samples.withUnsafeBytes { raw -> ([Float], [Float]) in
            let floats = raw.bindMemory(to: Float.self)
            return (Array(floats[0..<count]), Array(floats[count..<(2 * count)]))
        }
        let buffer = SonicBuffer(left: channels.0, right: channels.1, sampleRate: sampleRate)
        return buffer.isFinite ? buffer : nil
    }

    /// 64-bit FNV-1a, over eight bytes at a time.
    static func checksum(_ data: Data) -> UInt64 {
        data.withUnsafeBytes { raw in
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325
            let words = raw.count / 8
            for index in 0..<words {
                hash = (hash ^ raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)) &* 0x0000_0100_0000_01B3
            }
            for index in (words * 8)..<raw.count {
                hash = (hash ^ UInt64(raw[index])) &* 0x0000_0100_0000_01B3
            }
            return hash
        }
    }

    private static func read(_ file: URL, sampleRate: Double) -> SonicBuffer? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        guard let buffer = decode(data, sampleRate: sampleRate) else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return buffer
    }

    private static func write(_ buffer: SonicBuffer, to file: URL) {
        let manager = FileManager.default
        var directory = file.deletingLastPathComponent()
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            // Regenerable, so it has no place in a backup.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            try encode(buffer).write(to: file, options: .atomic)
        } catch {
            try? manager.removeItem(at: file)
        }
    }
}

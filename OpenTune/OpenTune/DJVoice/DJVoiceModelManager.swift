import Foundation
import OpenTuneCore

// MARK: - Voice model manager
//
// Owns the optional on-demand voice-model download. The model is never
// bundled and never downloaded unless the user enables "Use Voice Model
// for DJ" (UserDefaults key `djvoice.useVoiceModel`) or taps download in
// model settings. The DJ works fully without it via the system voice.
//
// Files come from Hugging Face (`aufklarer/Kokoro-82M-CoreML`, FP16) and
// land under Application Support/OpenTune/DJVoice/Models, excluded from
// backup. Downloads are chunked Range requests, so an interrupted
// download resumes from the partial file instead of starting over.
// Integrity is size-checked against the Hugging Face file manifest at
// download time and SHA-256-checked against the hashes recorded at
// install time on every later verification — no published upstream
// SHA-256 exists for these files, so no hash is invented (see
// KOKORO-RESEARCH.md); the recorded hashes are the install-time truth.

actor DJVoiceModelManager {
    /// Hugging Face repo id of the CoreML voice model (FP16 reference).
    static let modelIdentifier = "aufklarer/Kokoro-82M-CoreML"
    /// Version string shown in status and baked into cache keys.
    static let modelVersion = "1.0"

    /// Authoritative model root. The loader's cache layout lives inside
    /// it (`models--<org>--<repo>/snapshots/<revision>/`).
    nonisolated static var modelDirectory: URL {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("DJVoice", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    var modelDirectory: URL { Self.modelDirectory }
    var modelVersion: String { Self.modelVersion }

    private static let stateFileName = "model-state.json"
    private static let chunkSize: Int64 = 8 * 1024 * 1024

    private struct ModelState: Codable {
        struct FileState: Codable {
            var size: Int64
            var sha256: String
        }
        var version: String
        var revision: String
        var installedAt: Date
        var files: [String: FileState]
    }

    private struct HFModelInfo: Decodable {
        var sha: String?
    }

    private struct HFTreeEntry: Decodable {
        var path: String
        var size: Int64?
        var type: String?
    }

    private let session = URLSession(configuration: .default)
    private var downloadTask: Task<Void, Error>?
    private var lastProgress: Double?

    init() {}

    // MARK: - Status

    /// Cheap on-disk check used by engine availability gating. The
    /// thorough check is `status()`.
    nonisolated static func isInstalledOnDisk() -> Bool {
        let stateURL = modelDirectory.appendingPathComponent(stateFileName)
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(ModelState.self, from: data) else {
            return false
        }
        return state.version == modelVersion && !state.files.isEmpty
    }

    func status() async -> DJVoiceModelStatus {
        if downloadTask != nil, let progress = lastProgress {
            return .downloading(progress: progress)
        }
        guard let state = readState() else { return .notInstalled }
        guard state.version == Self.modelVersion else { return .notInstalled }
        for (relativePath, fileState) in state.files {
            let url = snapshotDirectory(revision: state.revision)
                .appendingPathComponent(relativePath)
            guard let size = fileSize(at: url), size == fileState.size else {
                return .notInstalled
            }
        }
        return .installed(version: state.version)
    }

    // MARK: - Download

    /// Downloads the model with progress. Joins an in-flight download
    /// instead of starting a second one. Only the caller
    /// (`DJVoiceManager.ensureModelInstalled`) decides *when* to call
    /// this — this manager never starts a download on its own.
    func download(progress: @escaping (Double) -> Void) async throws {
        if let inFlight = downloadTask {
            try await inFlight.value
            return
        }
        let task = Task<Void, Error> {
            try await self.performDownload(progress: progress)
        }
        downloadTask = task
        do {
            try await task.value
        } catch {
            downloadTask = nil
            lastProgress = nil
            throw error
        }
        downloadTask = nil
        lastProgress = nil
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        lastProgress = nil
    }

    private func performDownload(progress: @escaping (Double) -> Void) async throws {
        let manifest = try await fetchManifest()
        let wanted = manifest.files.filter { $0.type == "file" && Self.isWanted(path: $0.path) && $0.size != nil }
        guard !wanted.isEmpty else {
            throw DJVoiceError.generationFailed("The voice model listing came back empty.")
        }
        let totalBytes = wanted.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        guard totalBytes > 0 else {
            throw DJVoiceError.generationFailed("The voice model listing came back empty.")
        }
        let snapshot = snapshotDirectory(revision: manifest.revision)
        try FileManager.default.createDirectory(
            at: snapshot, withIntermediateDirectories: true)
        try excludeFromBackup(Self.modelDirectory)
        var downloadedBytes: Int64 = 0
        var recorded: [String: ModelState.FileState] = [:]
        for entry in wanted {
            try Task.checkCancellation()
            let size = entry.size ?? 0
            let finalURL = snapshot.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(
                at: finalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileSize(at: finalURL) == size {
                downloadedBytes += size
            } else {
                let fileURL = URL(string: "https://huggingface.co/\(Self.modelIdentifier)/resolve/\(manifest.revision)/\(percentEncodedPath(entry.path))")!
                downloadedBytes += try await downloadFile(
                    from: fileURL, to: finalURL, expectedSize: size,
                    alreadyDownloaded: downloadedBytes, totalBytes: totalBytes,
                    progress: progress)
            }
            progress(Double(downloadedBytes) / Double(totalBytes))
            lastProgress = Double(downloadedBytes) / Double(totalBytes)
            guard let hash = SingSHA256.hashFile(at: finalURL) else {
                throw DJVoiceError.generationFailed("The voice model download failed verification.")
            }
            recorded[entry.path] = ModelState.FileState(size: size, sha256: hash)
        }
        let state = ModelState(
            version: Self.modelVersion, revision: manifest.revision,
            installedAt: Date(), files: recorded)
        try writeState(state)
    }

    /// Chunked Range download with resume from a partial file. Each chunk
    /// is one `URLSession.data` request, so cancellation between chunks
    /// is immediate and progress is exact. Returns bytes downloaded for
    /// this file in this call (0 when the file was already complete).
    private func downloadFile(
        from url: URL, to finalURL: URL, expectedSize: Int64,
        alreadyDownloaded: Int64, totalBytes: Int64,
        progress: @escaping (Double) -> Void
    ) async throws -> Int64 {
        let partialURL = finalURL.appendingPathExtension("part")
        if expectedSize == 0 {
            try Data().write(to: finalURL, options: .atomic)
            return 0
        }
        var offset = fileSize(at: partialURL) ?? 0
        if offset > expectedSize {
            try? FileManager.default.removeItem(at: partialURL)
            offset = 0
        }
        if offset == expectedSize {
            try moveIntoPlace(partialURL: partialURL, finalURL: finalURL)
            return expectedSize
        }
        var fileDownloaded = offset
        while offset < expectedSize {
            try Task.checkCancellation()
            let end = min(offset + Self.chunkSize - 1, expectedSize - 1)
            var request = URLRequest(url: url)
            request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DJVoiceError.generationFailed("The voice model download failed.")
            }
            if http.statusCode == 206 {
                try append(data, to: partialURL)
                offset += Int64(data.count)
                fileDownloaded = offset
            } else if http.statusCode == 200, offset == 0 {
                // Server ignored Range: whole file in one response.
                try data.write(to: partialURL, options: .atomic)
                offset = Int64(data.count)
                fileDownloaded = offset
            } else {
                throw DJVoiceError.generationFailed("The voice model download failed.")
            }
            if data.isEmpty {
                throw DJVoiceError.generationFailed("The voice model download failed.")
            }
            let overall = Double(alreadyDownloaded + fileDownloaded) / Double(totalBytes)
            progress(overall)
            lastProgress = overall
        }
        guard offset == expectedSize else {
            throw DJVoiceError.generationFailed("The voice model download failed.")
        }
        try moveIntoPlace(partialURL: partialURL, finalURL: finalURL)
        return expectedSize
    }

    // MARK: - Integrity / storage / removal

    /// Recomputes SHA-256 for every installed file and compares against
    /// the hashes recorded at install time, plus sizes. `false` when
    /// anything is missing, resized or changed.
    func verifyIntegrity() async -> Bool {
        guard let state = readState() else { return false }
        for (relativePath, fileState) in state.files {
            let url = snapshotDirectory(revision: state.revision)
                .appendingPathComponent(relativePath)
            guard fileSize(at: url) == fileState.size,
                  SingSHA256.hashFile(at: url) == fileState.sha256 else {
                return false
            }
        }
        return !state.files.isEmpty
    }

    func removeModel() async {
        cancelDownload()
        try? FileManager.default.removeItem(at: Self.modelDirectory)
    }

    func storageBytes() async -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: Self.modelDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey]),
                values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    // MARK: - Manifest

    private struct Manifest {
        var revision: String
        var files: [HFTreeEntry]
    }

    private func fetchManifest() async throws -> Manifest {
        let infoURL = URL(string: "https://huggingface.co/api/models/\(Self.modelIdentifier)")!
        let (infoData, infoResponse) = try await session.data(from: infoURL)
        guard let infoHTTP = infoResponse as? HTTPURLResponse,
              (200...299).contains(infoHTTP.statusCode) else {
            throw DJVoiceError.generationFailed("The voice model listing couldn't be reached.")
        }
        let revision = (try? JSONDecoder().decode(HFModelInfo.self, from: infoData).sha)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "main"
        let treeURL = URL(string: "https://huggingface.co/api/models/\(Self.modelIdentifier)/tree/\(revision)?recursive=true")!
        let (treeData, treeResponse) = try await session.data(from: treeURL)
        guard let http = treeResponse as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw DJVoiceError.generationFailed("The voice model listing couldn't be reached.")
        }
        let entries = (try? JSONDecoder().decode([HFTreeEntry].self, from: treeData)) ?? []
        return Manifest(revision: revision, files: entries)
    }

    /// Only the files the CoreML loader needs. The E2E graph, the G2P
    /// pair, the per-voice embeddings and the dictionaries/vocab/config.
    private static func isWanted(path: String) -> Bool {
        path.hasPrefix("kokoro_5s.mlmodelc/")
            || path.hasPrefix("G2PEncoder.mlmodelc/")
            || path.hasPrefix("G2PDecoder.mlmodelc/")
            || path.hasPrefix("voices/")
            || ["vocab_index.json", "g2p_vocab.json", "us_gold.json",
                "us_silver.json", "pipeline_config.json"].contains(path)
    }

    // MARK: - File helpers

    private func snapshotDirectory(revision: String) -> URL {
        Self.modelDirectory
            .appendingPathComponent("models--aufklarer--Kokoro-82M-CoreML", isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
    }

    private func stateURL() -> URL {
        Self.modelDirectory.appendingPathComponent(Self.stateFileName)
    }

    private func readState() -> ModelState? {
        guard let data = try? Data(contentsOf: stateURL()) else { return nil }
        return try? JSONDecoder().decode(ModelState.self, from: data)
    }

    private func writeState(_ state: ModelState) throws {
        try FileManager.default.createDirectory(
            at: Self.modelDirectory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(state)
        try data.write(to: stateURL(), options: .atomic)
    }

    private func fileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    private func append(_ data: Data, to partialURL: URL) throws {
        if !FileManager.default.fileExists(atPath: partialURL.path) {
            FileManager.default.createFile(atPath: partialURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partialURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    private func moveIntoPlace(partialURL: URL, finalURL: URL) throws {
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try FileManager.default.removeItem(at: finalURL)
        }
        try FileManager.default.moveItem(at: partialURL, to: finalURL)
    }

    private func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try mutable.setResourceValues(values)
    }

    private func percentEncodedPath(_ path: String) -> String {
        path.split(separator: "/").map { component in
            String(component).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(component)
        }.joined(separator: "/")
    }
}


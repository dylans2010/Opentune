import Foundation
import Testing
@testable import OpenTuneCore

#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(CoreML)
import CoreML
#endif

struct SingTests {
    @Test func fft6144RoundTrip() throws {
        let samples = pseudoRandom(count: 6144, seed: 0x5EED)
        var real = samples
        var imag = [Float](repeating: 0, count: samples.count)
        try SingFFT.transform(real: &real, imag: &imag, inverse: false)
        try SingFFT.transform(real: &real, imag: &imag, inverse: true)
        #expect(maxAbsDiff(real, samples) < 5e-3)
        #expect(rmsDiff(real, samples) < 1e-3)
        #expect(maxAbs(imag) < 5e-3)
    }

    @Test func fft6144MatchesNaiveDFT() throws {
        let samples = pseudoRandom(count: 6144, seed: 0x1234)
        var real = samples
        var imag = [Float](repeating: 0, count: samples.count)
        try SingFFT.transform(real: &real, imag: &imag, inverse: false)
        for bin in [0, 1, 100, 1000, 3072, 6143] {
            let expected = naiveDFT(samples, bin: bin, size: 6144)
            let magnitude = max(abs(expected.real), abs(expected.imag), 1)
            #expect(abs(real[bin] - expected.real) / magnitude < 2e-3)
            #expect(abs(imag[bin] - expected.imag) / magnitude < 2e-3)
        }
    }

    @Test func fft4096RoundTrip() throws {
        let samples = pseudoRandom(count: 4096, seed: 0xBEEF)
        var real = samples
        var imag = [Float](repeating: 0, count: samples.count)
        try SingFFT.transform(real: &real, imag: &imag, inverse: false)
        try SingFFT.transform(real: &real, imag: &imag, inverse: true)
        #expect(maxAbsDiff(real, samples) < 1e-5)
        #expect(maxAbs(imag) < 1e-5)
    }

    @Test func fftRejectsUnsupportedSizes() {
        var real = [Float](repeating: 0, count: 0)
        var imag = [Float](repeating: 0, count: 0)
        #expect(throws: SingError.self) {
            try SingFFT.transform(real: &real, imag: &imag, inverse: false)
        }
        var bigReal = [Float](repeating: 0, count: SingFFT.maxSupportedSize + 1)
        var bigImag = [Float](repeating: 0, count: SingFFT.maxSupportedSize + 1)
        #expect(throws: SingError.self) {
            try SingFFT.transform(real: &bigReal, imag: &bigImag, inverse: false)
        }
        #expect(SingFFT.isSupportedSize(6144))
        #expect(SingFFT.isSupportedSize(4096))
        #expect(!SingFFT.isSupportedSize(0))
        #expect(!SingFFT.isSupportedSize(SingFFT.maxSupportedSize + 1))
    }

    @Test func stftIstftRoundTrip6144UVRShape() throws {
        let samples = mixSignal(frames: 44_100 * 2)
        let spec = try SingDSP.stft(samples, fftSize: 6144, hopSize: 1024, frequencyBins: 3072)
        #expect(spec.bins == 3072)
        #expect(spec.frames == 1 + samples.count / 1024)
        let rebuilt = try SingDSP.istft(spec, fftSize: 6144, hopSize: 1024, length: samples.count)
        #expect(rebuilt.count == samples.count)
        let middle = 8192..<(samples.count - 8192)
        #expect(maxAbsDiff(Array(rebuilt[middle]), Array(samples[middle])) < 5e-3)
        #expect(rmsDiff(rebuilt, samples) < 2e-3)
    }

    @Test func stftDefaultKeepsNyquistBin() throws {
        let samples = mixSignal(frames: 8192)
        let spec = try SingDSP.stft(samples, fftSize: 4096, hopSize: 1024)
        #expect(spec.bins == 2049)
        let rebuilt = try SingDSP.istft(spec, fftSize: 4096, hopSize: 1024, length: samples.count)
        #expect(maxAbsDiff(rebuilt, samples) < 1e-4)
    }

    @Test func istftAcceptsNyquistDroppedSpectrogram() throws {
        let samples = mixSignal(frames: 8192)
        let full = try SingDSP.stft(samples, fftSize: 4096, hopSize: 1024)
        var dropped = SingSpectrogram(bins: 2048, frames: full.frames)
        for frame in 0..<full.frames {
            for bin in 0..<2048 {
                dropped[bin, frame] = full[bin, frame]
            }
        }
        let rebuilt = try SingDSP.istft(dropped, fftSize: 4096, hopSize: 1024, length: samples.count)
        #expect(maxAbsDiff(rebuilt, samples) < 1e-3)
    }

    @Test func stftIstftThrowInsteadOfSilentFailure() {
        let samples = mixSignal(frames: 4096)
        #expect(throws: SingError.self) {
            try SingDSP.stft(samples, fftSize: 0, hopSize: 1024)
        }
        #expect(throws: SingError.self) {
            try SingDSP.stft(samples, fftSize: SingFFT.maxSupportedSize + 1, hopSize: 1024)
        }
        #expect(throws: SingError.self) {
            try SingDSP.stft(samples, fftSize: 6144, hopSize: 1024, frequencyBins: 3074)
        }
        let empty = SingSpectrogram(bins: 3072, frames: 0)
        #expect(throws: SingError.self) {
            try SingDSP.istft(empty, fftSize: 6144, hopSize: 1024, length: 4096)
        }
    }

    @Test func uvrCatalogMatchesPublisherContract() {
        let model = SingModelCatalog.uvrmdxVocFT
        #expect(model.fftSize == 6144)
        #expect(model.dimF == 3072)
        #expect(model.framesPerSegment == 256)
        #expect(model.hopSize == 1024)
        #expect(model.sampleRate == 44_100)
        #expect(model.outputKind == .vocalsOnly)
        #expect(model.inputFeatureName == "input")
        #expect(model.outputFeatureName == "output")
        #expect(model.ioDataType == .float16)
        #expect(model.computeUnits == .all)
        #expect(model.downloadable)
        #expect(SingFFT.isSupportedSize(model.fftSize))
    }

    @Test func scnetCatalogKeepsNyquistBin() {
        let model = SingModelCatalog.scnet
        #expect(model.fftSize == 4096)
        #expect(model.dimF == 2049)
        #expect(model.framesPerSegment == 476)
    }

    private func pseudoRandom(count: Int, seed: UInt64) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int64(bitPattern: state >> 33) % 2000 - 1000) / 1000
        }
    }

    private func naiveDFT(_ samples: [Float], bin: Int, size: Int) -> (real: Float, imag: Float) {
        var real = 0.0
        var imag = 0.0
        for n in 0..<size {
            let angle = -2 * Double.pi * Double(bin * n) / Double(size)
            real += Double(samples[n]) * cos(angle)
            imag += Double(samples[n]) * sin(angle)
        }
        return (Float(real), Float(imag))
    }

    private func mixSignal(frames: Int) -> [Float] {
        (0..<frames).map { i in
            0.4 * Float(sin(2 * Double.pi * 440 * Double(i) / 44_100))
                + 0.25 * Float(sin(2 * Double.pi * 1234 * Double(i) / 44_100 + 0.7))
        }
    }

    private func maxAbs(_ values: [Float]) -> Float {
        values.reduce(0) { max($0, abs($1)) }
    }

    private func maxAbsDiff(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    private func rmsDiff(_ a: [Float], _ b: [Float]) -> Float {
        let sum = zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        return (sum / Float(a.count)).squareRoot()
    }
}

#if canImport(CoreML) && canImport(AVFoundation)
@Suite(.serialized)
struct SingSeparationTests {
    private struct IdentityRunner: SingModelRunner {
        func predict(input: MLMultiArray) throws -> MLMultiArray { input }
    }

    @Test func separateWithUVRShapeIdentityRunner() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("opentune-sing-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let model = SingModelCatalog.uvrmdxVocFT
        try makeReadyModelDir(base: base, descriptor: model)

        let sourceURL = base.appendingPathComponent("source.wav")
        let frames = 44_100 * 3
        let source = try writeTestWAV(url: sourceURL, frames: frames)
        let manager = SingModelManager(baseDirectory: base)
        let cache = SingStemCache(baseDirectory: base)
        let engine = VocalSeparationEngine(modelManager: manager, stemCache: cache)
        engine.setTestRunner(IdentityRunner())
        defer { engine.setTestRunner(nil) }

        let stems = try await engine.separate(sourceURL: sourceURL, videoId: "test-song", model: model)
        #expect(stems.modelID == .uvrmdxVocFT)
        #expect(abs(stems.durationSeconds - 3) < 0.15)
        #expect(stems.sampleRate == 44_100)

        let vocals = try readWAV(url: stems.vocalsURL)
        let instrumental = try readWAV(url: stems.instrumentalURL)
        #expect(vocals.count == source.count)
        #expect(instrumental.count == source.count)
        #expect(rms(vocals) > 0.2)
        #expect(rmsDiff(vocals, source) < 0.02)
        #expect(maxAbsDiff(vocals, source) < 0.08)
        #expect(rms(instrumental) < 0.02)
        #expect(maxAbs(instrumental) < 0.08)

        engine.setTestRunner(nil)
        let cached = try await engine.separate(sourceURL: sourceURL, videoId: "test-song", model: model)
        #expect(cached.vocalsURL == stems.vocalsURL)
    }

    @Test func separateResamples48kHzSource() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("opentune-sing-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let model = SingModelCatalog.uvrmdxVocFT
        try makeReadyModelDir(base: base, descriptor: model)

        let sourceURL = base.appendingPathComponent("source48k.wav")
        let frames = 48_000
        let writer = try SingWAVWriter(url: sourceURL, sampleRate: 48_000, channels: 2)
        var interleaved = [Float]()
        interleaved.reserveCapacity(frames * 2)
        for i in 0..<frames {
            let left = 0.5 * Float(sin(2 * Double.pi * 440 * Double(i) / 48_000))
            let right = 0.4 * Float(sin(2 * Double.pi * 660 * Double(i) / 48_000))
            interleaved.append(left)
            interleaved.append(right)
        }
        try writer.append(interleaved)
        try writer.finalize()

        let manager = SingModelManager(baseDirectory: base)
        let cache = SingStemCache(baseDirectory: base)
        let engine = VocalSeparationEngine(modelManager: manager, stemCache: cache)
        engine.setTestRunner(IdentityRunner())
        defer { engine.setTestRunner(nil) }

        let stems = try await engine.separate(sourceURL: sourceURL, videoId: "test-song-48k", model: model)
        #expect(stems.sampleRate == 48_000)
        let vocals = try readWAV(url: stems.vocalsURL)
        #expect(rms(vocals) > 0.2)
    }

    @Test func separationGuardRejectsUnsupportedFFTSize() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("opentune-sing-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        var bad = SingModelCatalog.uvrmdxVocFT
        bad.fftSize = SingFFT.maxSupportedSize + 1
        try makeReadyModelDir(base: base, descriptor: bad)

        let sourceURL = base.appendingPathComponent("source.wav")
        _ = try writeTestWAV(url: sourceURL, frames: 44_100)
        let manager = SingModelManager(baseDirectory: base)
        let cache = SingStemCache(baseDirectory: base)
        let engine = VocalSeparationEngine(modelManager: manager, stemCache: cache)
        engine.setTestRunner(IdentityRunner())
        defer { engine.setTestRunner(nil) }

        do {
            _ = try await engine.separate(sourceURL: sourceURL, videoId: "test-song", model: bad)
            Issue.record("separation with an unsupported FFT size must throw")
        } catch let error as SingError {
            #expect(error == .modelNotConfigured("Invalid model DSP parameters."))
        }
    }

    @Test func listenifyBackendBlocksAllLegacyModelAndCacheAccess() async throws {
        let previous = SingBackendAuthorization.shared.currentBackend
        SingBackendAuthorization.shared.setBackend(.listenify)
        defer { SingBackendAuthorization.shared.setBackend(previous) }

        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("listenify-isolation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let manager = SingModelManager(baseDirectory: base)
        let cache = SingStemCache(baseDirectory: base)
        let model = SingModelCatalog.uvrmdxVocFT
        try makeReadyModelDir(base: base, descriptor: model)

        // Every model read entry point is denied.
        #expect(manager.packageURL(for: model.id) == nil)
        #expect(manager.isReadyOnDisk(model) == false)
        #expect(manager.preferredReadyModel() == nil)
        #expect(manager.preferredDownloadableModel() == nil)
        #expect(manager.state(of: model) == .notDownloaded)

        do {
            try await manager.download(model)
            Issue.record("Model download must be rejected while Listenify Engine is enabled")
        } catch {
            #expect(error is SingError)
        }
        #expect(manager.packageURL(for: model.id) == nil)

        // Legacy inference entry points are denied before touching a file.
        let engine = VocalSeparationEngine(modelManager: manager, stemCache: cache)
        let dummySource = base.appendingPathComponent("source.wav")
        do {
            _ = try await engine.separate(sourceURL: dummySource, videoId: "song", model: model)
            Issue.record("Legacy separation must be rejected while Listenify Engine is enabled")
        } catch let error as SingError {
            #expect(error == .modelNotConfigured("The legacy Sing engine is disabled while Listenify Engine is enabled."))
        }
        await engine.prepareModelIfReady()
        await engine.prepareTrackInBackground(sourceURL: dummySource, videoId: "song")

        // Legacy stem cache reads and writes are denied.
        #expect(await cache.cachedStems(for: "song", modelID: model.id) == nil)
        #expect(await cache.readyEntries().isEmpty)
        let dummyVocals = base.appendingPathComponent("v.wav")
        let dummyInstrumental = base.appendingPathComponent("i.wav")
        do {
            _ = try await cache.store(
                videoId: "song", sourceURL: dummySource, modelID: model.id,
                sampleRate: 44_100, durationSeconds: 1,
                vocalsTempURL: dummyVocals, instrumentalTempURL: dummyInstrumental
            )
            Issue.record("Legacy stem cache writes must be rejected while Listenify Engine is enabled")
        } catch {
            #expect(error is SingError)
        }

        // The switch deletes every legacy model asset and verifies the result.
        let modelsDirectory = manager.modelsDirectory
        #expect(FileManager.default.fileExists(atPath: modelsDirectory.path))
        _ = manager.deleteAllLegacyAssets()
        #expect(!FileManager.default.fileExists(atPath: modelsDirectory.path))
        #expect(!manager.existingLegacyAssetPaths().contains(modelsDirectory.path))
        let diagnostics = SingBackendAuthorization.shared.diagnostics()
        #expect(diagnostics.backend == .listenify)
        #expect(diagnostics.blockedOperations > 0)
    }

    @Test func legacyBackendIsRestoredFromPersistedSetting() {
        let suite = "listenify-auth-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let auth = SingBackendAuthorization(defaults: defaults)
        // The native Listenify engine is the fresh-install default.
        #expect(auth.currentBackend == .listenify)
        #expect(auth.allowsLegacyModelAccess("test") == false)
        auth.setBackend(.legacy)
        #expect(auth.currentBackend == .legacy)
        #expect(defaults.bool(forKey: SingBackendAuthorization.defaultsKey) == false)
        let relaunched = SingBackendAuthorization(defaults: defaults)
        #expect(relaunched.currentBackend == .legacy)
        #expect(relaunched.allowsLegacyModelAccess("test") == true)
        let generation = relaunched.currentGeneration
        relaunched.setBackend(.listenify)
        #expect(relaunched.isGenerationCurrent(generation) == false)
        #expect(relaunched.allowsLegacyModelAccess("test") == false)
    }

    private func makeReadyModelDir(base: URL, descriptor: SingModelDescriptor) throws {
        let manager = SingModelManager(baseDirectory: base)
        let dir = manager.modelDirectory(for: descriptor.id)
        for file in descriptor.files {
            let target = dir.appendingPathComponent(file.relativePath)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: target.path, contents: nil)
            if let size = file.expectedSizeBytes, size > 0 {
                let handle = try FileHandle(forWritingTo: target)
                try handle.seek(toOffset: UInt64(size - 1))
                try handle.write(contentsOf: Data([0]))
                try handle.close()
            }
        }
        var files: [String: String] = [:]
        for file in descriptor.files {
            files[file.relativePath] = file.sha256Hex ?? "size:\(file.expectedSizeBytes ?? -1)"
        }
        let sidecar: [String: Any] = [
            "modelID": descriptor.id.rawValue,
            "downloadedAt": Date().timeIntervalSince1970,
            "files": files,
        ]
        let data = try JSONSerialization.data(withJSONObject: sidecar)
        try data.write(to: dir.appendingPathComponent("download.json"), options: .atomic)
    }

    private func writeTestWAV(url: URL, frames: Int) throws -> [Float] {
        let writer = try SingWAVWriter(url: url, sampleRate: 44_100, channels: 2)
        var interleaved = [Float]()
        interleaved.reserveCapacity(frames * 2)
        for i in 0..<frames {
            let left = 0.5 * Float(sin(2 * Double.pi * 440 * Double(i) / 44_100))
            let right = 0.4 * Float(sin(2 * Double.pi * 660 * Double(i) / 44_100))
            interleaved.append(left)
            interleaved.append(right)
        }
        try writer.append(interleaved)
        try writer.finalize()
        return interleaved
    }

    private func readWAV(url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ) else {
            throw SingError.undecodableFile("Could not allocate the stem read buffer.")
        }
        try file.read(into: buffer)
        let count = Int(buffer.frameLength)
        guard let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else {
            throw SingError.undecodableFile("Stem file has no stereo channels.")
        }
        var out = [Float]()
        out.reserveCapacity(count * 2)
        for i in 0..<count {
            out.append(left[i])
            out.append(right[i])
        }
        return out
    }

    private func rms(_ values: [Float]) -> Float {
        (values.reduce(0) { $0 + $1 * $1 } / Float(values.count)).squareRoot()
    }

    private func maxAbs(_ values: [Float]) -> Float {
        values.reduce(0) { max($0, abs($1)) }
    }

    private func maxAbsDiff(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    private func rmsDiff(_ a: [Float], _ b: [Float]) -> Float {
        let sum = zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        return (sum / Float(a.count)).squareRoot()
    }
}
#endif

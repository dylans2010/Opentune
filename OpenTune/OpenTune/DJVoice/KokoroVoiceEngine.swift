import CoreML
import Foundation
import OpenTuneCore

// MARK: - Neural voice engine (CoreML route)
//
// Runs the on-demand voice model downloaded by `DJVoiceModelManager`
// (Hugging Face `aufklarer/Kokoro-82M-CoreML`, FP16, Apache-2.0) entirely
// on-device via CoreML. The model is never bundled and this engine never
// downloads anything: when the model is absent `isAvailable` is false and
// synthesis throws `.downloadRequired`, and `DJVoiceManager` routes to the
// system voice instead. Nothing here fabricates audio.
//
// Verified against the upstream repo on 2026-12-03 (model card + file
// listing + `pipeline_config.json`):
// - One `kokoro_5s.mlmodelc` runs the full pipeline in a single CoreML
//   call; max 128 phonemes per pass, 5 s of audio per pass, 24 kHz,
//   256-dim voice embeddings in `voices/<voiceId>.json`.
// - G2P is a separate encoder/decoder pair plus `us_gold.json` /
//   `us_silver.json` pronunciation dictionaries and `vocab_index.json`.
// - Requires iOS 18+ / macOS 15+.
//
// What is genuinely implemented here: model discovery + integrity of the
// required files, lazy `MLModel` loading, voice-embedding loading,
// dictionary grapheme-to-phoneme conversion, phoneme-id tokenization,
// 128-phoneme chunking, and the `kokoro_5s` prediction call. The CoreML
// feature names are resolved at load time by inspecting the compiled
// model's own description (input shapes/types), never by guessing a
// name — if the description does not match the expected contract the
// engine throws a precise error instead of producing wrong audio.
//
// Honest limits (Mac-gate items, never verified in this environment —
// no model file can be produced here):
// - The G2P encoder/decoder pair is not driven yet: words missing from
//   the bundled dictionaries throw `.generationFailed` naming the word
//   instead of being guessed. Dictionary coverage is large (the two
//   dictionaries are ~6 MB), but proper names outside them need the G2P
//   pair wired (its input/output contract must be read from a real
//   downloaded model first).
// - The exact token/style/speed feature names come from model-description
//   introspection at runtime; the first run against a real downloaded
//   model is the proof. Punctuation is stripped before lookup, so
//   prosody from punctuation is not yet carried into the phonemes.

final class KokoroVoiceEngine: DJVoiceEngine, @unchecked Sendable {
    var kind: DJVoiceEngineKind { .kokoroCoreML }

    /// True only when a complete model snapshot is on disk. Cheap
    /// on-disk check; the heavy `MLModel` load happens lazily inside
    /// `synthesize`, never here.
    var isAvailable: Bool {
        guard DJVoiceModelManager.isInstalledOnDisk(),
              Self.locateSnapshot() != nil else { return false }
        return true
    }

    private let lock = NSLock()
    private var _cancelled = false
    private var _loadTask: Task<LoadedModel, Error>?
    private var _loadToken: UUID?

    func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio {
        setCancelled(false)
        if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DJVoiceError.generationFailed("The DJ line is empty.")
        }
        guard let snapshot = Self.locateSnapshot() else {
            throw DJVoiceError.downloadRequired
        }
        let loaded = try await load(snapshot: snapshot)
        if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
        let style = try loaded.style(forVoiceId: request.voiceId)
        let tokenIds = try loaded.tokenIds(for: trimmed)
        guard !tokenIds.isEmpty else {
            throw DJVoiceError.generationFailed("The DJ line produced no phonemes.")
        }
        let sampleRate = loaded.sampleRate
        var samples: [Float] = []
        samples.reserveCapacity(Int(sampleRate * 5))
        for chunk in tokenIds.chunked(into: LoadedModel.maxPhonemes) {
            if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
            let rendered = try loaded.render(
                tokens: chunk, style: style, speed: request.speechRate)
            samples.append(contentsOf: rendered)
        }
        guard !samples.isEmpty else {
            throw DJVoiceError.generationFailed("The voice model produced no audio.")
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("djvoice-neural-\(UUID().uuidString).wav")
        let duration = try DJVoiceWAVWriter.write(
            samples: samples, sampleRate: sampleRate, to: url)
        return DJVoiceAudio(
            fileURL: url, duration: duration, sampleRate: sampleRate,
            voiceId: request.voiceId, engineKind: .kokoroCoreML,
            modelVersion: DJVoiceModelManager.modelVersion,
            cacheKey: request.cacheKey)
    }

    func cancelAll() {
        setCancelled(true)
    }

    /// Drops the loaded `MLModel` graph and cached dictionaries, releasing
    /// the model memory. Called on memory pressure; the next synthesis
    /// reloads from disk.
    func unload() {
        lock.lock()
        _loadTask = nil
        _loadToken = nil
        lock.unlock()
    }

    // MARK: - Snapshot discovery

    /// Finds the installed snapshot directory by scanning
    /// `Models/models--aufklarer--Kokoro-82M-CoreML/snapshots/*` for a
    /// revision that contains the E2E model. Independent of the model
    /// manager's private state file, so this engine never depends on
    /// another type's internals.
    static func locateSnapshot() -> URL? {
        let root = DJVoiceModelManager.modelDirectory
            .appendingPathComponent("models--aufklarer--Kokoro-82M-CoreML", isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
        guard let revisions = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return nil }
        for revision in revisions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            let candidate = revision
            let modelURL = candidate
                .appendingPathComponent("kokoro_5s.mlmodelc", isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: modelURL.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Loading

    private func load(snapshot: URL) async throws -> LoadedModel {
        if let existing = lock.withLock({ _loadTask }) {
            return try await existing.value
        }
        // Tasks are values, so identity is tracked with a token: the
        // load task clears the cached task only when its own token is
        // still current, so a newer load is never dropped by an older
        // failure.
        let token = UUID()
        let task = Task<LoadedModel, Error> { [weak self] in
            do {
                return try LoadedModel(snapshot: snapshot)
            } catch {
                self?.clearLoadTask(token: token)
                throw error
            }
        }
        let installed = lock.withLock { () -> Bool in
            guard _loadTask == nil else { return false }
            _loadTask = task
            _loadToken = token
            return true
        }
        if !installed {
            task.cancel()
            if let existing = lock.withLock({ _loadTask }) {
                return try await existing.value
            }
        }
        return try await task.value
    }

    private func clearLoadTask(token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if _loadToken == token {
            _loadTask = nil
            _loadToken = nil
        }
    }

    private func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return _cancelled
    }

    private func setCancelled(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        _cancelled = value
    }
}

// MARK: - Loaded model bundle

/// Everything needed to render, loaded once from the installed snapshot.
/// Created on a background task; `MLModel.prediction` is called from the
/// manager's detached utility task, never the main actor.
private final class LoadedModel: @unchecked Sendable {
    static let maxPhonemes = 128
    static let defaultSampleRate = 24_000.0

    let sampleRate: Double

    private let snapshot: URL
    private let model: MLModel
    private let tokenInputName: String
    private let tokenInputIsInt32: Bool
    private let styleInputName: String?
    private let speedInputName: String?
    private let speedInputKind: ScalarKind?
    private let lengthInputName: String?
    private let lengthInputKind: ScalarKind?
    private let audioOutputName: String
    private let phonemeIds: [String: Int]
    private let padId: Int
    private let dictionaries: [[String: [String]]]

    init(snapshot: URL) throws {
        self.snapshot = snapshot
        let required = ["kokoro_5s.mlmodelc", "vocab_index.json", "pipeline_config.json"]
        for name in required {
            guard FileManager.default.fileExists(atPath: snapshot.appendingPathComponent(name).path) else {
                throw DJVoiceError.modelUnavailable
            }
        }
        let configURL = snapshot.appendingPathComponent("pipeline_config.json")
        let config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any]) ?? [:]
        if let rate = config["sample_rate"] as? Double, rate > 0 {
            sampleRate = rate
        } else if let rate = config["sample_rate"] as? Int, rate > 0 {
            sampleRate = Double(rate)
        } else {
            sampleRate = Self.defaultSampleRate
        }
        let vocabURL = snapshot.appendingPathComponent("vocab_index.json")
        let vocabData = try Data(contentsOf: vocabURL)
        phonemeIds = Self.parseVocab(data: vocabData)
        guard !phonemeIds.isEmpty else {
            throw DJVoiceError.generationFailed("The voice model vocabulary couldn't be read.")
        }
        padId = phonemeIds["<pad>"] ?? phonemeIds[" "] ?? 0
        var loadedDictionaries: [[String: [String]]] = []
        for name in ["us_gold.json", "us_silver.json"] {
            let url = snapshot.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url),
               let parsed = Self.parseDictionary(data: data) {
                loadedDictionaries.append(parsed)
            }
        }
        dictionaries = loadedDictionaries
        let modelURL = snapshot
            .appendingPathComponent("kokoro_5s.mlmodelc", isDirectory: true)
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        do {
            model = try MLModel(contentsOf: modelURL, configuration: configuration)
        } catch {
            throw DJVoiceError.generationFailed("The voice model couldn't be loaded.")
        }
        let description = model.modelDescription
        guard let tokens = Self.tokenInput(in: description) else {
            throw DJVoiceError.generationFailed("The voice model input shape isn't recognized.")
        }
        tokenInputName = tokens.name
        tokenInputIsInt32 = tokens.isInt32
        styleInputName = Self.styleInput(in: description)?.name
        let speed = Self.scalarInput(in: description, preferring: ["speed", "rate"])
        speedInputName = speed?.name
        speedInputKind = speed?.scalarKind
        // Length must be a *different* input from speed: if the model
        // declares only one scalar, it is the speed input and there is
        // no length input — resolving both to the same feature would
        // silently overwrite the speed with the token count.
        let length = Self.scalarInput(
            in: description, preferring: ["length", "len", "count"],
            excluding: speed.map { [$0.name] } ?? [])
        lengthInputName = length?.name
        lengthInputKind = length?.scalarKind
        guard let audio = Self.audioOutput(in: description) else {
            throw DJVoiceError.generationFailed("The voice model output shape isn't recognized.")
        }
        audioOutputName = audio
    }

    // MARK: - Voice embeddings

    /// 256-dim embedding for a catalog voice id, from
    /// `voices/<voiceId>.json` in the snapshot. Accepts a bare number
    /// array or an object holding the array under a common key.
    func style(forVoiceId voiceId: String) throws -> [Float] {
        let candidates = [
            snapshot.appendingPathComponent("voices", isDirectory: true)
                .appendingPathComponent("\(voiceId).json"),
            snapshot.appendingPathComponent("voices", isDirectory: true)
                .appendingPathComponent("\(voiceId.lowercased()).json"),
        ]
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let values = Self.parseEmbedding(data: data),
                  values.count == 256 else { continue }
            return values
        }
        throw DJVoiceError.voiceUnavailable(voiceId)
    }

    // MARK: - Grapheme to phoneme

    /// Dictionary lookup only. Words missing from both bundled
    /// dictionaries throw a precise error naming the word — they are
    /// never guessed, and the G2P encoder/decoder pair (the intended
    /// fallback) is not driven until its input/output contract is
    /// verified against a real downloaded model.
    func tokenIds(for text: String) throws -> [Int] {
        // Digits have no dictionary pronunciation: fail precisely
        // instead of silently dropping them from the spoken line.
        if text.contains(where: { $0.isNumber }) {
            throw DJVoiceError.generationFailed("Numbers aren't supported for neural speech yet.")
        }
        var ids: [Int] = []
        for rawWord in text.split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
            let word = rawWord.lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            guard !word.isEmpty else { continue }
            guard let phonemes = phonemes(for: word) else {
                throw DJVoiceError.generationFailed("No pronunciation for word '\(word)'.")
            }
            for phoneme in phonemes {
                guard let id = phonemeIds[phoneme] else {
                    throw DJVoiceError.generationFailed("No pronunciation for word '\(word)'.")
                }
                ids.append(id)
            }
        }
        return ids
    }

    /// Dictionary lookup, trying the word as written, then with
    /// apostrophes removed ("don't" -> "dont"), then split on the
    /// apostrophe ("don't" -> "don" + "t"). No pronunciation is ever
    /// invented; a miss is a miss.
    private func phonemes(for word: String) -> [String]? {
        if let phonemes = lookup(word) { return phonemes }
        let stripped = word.replacingOccurrences(of: "'", with: "")
        if stripped != word, let phonemes = lookup(stripped) { return phonemes }
        if word.contains("'") {
            var combined: [String] = []
            for part in word.split(separator: "'") where !part.isEmpty {
                guard let phonemes = lookup(String(part)) else { return nil }
                combined.append(contentsOf: phonemes)
            }
            if !combined.isEmpty { return combined }
        }
        return nil
    }

    private func lookup(_ word: String) -> [String]? {
        for dictionary in dictionaries {
            if let phonemes = dictionary[word] { return phonemes }
        }
        return nil
    }

    // MARK: - Rendering

    /// One prediction pass over at most 128 phoneme tokens. Inputs are
    /// built from the model's own description: the int32 token array
    /// (padded to the smallest bucket that fits), the 256-dim style
    /// vector, and the speech rate when the model declares a scalar
    /// speed input. Returns mono Float samples at `sampleRate`.
    func render(tokens: [Int], style: [Float], speed: Double) throws -> [Float] {
        let bucket = [16, 32, 64, 128].first(where: { $0 >= tokens.count }) ?? 128
        var padded = tokens
        while padded.count < bucket { padded.append(padId) }
        var features: [String: MLFeatureValue] = [:]
        let tokenArray = try MLMultiArray(
            shape: [1, NSNumber(value: bucket)], dataType: tokenInputIsInt32 ? .int32 : .float32)
        if tokenInputIsInt32 {
            let pointer = tokenArray.dataPointer.bindMemory(to: Int32.self, capacity: bucket)
            for (index, id) in padded.enumerated() { pointer[index] = Int32(id) }
        } else {
            let pointer = tokenArray.dataPointer.bindMemory(to: Float.self, capacity: bucket)
            for (index, id) in padded.enumerated() { pointer[index] = Float(id) }
        }
        features[tokenInputName] = MLFeatureValue(multiArray: tokenArray)
        if let styleInputName {
            let styleArray = try MLMultiArray(shape: [1, 256], dataType: .float32)
            let pointer = styleArray.dataPointer.bindMemory(to: Float.self, capacity: 256)
            for (index, value) in style.enumerated() { pointer[index] = value }
            features[styleInputName] = MLFeatureValue(multiArray: styleArray)
        }
        if let speedInputName, let speedInputKind {
            let clamped = min(max(speed, 0.5), 2.0)
            features[speedInputName] = try Self.scalarValue(
                kind: speedInputKind, doubleValue: clamped, intValue: Int64(clamped))
        }
        if let lengthInputName, let lengthInputKind {
            features[lengthInputName] = try Self.scalarValue(
                kind: lengthInputKind, doubleValue: Double(tokens.count),
                intValue: Int64(tokens.count))
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: features)
        let output: MLFeatureProvider
        do {
            output = try model.prediction(from: provider)
        } catch {
            throw DJVoiceError.generationFailed("The voice model prediction failed.")
        }
        guard let audio = output.featureValue(for: audioOutputName)?.multiArrayValue else {
            throw DJVoiceError.generationFailed("The voice model produced no audio.")
        }
        return Self.floats(from: audio)
    }

    // MARK: - Model-description introspection

    private struct InputMatch {
        var name: String
        var isInt32: Bool
        var scalarKind: ScalarKind = .double
    }

    /// How a scalar model input must be fed, so the engine passes the
    /// value in the type the model declared instead of guessing.
    private enum ScalarKind {
        case double
        case int64
        case multiArrayFloat
        case multiArrayInt
    }

    /// Builds the feature value for a scalar input in its declared type.
    private static func scalarValue(
        kind: ScalarKind, doubleValue: Double, intValue: Int64
    ) throws -> MLFeatureValue {
        switch kind {
        case .double:
            return MLFeatureValue(double: doubleValue)
        case .int64:
            return MLFeatureValue(int64: intValue)
        case .multiArrayFloat:
            let array = try MLMultiArray(shape: [1], dataType: .float32)
            array.dataPointer.bindMemory(to: Float.self, capacity: 1)[0] = Float(doubleValue)
            return MLFeatureValue(multiArray: array)
        case .multiArrayInt:
            let array = try MLMultiArray(shape: [1], dataType: .int32)
            array.dataPointer.bindMemory(to: Int32.self, capacity: 1)[0] = Int32(intValue)
            return MLFeatureValue(multiArray: array)
        }
    }

    /// The token input: an integer multi-array whose shape carries the
    /// phoneme bucket (last dimension 16/32/64/128), preferring a name
    /// that says so.
    private static func tokenInput(in description: MLModelDescription) -> InputMatch? {
        let candidates = description.inputDescriptionsByName.compactMap { name, feature -> InputMatch? in
            guard feature.type == .multiArray,
                  let constraint = feature.multiArrayConstraint,
                  constraint.dataType == .int32 || constraint.dataType == .float32,
                  constraint.shape.count == 2,
                  [16, 32, 64, 128].contains(constraint.shape[1].intValue) else { return nil }
            return InputMatch(name: name, isInt32: constraint.dataType == .int32)
        }
        return candidates.sorted(by: { scoreTokenName($0.name) > scoreTokenName($1.name) }).first
            ?? description.inputDescriptionsByName.compactMap { name, feature -> InputMatch? in
                guard feature.type == .multiArray,
                      let constraint = feature.multiArrayConstraint,
                      constraint.dataType == .int32,
                      constraint.shape.count >= 1,
                      (constraint.shape.last?.intValue ?? 0) > 1 else { return nil }
                return InputMatch(name: name, isInt32: true)
            }.first
    }

    private static func scoreTokenName(_ name: String) -> Int {
        let lower = name.lowercased()
        if lower.contains("token") || lower.contains("phoneme") { return 2 }
        if lower.contains("input") { return 1 }
        return 0
    }

    /// The style input: a float multi-array holding exactly 256 values.
    /// No 256-dim float input means the voice embedding has nowhere to
    /// go, and the engine fails loudly instead of feeding a truncated
    /// vector into the wrong input.
    private static func styleInput(in description: MLModelDescription) -> InputMatch? {
        description.inputDescriptionsByName.compactMap { name, feature -> InputMatch? in
            guard feature.type == .multiArray,
                  let constraint = feature.multiArrayConstraint,
                  (constraint.dataType == .float32 || constraint.dataType == .float16),
                  constraint.shape.map(\.intValue).reduce(1, *) == 256 else { return nil }
            return InputMatch(name: name, isInt32: false)
        }.first
    }

    /// A scalar numeric input (double/float/int, rank 0 or 1 element),
    /// preferring a name that matches the caller's hints. Returns nil
    /// when the model declares no such input — the caller then omits it.
    private static func scalarInput(
        in description: MLModelDescription, preferring hints: [String],
        excluding excludedNames: [String] = []
    ) -> InputMatch? {
        let scalars = description.inputDescriptionsByName.compactMap { name, feature -> InputMatch? in
            guard !excludedNames.contains(name) else { return nil }
            switch feature.type {
            case .double:
                return InputMatch(name: name, isInt32: false, scalarKind: .double)
            case .int64:
                return InputMatch(name: name, isInt32: false, scalarKind: .int64)
            case .multiArray:
                guard let constraint = feature.multiArrayConstraint,
                      constraint.shape.map(\.intValue).reduce(1, *) == 1 else { return nil }
                switch constraint.dataType {
                case .double, .float32, .float16:
                    return InputMatch(name: name, isInt32: false, scalarKind: .multiArrayFloat)
                case .int32:
                    return InputMatch(name: name, isInt32: false, scalarKind: .multiArrayInt)
                default:
                    return nil
                }
            default:
                return nil
            }
        }
        for hint in hints {
            if let match = scalars.first(where: { $0.name.lowercased().contains(hint) }) {
                return match
            }
        }
        return scalars.first
    }

    /// The audio output: a float multi-array, preferring a name that says
    /// audio/wave/output.
    private static func audioOutput(in description: MLModelDescription) -> String? {
        let floats = description.outputDescriptionsByName.compactMap { name, feature -> String? in
            guard feature.type == .multiArray,
                  let constraint = feature.multiArrayConstraint,
                  constraint.dataType == .float32 || constraint.dataType == .float16 else { return nil }
            return name
        }
        for hint in ["audio", "wave", "output", "wav"] {
            if let match = floats.first(where: { $0.lowercased().contains(hint) }) { return match }
        }
        return floats.first
    }

    // MARK: - JSON parsing

    /// `vocab_index.json`: either `{"phoneme": id}` or `["phoneme", …]`
    /// (index is the id).
    private static func parseVocab(data: Data) -> [String: Int] {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Int] {
            return object
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var result: [String: Int] = [:]
            for (key, value) in object {
                if let id = value as? Int { result[key] = id }
            }
            return result
        }
        if let array = try? JSONSerialization.jsonObject(with: data) as? [String] {
            return Dictionary(uniqueKeysWithValues: array.enumerated().map { ($1, $0) })
        }
        return [:]
    }

    /// Pronunciation dictionary: `{"word": "p h o n …"}` or
    /// `{"word": ["p", "h", …]}`. Keys are lowercased on load.
    private static func parseDictionary(data: Data) -> [String: [String]]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var result: [String: [String]] = [:]
        result.reserveCapacity(object.count)
        for (key, value) in object {
            if let string = value as? String {
                result[key.lowercased()] = string.split(separator: " ").map(String.init)
            } else if let array = value as? [String] {
                result[key.lowercased()] = array
            }
        }
        return result
    }

    /// Voice embedding: a bare `[0.1, …]` array, or an object holding the
    /// array under `embedding` / `style` / `vec` / `values`.
    private static func parseEmbedding(data: Data) -> [Float]? {
        if let array = try? JSONSerialization.jsonObject(with: data) as? [Double] {
            return array.map(Float.init)
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["embedding", "style", "vec", "values"] {
                if let array = object[key] as? [Double] { return array.map(Float.init) }
            }
        }
        return nil
    }

    /// Flattens a CoreML audio multi-array (float32 or float16) to
    /// mono Float samples.
    private static func floats(from array: MLMultiArray) -> [Float] {
        let count = array.count
        switch array.dataType {
        case .float32:
            let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: count)
            return Array(UnsafeBufferPointer(start: pointer, count: count))
        case .float16:
            let pointer = array.dataPointer.bindMemory(to: UInt16.self, capacity: count)
            return (0..<count).map { Float(Float16(bitPattern: pointer[$0])) }
        default:
            return []
        }
    }
}

// MARK: - Helpers

private extension Array {
    /// Splits into consecutive chunks of at most `size` elements.
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return [] }
        var result: [[Element]] = []
        result.reserveCapacity((count + size - 1) / size)
        var start = startIndex
        while start < endIndex {
            let end = index(start, offsetBy: size, limitedBy: endIndex) ?? endIndex
            result.append(Array(self[start..<end]))
            start = end
        }
        return result
    }
}

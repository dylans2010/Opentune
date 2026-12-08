import CoreML
import Foundation
import OpenTuneCore

final class KokoroVoiceEngine: DJVoiceEngine, @unchecked Sendable {
    var kind: DJVoiceEngineKind { .kokoroCoreML }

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

    func unload() {
        lock.lock()
        _loadTask = nil
        _loadToken = nil
        lock.unlock()
    }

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

    private func load(snapshot: URL) async throws -> LoadedModel {
        if let existing = lock.withLock({ _loadTask }) {
            return try await existing.value
        }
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

    func tokenIds(for text: String) throws -> [Int] {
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

    private struct InputMatch {
        var name: String
        var isInt32: Bool
        var scalarKind: ScalarKind = .double
    }

    private enum ScalarKind {
        case double
        case int64
        case multiArrayFloat
        case multiArrayInt
    }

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

    private static func styleInput(in description: MLModelDescription) -> InputMatch? {
        description.inputDescriptionsByName.compactMap { name, feature -> InputMatch? in
            guard feature.type == .multiArray,
                  let constraint = feature.multiArrayConstraint,
                  (constraint.dataType == .float32 || constraint.dataType == .float16),
                  constraint.shape.map(\.intValue).reduce(1, *) == 256 else { return nil }
            return InputMatch(name: name, isInt32: false)
        }.first
    }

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

private extension Array {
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

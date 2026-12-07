import Foundation
import AEFoundation

// MARK: - Models

/// One separated stem file on disk.
public struct AESeparatedStemFile: Codable, Sendable, Hashable, Identifiable {
    public var id: String { role }
    public var role: String
    public var name: String
    public var url: URL
    public var origin: AEStemOrigin
    public var modelVersion: String?

    public init(
        role: String,
        name: String,
        url: URL,
        origin: AEStemOrigin,
        modelVersion: String? = nil
    ) {
        self.role = role
        self.name = name
        self.url = url
        self.origin = origin
        self.modelVersion = modelVersion
    }
}

/// The result of a separation request, labelled with its true origin.
public struct AESeparationResult: Codable, Sendable, Hashable {
    public var stems: [AESeparatedStemFile]
    public var origin: AEStemOrigin
    public var modelIdentifier: String?
    public var modelVersion: String?

    public init(
        stems: [AESeparatedStemFile],
        origin: AEStemOrigin,
        modelIdentifier: String? = nil,
        modelVersion: String? = nil
    ) {
        self.stems = stems
        self.origin = origin
        self.modelIdentifier = modelIdentifier
        self.modelVersion = modelVersion
    }

    public var isNative: Bool { origin == .studioNative }
}

/// Everything needed to resolve stems for one track.
public struct AESeparationRequest: Sendable {
    public var track: AETrackDescriptor
    public var audioURL: URL?
    public var contentFingerprint: String
    /// Artist-delivered stems already available locally (`.ae` STEM chunks or exported files).
    public var nativeStems: [AESeparatedStemFile]
    public var requestedRoles: [String]
    public var allowsEstimatedStems: Bool

    public init(
        track: AETrackDescriptor,
        audioURL: URL? = nil,
        contentFingerprint: String,
        nativeStems: [AESeparatedStemFile] = [],
        requestedRoles: [String] = ["Vocals", "Drums", "Bass", "Other"],
        allowsEstimatedStems: Bool = true
    ) {
        self.track = track
        self.audioURL = audioURL
        self.contentFingerprint = contentFingerprint
        self.nativeStems = nativeStems
        self.requestedRoles = requestedRoles
        self.allowsEstimatedStems = allowsEstimatedStems
    }
}

// MARK: - Orchestrator

/// Chooses native stems first and only then the host's separation provider.
///
/// The SDK never runs or downloads a model itself; it asks the host through
/// `AESourceSeparatorProvider` and labels the result `Estimated Stems`. Native stems are never
/// relabelled, and an estimated result is never presented as a studio multitrack.
public actor AEUnifiedSeparationOrchestrator {
    private let provider: (any AESourceSeparatorProvider)?
    private let fileManager: FileManager

    public init(provider: (any AESourceSeparatorProvider)? = nil, fileManager: FileManager = .default) {
        self.provider = provider
        self.fileManager = fileManager
    }

    public var modelIdentifier: String? { provider?.modelIdentifier }
    public var modelVersion: String? { provider?.modelVersion }
    public var requiresExplicitConsent: Bool { provider?.requiresExplicitConsent ?? false }

    /// Resolves stems for a request. Native stems always win.
    public func separate(
        request: AESeparationRequest,
        destination: URL? = nil,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws(AEError) -> AESeparationResult {
        if !request.nativeStems.isEmpty {
            let native = request.nativeStems.filter { $0.origin == .studioNative }
            if native.count == request.nativeStems.count {
                progress(1)
                return AESeparationResult(stems: native, origin: .studioNative)
            }
            // Mixed provenance: report the weakest truthful label rather than upgrading anything.
            if native.isEmpty {
                return AESeparationResult(
                    stems: request.nativeStems,
                    origin: .estimated,
                    modelIdentifier: request.nativeStems.compactMap(\.modelVersion).first
                )
            }
        }

        guard request.allowsEstimatedStems else {
            throw AEError(
                code: .capabilityUnavailable,
                message: "No native stems are available and estimated separation is disabled."
            )
        }
        guard let provider else {
            throw AEError(
                code: .capabilityUnavailable,
                message: "No stem separation provider is configured."
            )
        }
        guard let source = request.audioURL else {
            throw AEError(code: .notFound, message: "Separation needs a local audio file.")
        }
        guard fileManager.fileExists(atPath: source.path) else {
            throw AEError(code: .notFound, message: "The audio file for separation is missing.")
        }
        let target = destination ?? fileManager.temporaryDirectory
            .appendingPathComponent("AudioExperience-Stems-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            throw AEError(code: .ioFailure, message: "Unable to create the stem destination.", context: ["reason": "\(error)"])
        }

        let urls = try await provider.separate(
            url: source,
            requestedStems: request.requestedRoles,
            destination: target,
            progress: progress
        )
        guard !urls.isEmpty else {
            throw AEError(code: .internalFailure, message: "The separation provider returned no stems.")
        }
        let files = urls.keys.sorted().compactMap { role -> AESeparatedStemFile? in
            guard let url = urls[role] else { return nil }
            return AESeparatedStemFile(
                role: role,
                name: role.capitalized,
                url: url,
                origin: .estimated,
                modelVersion: provider.modelVersion
            )
        }
        guard !files.isEmpty else {
            throw AEError(code: .internalFailure, message: "The separation provider returned unusable stems.")
        }
        return AESeparationResult(
            stems: files,
            origin: .estimated,
            modelIdentifier: provider.modelIdentifier,
            modelVersion: provider.modelVersion
        )
    }
}

// MARK: - Model governance

/// A registered on-device model. The registry never downloads anything.
public struct AEModelDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var version: String
    public var sha256: String
    public var byteCount: Int64
    public var url: URL?

    public init(id: String, version: String, sha256: String, byteCount: Int64, url: URL? = nil) {
        self.id = id
        self.version = version
        self.sha256 = sha256.lowercased()
        self.byteCount = byteCount
        self.url = url
    }

    public var isValid: Bool {
        !id.isEmpty && !version.isEmpty && sha256.count == 64
            && sha256.allSatisfy { $0.isHexDigit } && byteCount > 0
    }
}

/// In-memory registry of verified models, backed by the host's file store.
public actor AEModelRegistry {
    private var models: [String: AEModelDescriptor] = [:]

    public init() {}

    public func register(_ descriptor: AEModelDescriptor) throws(AEError) {
        guard descriptor.isValid else {
            throw AEError(code: .invalidArgument, message: "Model \(descriptor.id) has malformed metadata.")
        }
        models["\(descriptor.id)@\(descriptor.version)"] = descriptor
    }

    public func descriptor(id: String, version: String) -> AEModelDescriptor? {
        models["\(id)@\(version)"]
    }

    public func allModels() -> [AEModelDescriptor] {
        models.values.sorted { $0.id < $1.id }
    }

    /// Verifies the file on disk before the caller may use the model.
    @discardableResult
    public func verify(_ descriptor: AEModelDescriptor, at url: URL? = nil) throws(AEError) -> Bool {
        guard let location = url ?? descriptor.url else {
            throw AEError(code: .notFound, message: "No file location for model \(descriptor.id).")
        }
        return try AEChecksumVerifier.verify(url: location, expectedSHA256: descriptor.sha256)
    }
}

// MARK: - Checksums

public enum AEChecksumVerifier {
    public static func sha256(data: Data) -> String {
        AESHA256.hexDigest(data)
    }

    public static func verify(data: Data, expectedSHA256: String) -> Bool {
        sha256(data: data).caseInsensitiveCompare(expectedSHA256) == .orderedSame
    }

    @discardableResult
    public static func verify(url: URL, expectedSHA256: String) throws(AEError) -> Bool {
        let digest = try AESHA256.fileDigest(at: url)
        return digest.caseInsensitiveCompare(expectedSHA256) == .orderedSame
    }

    public static func requireMatch(url: URL, expectedSHA256: String) throws(AEError) {
        guard try verify(url: url, expectedSHA256: expectedSHA256) else {
            throw AEError(
                code: .verificationFailed,
                message: "Checksum mismatch for \(url.lastPathComponent)."
            )
        }
    }
}

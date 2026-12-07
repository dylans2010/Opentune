import Foundation
import AEFoundation
import AEIntelligence
import AEOptimization
import AEPersistence

// MARK: - Host capabilities

public protocol AEDownloadAnalyzing: Sendable {
    func analyze(url: URL, track: AETrackDescriptor) async throws(AEError) -> AEMusicalIntelligence
}

public protocol AEDownloadLyricsCaching: Sendable {
    func cacheLyrics(forTrackID trackID: String) async throws(AEError)
}

public protocol AEDownloadStemProviding: Sendable {
    func generateStems(forTrackID trackID: String, url: URL) async throws(AEError)
}

public protocol AEDownloadContainerPacking: Sendable {
    func packageContainer(for track: AETrackDescriptor, url: URL) async throws(AEError) -> URL
}

// MARK: - Report

public enum AEDownloadStageName: String, Codable, Sendable, CaseIterable, Hashable {
    case validateFile
    case fingerprint
    case inspectFormat
    case analyze
    case compileProfile
    case transitionMetadata
    case lyrics
    case stems
    case container
    case verifyArtifacts
    case commit
    case markOptimized

    public var displayName: String {
        switch self {
        case .validateFile: "Validate File"
        case .fingerprint: "Fingerprint"
        case .inspectFormat: "Inspect Format"
        case .analyze: "Analyze"
        case .compileProfile: "Compile Profile"
        case .transitionMetadata: "Transition Metadata"
        case .lyrics: "Lyrics Cache"
        case .stems: "Stem Generation"
        case .container: "Container Packaging"
        case .verifyArtifacts: "Verify Artifacts"
        case .commit: "Commit"
        case .markOptimized: "Mark Optimized"
        }
    }
}

public struct AEDownloadStageResult: Codable, Sendable, Hashable, Identifiable {
    public enum Outcome: String, Codable, Sendable, Hashable {
        case succeeded
        case skipped
        case failed
    }

    public var id: String { name.rawValue }
    public var name: AEDownloadStageName
    public var outcome: Outcome
    public var isRequired: Bool
    public var detail: String

    public init(name: AEDownloadStageName, outcome: Outcome, isRequired: Bool, detail: String = "") {
        self.name = name
        self.outcome = outcome
        self.isRequired = isRequired
        self.detail = detail
    }
}

public struct AEDownloadOptimizationReport: Codable, Sendable, Hashable {
    public var trackID: String
    public var stages: [AEDownloadStageResult]
    public var state: AEOptimizationState
    /// The download itself is never failed by optional post-processing.
    public var downloadSucceeded: Bool
    public var profileDigest: String?
    public var notes: [String]

    public init(
        trackID: String,
        stages: [AEDownloadStageResult],
        state: AEOptimizationState,
        downloadSucceeded: Bool,
        profileDigest: String? = nil,
        notes: [String] = []
    ) {
        self.trackID = trackID
        self.stages = stages
        self.state = state
        self.downloadSucceeded = downloadSucceeded
        self.profileDigest = profileDigest
        self.notes = notes
    }

    public var failedRequiredStages: [AEDownloadStageResult] {
        stages.filter { $0.isRequired && $0.outcome == .failed }
    }
}

// MARK: - Hook

/// Runs the documented 12-stage pipeline after an authorized download completes.
///
/// Required stages can prevent the *optimization badge*, but never the download. Optional stage
/// failures are recorded with the exact reason and the pipeline continues.
public actor AEDownloadOptimizationHook {
    private let analyzer: (any AEDownloadAnalyzing)?
    private let optimizer: AEOptimizationEngine
    private let catalog: AECatalogStore?
    private let lyrics: (any AEDownloadLyricsCaching)?
    private let stems: (any AEDownloadStemProviding)?
    private let containerPacker: (any AEDownloadContainerPacking)?
    private let configuration: AEConfiguration
    private let environment: AEOptimizationEnvironment

    public init(
        analyzer: (any AEDownloadAnalyzing)? = nil,
        optimizer: AEOptimizationEngine = AEOptimizationEngine(),
        catalog: AECatalogStore? = nil,
        lyrics: (any AEDownloadLyricsCaching)? = nil,
        stems: (any AEDownloadStemProviding)? = nil,
        containerPacker: (any AEDownloadContainerPacking)? = nil,
        configuration: AEConfiguration = .default,
        environment: AEOptimizationEnvironment = .standard
    ) {
        self.analyzer = analyzer
        self.optimizer = optimizer
        self.catalog = catalog
        self.lyrics = lyrics
        self.stems = stems
        self.containerPacker = containerPacker
        self.configuration = configuration
        self.environment = environment
    }

    public func process(
        track: AETrackDescriptor,
        url: URL,
        policy: AEOptimizationPolicy? = nil,
        now: Date = Date()
    ) async -> AEDownloadOptimizationReport {
        var stages: [AEDownloadStageResult] = []
        var notes: [String] = []
        func finish(state: AEOptimizationState, digest: String? = nil, downloadSucceeded: Bool = true) -> AEDownloadOptimizationReport {
            AEDownloadOptimizationReport(
                trackID: track.id,
                stages: stages,
                state: state,
                downloadSucceeded: downloadSucceeded,
                profileDigest: digest,
                notes: notes
            )
        }

        // 1. Validate the downloaded file.
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path), manager.isReadableFile(atPath: url.path) else {
            stages.append(.init(name: .validateFile, outcome: .failed, isRequired: true, detail: "The downloaded file is missing or unreadable."))
            return finish(state: .failed(reason: "Downloaded file is unreadable."), downloadSucceeded: false)
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else {
            stages.append(.init(name: .validateFile, outcome: .failed, isRequired: true, detail: "The downloaded file is empty."))
            return finish(state: .failed(reason: "Downloaded file is empty."), downloadSucceeded: false)
        }
        stages.append(.init(name: .validateFile, outcome: .succeeded, isRequired: true, detail: "\(size) bytes"))

        // 2. Content fingerprint.
        let digest: String
        do {
            digest = try AESHA256.fileDigest(at: url)
            stages.append(.init(name: .fingerprint, outcome: .succeeded, isRequired: true, detail: String(digest.prefix(16))))
        } catch {
            stages.append(.init(name: .fingerprint, outcome: .failed, isRequired: true, detail: "Unable to compute the content digest."))
            return finish(state: .failed(reason: "Content digest failed."))
        }

        // 3. Inspect the container/codec truthfully from magic bytes.
        let inspection = Self.inspectFile(url: url)
        stages.append(
            .init(
                name: .inspectFormat,
                outcome: inspection == nil ? .failed : .succeeded,
                isRequired: true,
                detail: inspection.map { "\($0.container) · \($0.codec)" } ?? "Unrecognized file signature."
            )
        )
        guard let inspection else {
            return finish(state: .unsupported(reason: "Unrecognized audio file signature."), digest: digest)
        }
        var provenance = track.provenance ?? AESourceProvenance(
            sourceContainer: inspection.container,
            sourceCodec: inspection.codec,
            sampleRate: 0,
            bitDepth: 0,
            channelCount: 0,
            sourceDigest: digest
        )
        provenance.sourceDigest = digest
        if provenance.sourceContainer.isEmpty { provenance.sourceContainer = inspection.container }
        if provenance.sourceCodec.isEmpty { provenance.sourceCodec = inspection.codec }
        let fingerprintedTrack = AETrackDescriptor(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: track.durationSeconds,
            sourceURL: url,
            provenance: provenance,
            isStream: false
        )

        // 4. Analysis (required when automatic analysis is enabled).
        var intelligence: AEMusicalIntelligence?
        if configuration.intelligence.automaticAnalysis {
            if let analyzer {
                do {
                    intelligence = try await analyzer.analyze(url: url, track: fingerprintedTrack)
                    stages.append(.init(name: .analyze, outcome: .succeeded, isRequired: true, detail: intelligence?.metricsSummary ?? "Analyzed"))
                } catch {
                    stages.append(.init(name: .analyze, outcome: .failed, isRequired: true, detail: "Analysis failed: \(error.message)"))
                }
            } else {
                stages.append(.init(name: .analyze, outcome: .failed, isRequired: true, detail: "No analysis provider is configured."))
            }
        } else {
            stages.append(.init(name: .analyze, outcome: .skipped, isRequired: false, detail: "Automatic analysis is disabled."))
        }

        // 5. Compile and verify the profile. Optimization may proceed without analysis, but the
        // verification gate will refuse `.optimized` when required evidence is missing.
        let resolvedPolicy = policy ?? AEOptimizationPolicy(configuration: configuration, environment: environment)
        var profile: AEOptimizationProfile?
        do {
            profile = try await optimizer.optimize(
                track: fingerprintedTrack,
                intelligence: intelligence,
                configuration: configuration,
                environment: environment,
                policy: resolvedPolicy
            )
            stages.append(.init(name: .compileProfile, outcome: .succeeded, isRequired: true, detail: "Profile schema \(profile?.schemaVersion ?? 0)"))
        } catch {
            let reason = error.message
            stages.append(.init(name: .compileProfile, outcome: .failed, isRequired: true, detail: reason))
            notes.append("Optimization failed without affecting the download: \(reason)")
        }

        // 6. Transition metadata.
        if resolvedPolicy.requiresTransitionMetadata {
            let ready = profile?.transitionReady ?? false
            stages.append(.init(name: .transitionMetadata, outcome: ready ? .succeeded : .failed, isRequired: true, detail: ready ? "Beatgrid and cues ready" : "Transition metadata is incomplete"))
        } else {
            stages.append(.init(name: .transitionMetadata, outcome: .skipped, isRequired: false, detail: "Transition optimization is disabled."))
        }

        // 7. Lyrics (optional).
        if let lyrics {
            do {
                try await lyrics.cacheLyrics(forTrackID: track.id)
                stages.append(.init(name: .lyrics, outcome: .succeeded, isRequired: false))
            } catch {
                stages.append(.init(name: .lyrics, outcome: .failed, isRequired: false, detail: "Lyrics cache failed."))
            }
        } else {
            stages.append(.init(name: .lyrics, outcome: .skipped, isRequired: false))
        }

        // 8. Stems (optional, only when the user enabled automatic stems).
        if configuration.studio.automaticEstimatedStems, let stems, let profile {
            do {
                try await stems.generateStems(forTrackID: profile.trackID, url: url)
                stages.append(.init(name: .stems, outcome: .succeeded, isRequired: false, detail: "Estimated stems generated"))
            } catch {
                stages.append(.init(name: .stems, outcome: .failed, isRequired: false, detail: "Stem generation failed."))
            }
        } else {
            stages.append(.init(name: .stems, outcome: .skipped, isRequired: false))
        }

        // 9. Native container only when policy and provenance allow it.
        let shouldPack = resolvedPolicy.requiresNativeContainer
            || (configuration.quality.containerPolicy == .always && !provenance.isLossyOrigin)
        if shouldPack, let containerPacker, profile != nil {
            do {
                let packed = try await containerPacker.packageContainer(for: fingerprintedTrack, url: url)
                stages.append(.init(name: .container, outcome: .succeeded, isRequired: resolvedPolicy.requiresNativeContainer, detail: packed.lastPathComponent))
            } catch {
                stages.append(.init(name: .container, outcome: .failed, isRequired: resolvedPolicy.requiresNativeContainer, detail: "Packaging failed."))
            }
        } else {
            stages.append(.init(name: .container, outcome: .skipped, isRequired: false, detail: "Sidecar policy: the original file was kept."))
        }
        if provenance.isLossyOrigin {
            notes.append("Source is lossy; no lossless container was created automatically.")
        }

        // 10. Verify artifacts.
        if let profile, !profile.profileDigest.isEmpty, profile.verification.passedRequired {
            stages.append(.init(name: .verifyArtifacts, outcome: .succeeded, isRequired: true, detail: profile.verification.summary))
        } else {
            stages.append(.init(name: .verifyArtifacts, outcome: .failed, isRequired: true, detail: profile?.verification.summary ?? "No profile"))
        }

        // 11. Commit atomically to the catalog.
        if let catalog, let profile {
            do {
                let profileData = try JSONEncoder().encode(profile)
                try await catalog.upsertTrack(
                    AECatalogTrackRecord(
                        contentSHA256: profile.contentDigest,
                        trackID: profile.trackID,
                        analysisVersion: profile.metrics.analysisVersion,
                        analysisBlob: try? JSONEncoder().encode(intelligence),
                        profileBlob: profileData,
                        profileState: AEOptimizationJobRunner.stateToken(profile.verification.state),
                        updatedAt: now
                    )
                )
                stages.append(.init(name: .commit, outcome: .succeeded, isRequired: true))
            } catch {
                stages.append(.init(name: .commit, outcome: .failed, isRequired: true, detail: "Catalog write failed."))
            }
        } else {
            stages.append(.init(name: .commit, outcome: .skipped, isRequired: false, detail: "No catalog attached"))
        }

        // 12. The badge is earned only when every required stage actually ran and passed.
        let requiredFailures = stages.filter { $0.isRequired && $0.outcome != .succeeded }
        let finalState: AEOptimizationState
        if let profile, requiredFailures.isEmpty, profile.verification.passedRequired {
            finalState = .optimized
        } else if let profile, requiredFailures.isEmpty, profile.verification.state.isVerified {
            finalState = profile.verification.state
        } else if let profile {
            finalState = profile.verification.state.isVerified
                ? .partiallySupported(reason: requiredFailures.first?.detail ?? "A required stage did not run.")
                : .failed(reason: requiredFailures.first?.detail ?? profile.verification.summary)
        } else {
            finalState = .failed(reason: "Optimization did not complete.")
        }
        stages.append(
            .init(
                name: .markOptimized,
                outcome: finalState == .optimized ? .succeeded : .failed,
                isRequired: true,
                detail: finalState.displayName
            )
        )
        return finish(state: finalState, digest: profile?.profileDigest)
    }

    // MARK: Inspection

    private struct FileInspection {
        var container: String
        var codec: String
    }

    private static func inspectFile(url: URL) -> FileInspection? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 12), header.count >= 4 else { return nil }
        let bytes = [UInt8](header)
        func ascii(_ range: Range<Int>) -> String {
            String(bytes: bytes[range], encoding: .ascii) ?? ""
        }
        if bytes.count >= 8, Array(bytes[0..<8]) == [0x41, 0x45, 0x42, 0x46, 0x0D, 0x0A, 0x1A, 0x0A] {
            return FileInspection(container: "ae", codec: "AELC")
        }
        if ascii(0..<4) == "RIFF", bytes.count >= 12, ascii(8..<12) == "WAVE" {
            return FileInspection(container: "wav", codec: "LPCM")
        }
        if ascii(0..<4) == "FORM" {
            return FileInspection(container: "aiff", codec: "LPCM")
        }
        if ascii(0..<4) == "caff" {
            return FileInspection(container: "caf", codec: "LPCM")
        }
        if ascii(0..<4) == "fLaC" {
            return FileInspection(container: "flac", codec: "FLAC")
        }
        if bytes.count >= 12, ascii(4..<8) == "ftyp" {
            return FileInspection(container: "m4a", codec: "AAC/ALAC")
        }
        if bytes.count >= 3, ascii(0..<3) == "ID3" {
            return FileInspection(container: "mp3", codec: "MP3")
        }
        if bytes.count >= 4, bytes[0] == 0xFF, bytes[1] & 0xE0 == 0xE0 {
            return FileInspection(container: "mp3", codec: "MP3")
        }
        return nil
    }
}

private extension AEMusicalIntelligence {
    var metricsSummary: String {
        var parts: [String] = []
        if let tempo { parts.append(String(format: "%.1f BPM", tempo.bpm)) }
        if let key { parts.append(key.displayName) }
        if let loudness { parts.append(String(format: "%.1f LUFS", loudness.integratedLUFS)) }
        return parts.isEmpty ? "Analyzed" : parts.joined(separator: " · ")
    }
}

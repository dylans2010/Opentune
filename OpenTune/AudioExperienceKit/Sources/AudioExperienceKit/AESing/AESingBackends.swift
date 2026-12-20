import Foundation
import AVFoundation

/// Backend abstraction consumed by the host player. The Sing UI never talks to a concrete engine.
public protocol AESingBackendProtocol: AnyObject {
    var kind: AESingBackendKind { get }
    func prepare() async throws
    func activate(_ session: AESingSessionDescriptor) async throws -> AESingActivatedBackend
    func deactivate()
    func setVocalIntensity(_ value: Float)
}

extension AESingRealtimeBackend: AESingBackendProtocol {
    public func deactivate() {
        // Playback objects are owned by the host graph and stopped by the playback coordinator.
    }

    public func setVocalIntensity(_ value: Float) {
        // Gain is a property of the active mixer; the host forwards it to the live playback.
    }
}

public struct AESingLegacyBridge: @unchecked Sendable {
    public var activate: @MainActor (_ videoId: String) async -> Bool
    public var deactivate: @MainActor () -> Void
    public var hasCachedStems: @MainActor (_ videoId: String) -> Bool

    public init(
        activate: @escaping @MainActor (_ videoId: String) async -> Bool,
        deactivate: @escaping @MainActor () -> Void,
        hasCachedStems: @escaping @MainActor (_ videoId: String) -> Bool
    ) {
        self.activate = activate
        self.deactivate = deactivate
        self.hasCachedStems = hasCachedStems
    }
}

/// Adapter that exposes the existing Sing implementation as an independent backend.
@MainActor
public final class AESingLegacyAdapter {
    public private(set) var isActive = false
    private var bridge: AESingLegacyBridge?
    /// Central authorization check supplied by the host. When it returns false,
    /// no legacy bridge can be activated.
    public var accessPolicy: (() -> Bool)?

    public init(bridge: AESingLegacyBridge? = nil, accessPolicy: (() -> Bool)? = nil) {
        self.bridge = bridge
        self.accessPolicy = accessPolicy
    }

    public func configure(_ bridge: AESingLegacyBridge?, accessPolicy: (() -> Bool)? = nil) {
        self.bridge = bridge
        if let accessPolicy { self.accessPolicy = accessPolicy }
    }

    public var isAvailable: Bool { (accessPolicy?() ?? true) && bridge != nil }

    /// True when routing to legacy Sing would generate new persistent stem cache files.
    public func wouldGeneratePersistentCache(videoId: String) -> Bool {
        guard let bridge else { return false }
        return !bridge.hasCachedStems(videoId)
    }

    @discardableResult
    public func activate(videoId: String) async -> Bool {
        guard accessPolicy?() ?? true else { return false }
        guard let bridge else { return false }
        let ok = await bridge.activate(videoId)
        isActive = ok
        return ok
    }

    public func deactivate() {
        guard isActive else { return }
        bridge?.deactivate()
        isActive = false
    }
}

/// Coordinates backend selection, synchronized switching and confirmed fallback.
@MainActor
public final class AESingBackendCoordinator {
    public private(set) var selectedBackend: AESingBackendKind
    public let realtime: AESingRealtimeBackend
    public let legacy: AESingLegacyAdapter
    public private(set) var activeBackend: AESingBackendKind?
    /// Called when an unrecoverable real-time error needs a fallback that would generate legacy cache.
    public var onFallbackRequiresConfirmation: ((_ reason: String, _ videoId: String) -> Void)?
    /// Called when an unrecoverable error falls back without needing persistent cache generation.
    public var onFallbackCompleted: ((_ reason: String) -> Void)?

    public init(
        selected: AESingBackendKind,
        realtime: AESingRealtimeBackend,
        legacy: AESingLegacyAdapter
    ) {
        self.selectedBackend = selected
        self.realtime = realtime
        self.legacy = legacy
    }

    public func selectBackend(_ kind: AESingBackendKind) {
        selectedBackend = kind
    }

    public func activate(session: AESingSessionDescriptor) async throws -> AESingActivatedBackend {
        switch selectedBackend {
        case .listenify:
            let result = try await realtime.activate(session)
            activeBackend = .listenify
            return result
        case .legacy:
            let ok = await legacy.activate(videoId: session.videoId)
            guard ok else { throw AESingEngineError.engineUnavailable }
            activeBackend = .legacy
            return .legacy
        }
    }

    public func deactivateActiveBackend() {
        switch activeBackend {
        case .legacy: legacy.deactivate()
        case .listenify, .none: break
        }
        activeBackend = nil
    }

    /// Handles an unrecoverable Listenify Engine error. Legacy cache-generating processing is only
    /// started after explicit user confirmation from the host UI.
    public func handleUnrecoverableFailure(reason: String, videoId: String, userConfirmed: Bool) async -> Bool {
        realtime.diagnostics.recordFallback(reason)
        // The selected backend never changes on its own. Only an explicit legacy confirmation may switch it.
        guard legacy.accessPolicy?() ?? true else {
            // The Listenify Engine is authorized: legacy fallback is never allowed.
            realtime.diagnostics.recordFallback("legacy-fallback-blocked")
            return false
        }
        guard userConfirmed else {
            onFallbackRequiresConfirmation?(reason, videoId)
            return false
        }
        guard legacy.isAvailable else {
            onFallbackCompleted?(reason)
            return false
        }
        selectedBackend = .legacy
        activeBackend = .legacy
        onFallbackCompleted?(reason)
        return await legacy.activate(videoId: videoId)
    }
}

/// Owns the currently attached real-time playback and forwards gain/lifecycle calls.
@MainActor
public final class AESingPlaybackCoordinator {
    public private(set) var activePlayback: AESingRealtimePlayback?
    public private(set) var activeSessionID: UInt64?

    public init() {}

    public func attach(_ playback: AESingRealtimePlayback) {
        stop()
        activePlayback = playback
        activeSessionID = playback.sessionID
    }

    public func stop() {
        activePlayback?.stop()
        activePlayback = nil
        activeSessionID = nil
    }

    public func setVocalIntensity(_ value: Float) {
        activePlayback?.setVocalIntensity(value)
    }

    public var isActive: Bool { activePlayback != nil }
    public var renderedSeconds: Double { activePlayback?.renderedSeconds ?? 0 }
    public var isProcessedAudioActive: Bool { activePlayback?.isProcessedAudioActive ?? false }
    public var underrunCount: Int { activePlayback?.underrunCount ?? 0 }
    public var bufferUtilization: (input: Double, output: Double)? { activePlayback?.bufferUtilization }
}

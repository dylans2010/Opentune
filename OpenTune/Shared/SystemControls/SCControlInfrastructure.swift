import AppIntents
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

enum SCControlError: LocalizedError, Sendable {
    case unavailable
    case executorUnavailable
    case requiresIOS27
    case invalidConfiguration
    case duplicateActivation
    case actionDisabled(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return scLocalized("That Listenify control is unavailable right now.")
        case .executorUnavailable:
            return scLocalized("Listenify could not reach its playback engine. Open Listenify once, then try again.")
        case .requiresIOS27:
            return scLocalized("System Controls require iOS 27 so actions can execute in Listenify's real playback engine.")
        case .invalidConfiguration:
            return scLocalized("Configure this control before using it.")
        case .duplicateActivation:
            return scLocalized("That Listenify action is already running.")
        case let .actionDisabled(feature):
            return scLocalized("\(feature) is disabled in Listenify.")
        }
    }
}

final class SCControlStateManager: @unchecked Sendable {
    static let shared = SCControlStateManager()

    static let appGroupIdentifier = "group.com.opentune.ios"
    static let snapshotKey = "com.opentune.systemControls.snapshot.v1"

    private let lock = NSLock()

    var groupDefaults: UserDefaults? {
        UserDefaults(suiteName: Self.appGroupIdentifier)
    }

    func snapshot() -> SCControlConfigurationSnapshot {
        guard let data = groupDefaults?.data(forKey: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(SCControlConfigurationSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }

    func writeSnapshot(_ snapshot: SCControlConfigurationSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        lock.lock()
        groupDefaults?.set(data, forKey: Self.snapshotKey)
        lock.unlock()
    }

    func toggleValue(for action: SCToggleAction) -> Bool {
        snapshot().toggleStates[action.rawValue] ?? false
    }
}

final class SCControlRefreshManager: @unchecked Sendable {
    static let shared = SCControlRefreshManager()

    static let controlKinds: [String] = [
        "com.opentune.ios.controls.playPause",
        "com.opentune.ios.controls.nextSong",
        "com.opentune.ios.controls.previousSong",
        "com.opentune.ios.controls.shuffleToggle",
        "com.opentune.ios.controls.cleanMusicToggle",
        "com.opentune.ios.controls.singToggle",
        "com.opentune.ios.controls.autoMixToggle",
        "com.opentune.ios.controls.nowPlaying",
        "com.opentune.ios.controls.configuredAction",
        "com.opentune.ios.controls.navigation",
        "com.opentune.ios.controls.playlist",
        "com.opentune.ios.controls.artist",
        "com.opentune.ios.controls.album",
        "com.opentune.ios.controls.djMode",
        "com.opentune.ios.controls.radioStation",
        "com.opentune.ios.controls.sleepTimer",
        "com.opentune.ios.controls.audioEffect",
        "com.opentune.ios.controls.playbackMode",
    ]

    private let lock = NSLock()
    private var lastReload = Date.distantPast

    func reloadControls(force: Bool = false) {
        let now = Date()
        lock.lock()
        guard force || now.timeIntervalSince(lastReload) > 1.5 else {
            lock.unlock()
            return
        }
        lastReload = now
        lock.unlock()
        #if canImport(WidgetKit)
        Task { @MainActor in
            if #available(iOS 27.0, *) {
                for kind in Self.controlKinds {
                    ControlCenter.shared.reloadControls(ofKind: kind)
                }
            }
        }
        #endif
    }
}

@MainActor
protocol SCControlExecuting: AnyObject {
    func performControl(_ request: SCControlRequest) async throws
    func setControlValue(_ action: SCToggleAction, value: Bool) async throws
}

final class SCIntentExecutor: @unchecked Sendable {
    static let shared = SCIntentExecutor()

    private let lock = NSLock()
    private var executor: (any SCControlExecuting)?

    func register(_ executor: any SCControlExecuting) {
        lock.lock()
        self.executor = executor
        lock.unlock()
    }

    private func currentExecutor() -> (any SCControlExecuting)? {
        lock.lock()
        defer { lock.unlock() }
        return executor
    }

    func perform(_ request: SCControlRequest) async throws {
        let executor = try await readyExecutor()
        try await executor.performControl(request)
    }

    func setValue(_ action: SCToggleAction, value: Bool) async throws {
        let executor = try await readyExecutor()
        try await executor.setControlValue(action, value: value)
    }

    private func readyExecutor() async throws -> any SCControlExecuting {
        // A cold control activation can reach the main process before the app
        // initializer has finished attaching the playback coordinator. Wait
        // briefly for the real executor instead of reporting false success.
        for _ in 0..<100 {
            if let executor = currentExecutor() { return executor }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw SCControlError.executorUnavailable
    }
}


actor SCActionRouter {
    static let shared = SCActionRouter()

    private var running: Set<String> = []
    private var isExecuting = false
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Never>)] = []
    private var cancelledWaiters: Set<UUID> = []

    func perform(_ request: SCControlRequest) async throws {
        let key = fingerprint(for: request)
        guard running.insert(key).inserted else { throw SCControlError.duplicateActivation }
        try await acquireExecutionSlot()
        defer {
            running.remove(key)
            releaseExecutionSlot()
        }
        try await SCIntentExecutor.shared.perform(request)
        SCControlRefreshManager.shared.reloadControls()
    }

    func setValue(_ action: SCToggleAction, value: Bool) async throws {
        let key = "toggle:\(action.rawValue)"
        guard running.insert(key).inserted else { throw SCControlError.duplicateActivation }
        try await acquireExecutionSlot()
        defer {
            running.remove(key)
            releaseExecutionSlot()
        }
        try await SCIntentExecutor.shared.setValue(action, value: value)
        SCControlRefreshManager.shared.reloadControls(force: true)
    }

    private func acquireExecutionSlot() async throws {
        try Task.checkCancellation()
        if !isExecuting {
            isExecuting = true
            return
        }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelledWaiters.remove(id) != nil {
                    continuation.resume()
                } else {
                    waiters.append((id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
        try Task.checkCancellation()
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            cancelledWaiters.insert(id)
            return
        }
        waiters.remove(at: index).continuation.resume()
    }

    private func releaseExecutionSlot() {
        if waiters.isEmpty {
            isExecuting = false
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }

    private func fingerprint(for request: SCControlRequest) -> String {
        [
            request.action.rawValue,
            request.targetID ?? "",
            request.operation?.rawValue ?? "",
            request.djMode?.rawValue ?? "",
            request.sleepDuration?.rawValue ?? "",
            request.audioEffect?.rawValue ?? "",
        ].joined(separator: "|")
    }
}

struct SCPlaylistQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SCPlaylistEntity] {
        SCControlStateManager.shared.snapshot().playlists
            .filter { identifiers.contains($0.id) }
            .map(SCPlaylistEntity.init)
    }

    func entities(matching string: String) async throws -> [SCPlaylistEntity] {
        let key = string.lowercased()
        return SCControlStateManager.shared.snapshot().playlists
            .filter { key.isEmpty || $0.title.lowercased().contains(key) }
            .prefix(50)
            .map(SCPlaylistEntity.init)
    }

    func suggestedEntities() async throws -> [SCPlaylistEntity] {
        SCControlStateManager.shared.snapshot().playlists.prefix(30).map(SCPlaylistEntity.init)
    }
}

struct SCArtistQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SCArtistEntity] {
        SCControlStateManager.shared.snapshot().artists
            .filter { identifiers.contains($0.id) }
            .map(SCArtistEntity.init)
    }

    func entities(matching string: String) async throws -> [SCArtistEntity] {
        let key = string.lowercased()
        return SCControlStateManager.shared.snapshot().artists
            .filter { key.isEmpty || $0.title.lowercased().contains(key) }
            .prefix(50)
            .map(SCArtistEntity.init)
    }

    func suggestedEntities() async throws -> [SCArtistEntity] {
        SCControlStateManager.shared.snapshot().artists.prefix(30).map(SCArtistEntity.init)
    }
}

struct SCAlbumQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SCAlbumEntity] {
        SCControlStateManager.shared.snapshot().albums
            .filter { identifiers.contains($0.id) }
            .map(SCAlbumEntity.init)
    }

    func entities(matching string: String) async throws -> [SCAlbumEntity] {
        let key = string.lowercased()
        return SCControlStateManager.shared.snapshot().albums
            .filter { key.isEmpty || $0.title.lowercased().contains(key) }
            .prefix(50)
            .map(SCAlbumEntity.init)
    }

    func suggestedEntities() async throws -> [SCAlbumEntity] {
        SCControlStateManager.shared.snapshot().albums.prefix(30).map(SCAlbumEntity.init)
    }
}

struct SCRadioStationQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SCRadioStationEntity] {
        SCControlStateManager.shared.snapshot().radioStations
            .filter { identifiers.contains($0.id) }
            .map(SCRadioStationEntity.init)
    }

    func entities(matching string: String) async throws -> [SCRadioStationEntity] {
        let key = string.lowercased()
        return SCControlStateManager.shared.snapshot().radioStations
            .filter { key.isEmpty || $0.title.lowercased().contains(key) || $0.subtitle.lowercased().contains(key) }
            .prefix(50)
            .map(SCRadioStationEntity.init)
    }

    func suggestedEntities() async throws -> [SCRadioStationEntity] {
        SCControlStateManager.shared.snapshot().radioStations.prefix(30).map(SCRadioStationEntity.init)
    }
}

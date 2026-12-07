import Combine
import Foundation
import OpenTuneCore
import SwiftUI

/// macOS Smart Shuffle integration. It reuses the same Core manager and
/// pipeline as iOS, so preferences and learned state stay portable, while mac
/// playback keeps its own queue and player.
@MainActor
final class MacSmartShuffleController: ObservableObject {
    static let shared = MacSmartShuffleController()

    @Published private(set) var preferences: SmartShufflePreferences = .default

    private let manager = SmartShuffleManager.shared
    private weak var player: MacPlayer?
    private weak var library: MacLibrary?
    private var feedbackTask: Task<Void, Never>?
    private var memorySnapshotTask: Task<Void, Never>?
    private var memorySnapshot = MusicMemorySnapshot.empty
    private var terminateObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?

    /// Same synchronized key the iOS controller writes, so learned state and
    /// preferences travel between the account's devices through the existing
    /// cloud-settings pipeline.
    private static let portableStateKey = "smartShuffle.state"

    private init() {}

    private static var storageURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenTune", isDirectory: true)
        return base.appendingPathComponent("SmartShuffle/state.json")
    }

    func attach(player: MacPlayer, library: MacLibrary) {
        guard self.player == nil else { return }
        self.player = player
        self.library = library
        manager.configureStorage(Self.storageURL)
        loadPreferences()
        player.smartShuffleOrder = { [weak self] songs, current in
            self?.order(songs, current: current) ?? songs
        }
        restorePortableState()
        refreshMemorySnapshot()
        startFeedbackLoop()
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadSynchronizedPreferences() }
            }
        }
        if terminateObserver == nil {
            terminateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushPortableState() }
            }
        }
    }

    func flushPortableState() {
        guard let data = try? JSONEncoder().encode(manager.portableState()),
              let text = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(text, forKey: Self.portableStateKey)
    }

    private func restorePortableState() {
        guard let text = UserDefaults.standard.string(forKey: Self.portableStateKey),
              let data = text.data(using: .utf8),
              let state = try? JSONDecoder().decode(SmartShufflePortableState.self, from: data) else { return }
        manager.restore(state)
        preferences = manager.preferences
    }

    func updatePreferences(_ update: SmartShufflePreferences) {
        guard update != preferences else { return }
        preferences = update
        manager.updatePreferences(update)
        if let data = try? JSONEncoder().encode(update),
           let text = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(text, forKey: SmartShuffleControllerKeys.preferences)
        }
        flushPortableState()
        if let player, player.isShuffled, player.shuffleMode == .intelligent {
            player.reshuffleSmartShuffle()
        }
    }

    func resetPreferences() {
        updatePreferences(.default)
    }

    private func loadPreferences() {
        if let text = UserDefaults.standard.string(forKey: SmartShuffleControllerKeys.preferences),
           let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(SmartShufflePreferences.self, from: data) {
            preferences = decoded
            manager.updatePreferences(decoded)
        } else {
            preferences = manager.preferences
        }
    }

    /// Cloud settings arrive through UserDefaults; re-read so a preference or
    /// learned change made on another device reaches this player.
    private func reloadSynchronizedPreferences() {
        // Learned state and preferences are separate keys; restore the state
        // first so a device that only learned new signals still picks it up.
        restorePortableState()
        guard let text = UserDefaults.standard.string(forKey: SmartShuffleControllerKeys.preferences),
              let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SmartShufflePreferences.self, from: data),
              decoded != preferences else { return }
        preferences = decoded
        manager.updatePreferences(decoded)
        if let player, player.isShuffled, player.shuffleMode == .intelligent {
            player.reshuffleSmartShuffle()
        }
    }

    private func order(_ songs: [Song], current: Song?) -> [Song] {
        guard FeatureFlags.isEnabled(FeatureFlags.smartShuffle), !songs.isEmpty else { return songs }
        let now = Date()
        manager.endSessionIfIdle(now: now)
        let context = SmartShuffleContext(
            source: .library,
            hour: Calendar.current.component(.hour, from: now),
            weekday: Calendar.current.component(.weekday, from: now) - 1,
            contextArtistKeys: Set(songs.prefix(40).map { MusicMemorySnapshot.artistKey(for: $0) }),
            contextGenreKeys: Set(songs.prefix(40).compactMap { $0.genre.map(MusicMemorySnapshot.key) }),
            contextVideoIds: Set(songs.map(\.videoId)),
            downloadedIds: library?.downloadedIds ?? []
        )
        let candidates = SmartShuffleCandidateFactory.candidates(
            songs: songs,
            context: context,
            memory: memorySnapshot,
            now: now,
            downloadedIds: library?.downloadedIds ?? []
        )
        let result = manager.rank(
            candidates: candidates,
            current: current,
            context: context,
            memory: memorySnapshot,
            now: now
        )
        return result.songs.isEmpty ? songs : result.songs
    }

    private func refreshMemorySnapshot() {
        memorySnapshotTask?.cancel()
        memorySnapshotTask = Task { [weak self] in
            let snapshot = await MusicMemoryStore.shared.snapshot()
            guard let self, !Task.isCancelled else { return }
            self.memorySnapshot = snapshot
        }
    }

    private func startFeedbackLoop() {
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            for await event in ListeningEventBus.shared.events() {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case let .session(session):
                    let kind: SmartShuffleFeedbackKind
                    switch session.endReason {
                    case .finished: kind = .completed
                    case .skippedNext, .skippedPrevious:
                        kind = session.countsAsPlay ? .completed : .skipped
                    case .replaced: kind = .skipped
                    case .stopped: kind = session.countsAsPlay ? .completed : .skipped
                    }
                    self.manager.record(
                        SmartShuffleFeedbackEvent(kind: kind, song: session.song, at: session.endedAt)
                    )
                    self.flushPortableState()
                case let .likeChanged(song, liked, at):
                    self.manager.record(SmartShuffleFeedbackEvent(
                        kind: liked ? .favorited : .unfavorited,
                        song: song,
                        at: at
                    ))
                    self.flushPortableState()
                case .historyCleared:
                    self.refreshMemorySnapshot()
                }
            }
        }
    }
}

enum SmartShuffleControllerKeys {
    static let preferences = "smartShuffle.preferences"
}

// MARK: - Shuffle Mode sheet (macOS)

@MainActor
final class MacShuffleModePresenter: ObservableObject {
    static let shared = MacShuffleModePresenter()

    @Published var isPresented = false
    private weak var player: MacPlayer?
    private var pendingSongs: [Song]?

    private init() {}

    var smartShuffleAvailable: Bool {
        FeatureFlags.isEnabled(FeatureFlags.smartShuffle)
    }

    func activate(for player: MacPlayer, songs: [Song]? = nil) {
        self.player = player
        pendingSongs = songs
        if smartShuffleAvailable {
            isPresented = true
        } else {
            apply(.standard)
        }
    }

    func select(_ mode: ShuffleMode) {
        apply(mode)
        isPresented = false
    }

    var currentMode: ShuffleMode { player?.shuffleMode ?? .standard }
    var isShuffled: Bool { player?.isShuffled ?? false }

    private func apply(_ mode: ShuffleMode) {
        guard let player else { return }
        if let songs = pendingSongs {
            pendingSongs = nil
            player.playAll(songs)
        }
        player.selectShuffleMode(mode)
    }
}

struct MacShuffleModeSheet: View {
    @ObservedObject private var presenter = MacShuffleModePresenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: MacSpacing.sm) {
            Text("Shuffle Mode")
                .font(.headline)
                .padding(.top, MacSpacing.sm)

            option(.standard, title: "Shuffle", description: "Play songs in a randomized order.") {
                Image(systemName: "shuffle")
            }

            if presenter.smartShuffleAvailable {
                option(
                    .intelligent,
                    title: "Smart Shuffle",
                    description: "A personalized mix that adapts to your music taste and listening habits."
                ) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "shuffle")
                        Image(systemName: "sparkles")
                            .font(.system(size: 8, weight: .bold))
                            .offset(x: 5, y: -5)
                    }
                    .frame(width: 26, height: 24)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, MacSpacing.md)
        .padding(.bottom, MacSpacing.sm)
        .frame(width: 380, height: 216)
        .background(MacTheme.background)
    }

    private func option<Icon: View>(
        _ mode: ShuffleMode,
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let selected = presenter.currentMode == mode && presenter.isShuffled
        return Button {
            presenter.select(mode)
            dismiss()
        } label: {
            HStack(spacing: MacSpacing.sm) {
                icon()
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? MacTheme.accent : MacTheme.primaryText)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(description).font(.caption).foregroundStyle(MacTheme.subtle)
                }
                Spacer(minLength: MacSpacing.xs)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? MacTheme.accent : MacTheme.subtle.opacity(0.5))
            }
            .padding(.horizontal, MacSpacing.sm)
            .padding(.vertical, MacSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? MacTheme.accent.opacity(0.14) : Color.primary.opacity(0.06))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(selected ? "Selected" : ""))
    }
}

extension View {
    func macShuffleModeSheet() -> some View {
        modifier(MacShuffleModeSheetModifier())
    }
}

private struct MacShuffleModeSheetModifier: ViewModifier {
    @ObservedObject private var presenter = MacShuffleModePresenter.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: $presenter.isPresented) {
            MacShuffleModeSheet()
        }
    }
}

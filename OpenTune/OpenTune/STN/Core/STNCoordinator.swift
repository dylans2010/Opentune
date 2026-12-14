import OpenTuneCore
import SwiftUI

/// The root owns the cancellable indexing task, independent of Home scroll position.
struct STNBackgroundManager: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var playback: NowPlayingStatus
    @Environment(\.scenePhase) private var phase
    @State private var observation: PerformanceObservation?
    @State private var admitted = false
    @State private var day = StatisticsDay.today()

    private var refreshID: String {
        return "\(library.revision):\(library.offlineRevision):\(phase):\(playback.isPlaying):\(day):"
            + "\(admitted):\(STNCoordinator.shared.retry)"
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear {
                let coordinator = AppPerformanceSystem.shared.coordinator
                admitted = coordinator.policy.allowsLibraryIndexing && coordinator.policy.allowsDiscretionaryIntelligence
                observation = coordinator.observe { policy, _ in
                    admitted = policy.allowsLibraryIndexing && policy.allowsDiscretionaryIntelligence
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                day = StatisticsDay.today()
            }
            .onReceive(player.$lyrics) { lyrics in
                if lyrics != nil, let id = player.current?.id {
                    STNCoordinator.shared.sourceChanged(id, playing: playback.isPlaying)
                }
            }
            .task(id: refreshID) {
                guard phase == .active else { return }
                await STNCoordinator.shared.refresh(library.intelligenceStore, canIndex: admitted && !playback.isPlaying)
            }
            .onDisappear {
                observation?.cancel()
                observation = nil
                STNCoordinator.shared.stop()
            }
    }
}

@MainActor @Observable
final class STNCoordinator {
    static let shared = STNCoordinator()
    private(set) var picks: [STNRecommendation] = []
    private(set) var feedback = STNFeedbackStore()
    private(set) var loading = false
    private(set) var saving = false
    private(set) var retry = 0
    var error: String?
    private var started = false
    private var epoch = 0
    private var requestedScan = false
    private var changed = Set<String>()
    var viewing = false
    private var submission: Task<Void, Never>?
    var selected: STNRecommendation? { picks.first }

    func stop() {
        epoch &+= 1
        submission?.cancel()
        submission = nil
        saving = false
        loading = false
        started = false
        viewing = false
        requestedScan = false
        changed.removeAll()
        error = nil
        picks = []
        feedback = STNFeedbackStore()
        GlobalCacheManager.shared.unregister(STNEngine.shared)
        Task { await STNEngine.shared.purgeCacheMemory() }
    }

    func rescan() {
        requestedScan = true
        retry &+= 1
    }

    func sourceChanged(_ id: String, playing: Bool) {
        changed.insert(id)
        if !playing { retry &+= 1 }
    }

    func refresh(_ store: LibraryStore, canIndex: Bool) async {
        guard FeatureFlags.isEnabled(FeatureFlags.songToNote) else { return }
        epoch &+= 1
        let token = epoch
        let engine = STNEngine.shared
        let first = !started
        loading = true
        defer { if token == epoch { loading = false } }
        do {
            if first {
                GlobalCacheManager.shared.register(engine)
                let cached = try await engine.cached(store)
                try Task.checkCancellation()
                guard epoch == token else { return }
                apply(cached)
                started = true
            }
            guard canIndex else { return }
            try await Task.sleep(for: first ? .seconds(3) : .milliseconds(450))
            let force = requestedScan
            let dirty = changed
            let coordinator = BackgroundWorkCoordinator.shared
            var result = try await coordinator.run(lane: .intelligence, priority: .backgroundRefresh) {
                try await engine.prepare(store, force: force, maintenance: false, changed: dirty)
            }
            try Task.checkCancellation()
            requestedScan = false
            changed.subtract(dirty)
            while true {
                try Task.checkCancellation()
                guard epoch == token else { return }
                apply(result, keepingSelection: viewing)
                if !result.pending { break }
                try await Task.sleep(for: .seconds(2))
                result = try await coordinator.run(lane: .intelligence, priority: .maintenance) {
                    try await engine.advance(store)
                }
            }
        } catch is CancellationError {
        } catch {
            if token == epoch { self.error = String(localized: "Couldn’t refresh Song to Note. Try again.") }
        }
    }

    private func apply(_ result: STNResults, keepingSelection: Bool = false) {
        guard FeatureFlags.isEnabled(FeatureFlags.songToNote) else { return }
        var updated = result.picks
        if keepingSelection, let selected, let index = updated.firstIndex(where: {
            $0.id == selected.id && $0.segments.contains(where: { $0.id == selected.segment.id })
        }) {
            updated.remove(at: index)
            updated.insert(selected, at: 0)
        }
        picks = updated
        feedback = result.feedback
    }

    func select(_ pick: STNRecommendation) {
        picks.removeAll { $0.id == pick.id }
        picks.insert(pick, at: 0)
    }

    func next() {
        guard picks.count > 1 else { return }
        let previous = picks.removeFirst()
        picks.append(previous)
    }

    func choose(_ segment: STNSongSegment) {
        guard var pick = selected else { return }
        let colors = STNColorEngine.palette(for: segment, artwork: pick.artwork, profile: feedback.profile)
        guard let color = colors.first else { return }
        pick.segment = segment
        pick.colors = colors
        pick.color = color
        select(pick)
    }

    func shown(_ pick: STNRecommendation, store: LibraryStore) async {
        do {
            let result = try await STNEngine.shared.record(pick, feedback: nil, store: store)
            if !Task.isCancelled { feedback = result.feedback }
        } catch is CancellationError {
        } catch {
            self.error = String(localized: "Couldn’t save Note history.")
        }
    }

    func submit(_ response: STNFeedback, for pick: STNRecommendation, store: LibraryStore) {
        guard !saving, FeatureFlags.isEnabled(FeatureFlags.songToNote) else { return }
        saving = true
        submission = Task {
            defer { saving = false }
            do {
                let result = try await STNEngine.shared.record(pick, feedback: response, store: store)
                try Task.checkCancellation()
                apply(result)
                let shouldAdvance = response.vote == .accepted || response.reasons.contains(.different)
                    || response.reasons.contains(.repetitive) || response.reasons.contains(.share)
                if shouldAdvance && selected?.id == pick.id { next() }
            } catch is CancellationError {
            } catch {
                self.error = String(localized: "Couldn’t save feedback. Try again.")
            }
        }
    }
}

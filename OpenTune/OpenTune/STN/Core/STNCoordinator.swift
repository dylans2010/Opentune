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
    var strategy = STNStrategy.daily
    var expression: STNExpressionSession?
    var previewRequest: UUID?
    private(set) var daily = [STNRecommendation]()
    private var query = 0
    private var interaction: Task<Void, Never>?
    private var search: Task<Void, Never>?
    private(set) var searching = false
    var noMatch = false

    func cancelSearch() {
        search?.cancel()
        search = nil
        searching = false
        query &+= 1
    }

    func endSession() {
        cancelSearch()
        viewing = false
        expression = nil
        noMatch = false
        previewRequest = nil
        strategy = .daily
        picks = daily
    }

    func find(_ mode: STNStrategy, store: LibraryStore, request: String? = nil, refine: Bool = false,
              completion: (@MainActor () -> Void)? = nil) {
        search?.cancel()
        searching = true
        noMatch = false
        query &+= 1
        let current = query
        search = Task {
            defer { if query == current { searching = false } }
            do {
                var intent: STNExpressionSession?
                if let request {
                    let policy = AppPerformanceSystem.shared.coordinator.policy
                    intent = try await STNExpressionEngine.interpret(request, previous: refine ? expression : nil,
                        pick: selected, useModel: policy.allowsDiscretionaryIntelligence)
                }
                let results = try await STNEngine.shared.recommendations(store, strategy: mode, intent: intent)
                try Task.checkCancellation()
                guard current == query else { return }
                guard !results.isEmpty else { noMatch = true; return }
                strategy = mode
                expression = intent
                picks = results
                if let first = results.first, intent != nil { mutate(.observe(.request, first), store: store) }
                completion?()
            } catch is CancellationError {
            } catch { noMatch = true }
        }
    }

    func revisit(_ item: STNHistoryEntry, store: LibraryStore) async -> Bool {
        guard var pick = try? await STNEngine.shared.recommendations(store, strategy: .mix, only: item.song.id).first,
              let segment = pick.segments.first(where: { $0.id == item.segment.id && $0.end == item.segment.end }),
              !Task.isCancelled else { return false }
        pick.segment = segment
        pick.colors = STNColorEngine.palette(for: segment, artwork: pick.artwork, profile: feedback.combined(for: nil))
        if let original = pick.colors.first(where: { $0.hex == item.color.hex }) {
            pick.color = original
        } else if let replacement = pick.colors.first {
            pick.unavailableOriginalColor = item.color
            pick.color = replacement
        }
        expression = nil
        strategy = .mix
        picks = daily
        select(pick)
        mutate(.observe(.revisited, pick), store: store)
        return true
    }

    func mutate(_ mutation: STNMutation, store: LibraryStore) {
        guard FeatureFlags.isEnabled(FeatureFlags.songToNote) else { return }
        let prior = interaction
        interaction = Task {
            await prior?.value
            guard !Task.isCancelled else { return }
            do {
                let engine = STNEngine.shared
                let saved = try await engine.mutate(mutation, store: store)
                try Task.checkCancellation()
                feedback = saved
                switch mutation {
                case .undo, .reset, .clear:
                    let result = try await engine.refreshQueue(store)
                    try Task.checkCancellation()
                    apply(result)
                    expression = nil
                    strategy = .daily
                default: break
                }
            } catch is CancellationError {
            } catch { self.error = String(localized: "Couldn’t save feedback. Try again.") }
        }
    }
    private var submission: Task<Void, Never>?
    var selected: STNRecommendation? { picks.first }

    func stop() {
        epoch &+= 1
        interaction?.cancel()
        interaction = nil
        daily = []
        endSession()
        if SiriNavigator.shared.sheet == .stn { SiriNavigator.shared.sheet = nil }
        STNWidgetSnapshot.publish(nil)
        STNNotificationManager.cancel()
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
                apply(cached, keepingSelection: viewing || SiriNavigator.shared.sheet == .stn)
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
                if viewing, strategy != .daily || expression != nil {
                    let mode = strategy
                    let currentQuery = query
                    let live = try await engine.recommendations(store, strategy: mode, intent: expression)
                    try Task.checkCancellation()
                    if query == currentQuery, viewing, epoch == token {
                        let current = selected
                        picks = live
                        if let current, live.contains(where: { candidate in
                            candidate.id == current.id && candidate.segments.contains(where: { $0.id == current.segment.id && $0.end == current.segment.end })
                        }) { select(current) }
                    }
                }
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
        daily = result.picks
        feedback = result.feedback
        if keepingSelection, strategy != .daily || expression != nil { return }
        var updated = result.picks
        if keepingSelection, let selected, let index = updated.firstIndex(where: {
            $0.id == selected.id && $0.segments.contains(where: { $0.id == selected.segment.id && $0.end == selected.segment.end })
        }) {
            updated.remove(at: index)
            updated.insert(selected, at: 0)
        }
        picks = updated
    }

    func select(_ pick: STNRecommendation) {
        picks.removeAll { $0.id == pick.id }
        picks.insert(pick, at: 0)
    }

    func skip(_ store: LibraryStore) {
        guard let pick = selected, picks.count > 1 else { return }
        mutate(.observe(.skipped, pick), store: store)
        next()
    }

    func next() {
        guard picks.count > 1 else { return }
        let previous = picks.removeFirst()
        picks.append(previous)
    }

    func choose(_ segment: STNSongSegment) {
        guard var pick = selected else { return }
        let colors = STNColorEngine.palette(for: segment, artwork: pick.artwork, profile: feedback.combined(for: expression))
        guard let color = colors.first else { return }
        if pick.segment.id != segment.id { pick.unavailableOriginalColor = nil }
        pick.segment = segment
        pick.colors = colors
        pick.color = color
        select(pick)
    }

    func shown(_ pick: STNRecommendation, store: LibraryStore) async {
        do {
            let result = try await STNEngine.shared.record(pick, feedback: nil, store: store)
            if !Task.isCancelled && FeatureFlags.isEnabled(FeatureFlags.songToNote) { feedback = result.feedback }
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
                feedback = result.feedback
                let dailyResult = try await STNEngine.shared.refreshQueue(store)
                try Task.checkCancellation()
                daily = dailyResult.picks
                guard viewing else { picks = daily; return }
                guard selected?.momentID == pick.momentID else { return }
                var updated = daily
                if strategy != .daily || expression != nil {
                    updated = try await STNEngine.shared.recommendations(store, strategy: strategy, intent: expression)
                    try Task.checkCancellation()
                }
                let sameSong = response.reasons == [.part] || response.reasons == [.color]
                picks = updated
                if response.vote == .saved || response.vote == .used {
                    select(pick)
                } else if sameSong {
                    select(pick)
                    if response.reasons.contains(.part), let other = pick.segments.first(where: { $0.id != pick.segment.id }) {
                        choose(other)
                    } else if response.reasons.contains(.color) {
                        choose(pick.segment)
                        if selected?.color == pick.color, var alternative = selected,
                           let color = alternative.colors.first(where: { $0 != pick.color }) {
                            alternative.color = color
                            select(alternative)
                        }
                    }
                } else if response.vote == .sameMood {
                    if let other = updated.first(where: { candidate in
                        candidate.id != pick.id && candidate.segments.contains(where: { $0.mood == pick.segment.mood })
                    }), let clip = other.segments.first(where: { $0.mood == pick.segment.mood }) {
                        select(other)
                        choose(clip)
                    } else {
                        select(pick)
                        self.error = String(localized: "No matching moments yet")
                    }
                } else if [.accepted, .more, .less, .rejected].contains(response.vote) || !response.reasons.isEmpty {
                    if selected?.id == pick.id { next() }
                }
            } catch is CancellationError {
            } catch {
                self.error = String(localized: "Couldn’t save feedback. Try again.")
            }
        }
    }
}

extension STNCoordinator {
    func systemSelection(_ action: STNAction, feeling: String?, store: LibraryStore) async throws -> STNRecommendation {
        let engine = STNEngine.shared
        if !started { apply(try await engine.cached(store), keepingSelection: viewing) }
        switch action {
        case .daily:
            if daily.isEmpty { daily = try await engine.refreshQueue(store).picks }
            guard !daily.isEmpty else { throw SiriError.noRecommendations }
            expression = nil
            strategy = .daily
            picks = daily
        case .find, .feeling, .romantic, .nostalgic, .energetic, .mysterious:
            var intent: STNExpressionSession?
            if action != .find {
                let request = action == .feeling ? feeling ?? "" : action.rawValue
                guard !request.isEmpty else { throw SiriError.noRecommendations }
                intent = try await STNExpressionEngine.interpret(request, previous: nil, pick: nil,
                    useModel: AppPerformanceSystem.shared.coordinator.policy.allowsDiscretionaryIntelligence)
            }
            let result = try await engine.recommendations(store, strategy: .now, intent: intent)
            guard !result.isEmpty else { throw SiriError.noRecommendations }
            strategy = .now
            expression = intent
            picks = result
        case .another:
            guard picks.count > 1 else { throw SiriError.noRecommendations }
            next()
        case .preview:
            guard selected != nil else { throw SiriError.noRecommendations }
            previewRequest = UUID()
        case .save:
            guard let pick = selected else { throw SiriError.noRecommendations }
            feedback = try await engine.record(pick, feedback: STNFeedback(vote: .saved), store: store).feedback
            daily = try await engine.refreshQueue(store).picks
        case .open: break
        }
        guard let selected else { throw SiriError.noRecommendations }
        return selected
    }
}

import AVFAudio
import AVKit
import MediaPlayer
import OpenTuneCore
import SwiftUI
import UIKit

struct PlayerLikeButton: View {
    @EnvironmentObject private var library: Library
    let song: Song
    let tint: Color

    var body: some View {
        let liked = library.isLiked(song)
        Button {
            Haptics.selection()
            library.toggleLike(song)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(liked ? tint : Color.white.opacity(0.72))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(liked ? "Remove from Liked Songs" : "Like Song")
        .accessibilityIdentifier("now-playing-like")
    }
}

struct PlayerCheckButton: View {
    @EnvironmentObject private var library: Library
    let song: Song
    var inactiveTint: Color = .white
    var onAddToPlaylist: (() -> Void)? = nil

    private var isLiked: Bool { library.isLiked(song) }
    private var isInLibrary: Bool { library.isLiked(song) || library.isSavedSong(song) }

    var body: some View {
        Button {
            Haptics.selection()
            if isLiked, let onAddToPlaylist {
                onAddToPlaylist()
            } else {
                library.toggleLike(song)
            }
        } label: {
            Image(systemName: isInLibrary ? "checkmark" : "plus")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(isLiked ? Color.black.opacity(0.78) : inactiveTint)
                .frame(width: 32, height: 32)
                .background(isLiked ? AppTheme.accent : Color.clear, in: Circle())
                .overlay {
                    if !isLiked {
                        Circle().strokeBorder(inactiveTint.opacity(0.45), lineWidth: 1)
                    }
                }
                .contentShape(Circle())
                .animation(.snappy(duration: 0.22), value: isLiked)
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(isLiked && onAddToPlaylist != nil ? "Add to Playlist" : (isLiked ? "Remove from Liked Songs" : "Like Song"))
        .accessibilityHint(isLiked && onAddToPlaylist != nil ? "Opens the playlists this song can be added to" : "")
        .accessibilityIdentifier("now-playing-like-check")
    }
}

struct PlayerLibraryButton: View {
    @EnvironmentObject private var library: Library
    let song: Song
    let tint: Color

    var body: some View {
        let isSaved = library.isSavedSong(song)
        Button(role: isSaved ? .destructive : nil) {
            Haptics.selection()
            library.toggleSavedSong(song)
        } label: {
            Image(systemName: "music.pages")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(isSaved ? AppTheme.destructive : Color.white.opacity(0.72))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .tint(isSaved ? AppTheme.destructive : tint)
        .accessibilityLabel(isSaved ? "Remove from Library" : "Add to Library")
        .accessibilityIdentifier("now-playing-library")
    }
}

struct PlayerAddToPlaylistButton: View {
    let tint: Color
    var identifier = "now-playing-add-to-playlist"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("Add to Playlist")
        .accessibilityIdentifier(identifier)
    }
}

struct PlayerPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct PlayerSeekBar: View {
    @PlayerHandle private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var scrub: Double?
    let tint: Color
    var chromeTint: Color = .white
    let repeatSection: ClosedRange<Double>?
    let repeatSectionEnabled: Bool

    var body: some View {
        ProgressReader { progress in
            seekTrack(position: progress.position, duration: progress.duration)
        }
    }

    private func seekTrack(position: Double, duration: Double) -> some View {
        let activePosition = scrub ?? position
        let safeDuration = max(duration, 1)
        let fraction = min(max(activePosition / safeDuration, 0), 1)
        let isScrubbing = scrub != nil
        let trackHeight: CGFloat = isScrubbing ? 10 : 8

        return VStack(spacing: 6) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(chromeTint.opacity(0.22))
                        .frame(height: trackHeight)

                    if let section = repeatSection, duration > 0 {
                        let start = CGFloat(min(max(section.lowerBound / duration, 0), 1)) * width
                        let end = CGFloat(min(max(section.upperBound / duration, 0), 1)) * width
                        Capsule(style: .continuous)
                            .fill(tint.opacity(repeatSectionEnabled ? 0.55 : 0.32))
                            .frame(width: max(4, end - start), height: trackHeight)
                            .offset(x: start)
                    }

                    Rectangle()
                        .fill(chromeTint)
                        .frame(width: width * fraction, height: trackHeight)
                }
                .frame(height: trackHeight)
                .clipShape(Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if scrub == nil { Haptics.selection() }
                            let clamped = min(max(value.location.x / width, 0), 1)
                            scrub = clamped * safeDuration
                        }
                        .onEnded { value in
                            let clamped = min(max(value.location.x / width, 0), 1)
                            let target = clamped * safeDuration
                            Haptics.selection()
                            player.seek(to: target)
                            scrub = nil
                        }
                )
            }
            .frame(height: 24)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8), value: isScrubbing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text(sectionAccessibilityValue(position: activePosition, duration: duration)))
            .accessibilityAdjustableAction { direction in
                let delta: Double = direction == .increment ? 10 : -10
                let target = min(max(position + delta, 0), safeDuration)
                player.seek(to: target)
            }

            HStack(spacing: 0) {
                Text(formatTime(activePosition))
                Spacer()
                Text("-" + formatTime(max(0, duration - activePosition)))
            }
            .font(.caption2.monospacedDigit())
            .accessibilityHidden(true)
            .foregroundStyle(chromeTint.opacity(isScrubbing ? 0.95 : 0.70))
            .adaptiveAnimation(.easeOut(duration: 0.2), value: isScrubbing, reduceMotion: reduceMotion)
        }
    }

    private func sectionAccessibilityValue(position: Double, duration: Double) -> String {
        let base = String(localized: "\(formatTime(position)) of \(formatTime(duration))")
        guard let section = repeatSection else { return base }
        let state = repeatSectionEnabled ? String(localized: "repeating") : String(localized: "marked")
        return base + ", " + String(localized: "section \(formatTime(section.lowerBound)) to \(formatTime(section.upperBound)) \(state)")
    }
}

/// Replaces the seek bar while a track is resolving/buffering so the user can tell the
/// song is loading instead of staring at a static scrubber. Same footprint as
/// `PlayerSeekBar` (24pt track + time row) so the dock doesn't jump.
struct PlayerSeekLoadingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tint: Color
    var chromeTint: Color = .white

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(chromeTint.opacity(0.22))
                    if reduceMotion {
                        Capsule(style: .continuous)
                            .fill(tint.opacity(0.85))
                            .frame(width: max(geo.size.width * 0.35, 24))
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 120.0)) { context in
                            let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                            Capsule(style: .continuous)
                                .fill(tint)
                                .frame(width: max(geo.size.width * 0.32, 24))
                                .offset(x: -max(geo.size.width * 0.32, 24)
                                    + (geo.size.width + max(geo.size.width * 0.32, 24)) * cycle)
                        }
                    }
                }
                .frame(height: 8)
                .clipShape(Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 24)

            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Loading")
                    .contentTransition(.opacity)
                Spacer()
            }
            .font(.caption2.monospacedDigit())
            .accessibilityHidden(true)
            .foregroundStyle(chromeTint.opacity(0.70))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

enum PlaybackSpeed {
    static let options: [Float] = [0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 2]

    static func label(_ value: Float) -> String {
        let text = value == value.rounded() ? String(format: "%.0f", value) : String(format: "%g", value)
        return text + "×"
    }
}

struct QueuePane: View {
    @EnvironmentObject private var player: Player
    @ObservedObject private var djSession = DJSession.shared
    @ObservedObject private var smartShuffle = SmartShuffleController.shared

    var onShowHistory: (() -> Void)?

    @State private var editMode: EditMode = .inactive
    @State private var showingAddToQueue = false

    private enum SleepTimerOption: Hashable {
        case off
        case minutes(Int)
        case endOfSong

        var label: String {
            switch self {
            case .off: return String(localized: "Off")
            case .minutes(let value): return "\(value)m"
            case .endOfSong: return String(localized: "End")
            }
        }
    }

    private static let baseSleepOptions: [SleepTimerOption] = [
        .off, .minutes(15), .minutes(30), .minutes(45), .minutes(60), .endOfSong,
    ]

    private var sleepOptions: [SleepTimerOption] {
        var options = Self.baseSleepOptions
        if let custom = customSleepMinutes, !options.contains(.minutes(custom)) {
            options.append(.minutes(custom))
        }
        return options
    }

    /// Remaining minutes when the timer was started with a value outside the
    /// standard options (for example the default sleep timer from Settings).
    private var customSleepMinutes: Int? {
        guard !player.sleepAtSongEnd, let at = player.sleepAt else { return nil }
        let remaining = max(1, Int((at.timeIntervalSinceNow / 60).rounded()))
        if [15, 30, 45, 60].contains(where: { abs($0 - remaining) <= 1 }) { return nil }
        return remaining
    }

    private var sleepSelection: Binding<SleepTimerOption> {
        Binding(
            get: {
                if player.sleepAtSongEnd { return .endOfSong }
                guard let at = player.sleepAt else { return .off }
                let remaining = max(1, Int((at.timeIntervalSinceNow / 60).rounded()))
                if let standard = [15, 30, 45, 60].min(by: { abs($0 - remaining) < abs($1 - remaining) }),
                   abs(standard - remaining) <= 1 {
                    return .minutes(standard)
                }
                return .minutes(remaining)
            },
            set: { option in
                Haptics.selection()
                switch option {
                case .off:
                    player.sleep(inMinutes: nil)
                case .minutes(let value):
                    player.sleep(inMinutes: value)
                case .endOfSong:
                    player.sleepAtEndOfSong()
                }
            }
        )
    }

    private var indexedUpNext: [IndexedSong] { Array(player.upNext).indexed }
    private var manuallyQueued: [IndexedSong] { indexedUpNext.filter { player.isManuallyQueued($0.song) } }
    private var afterQueueVideoIds: Set<String> { Set(player.afterQueueSongs.map(\.videoId)) }
    private var queueUpcoming: [IndexedSong] {
        let after = afterQueueVideoIds
        return indexedUpNext.filter { !player.isManuallyQueued($0.song) && !after.contains($0.song.videoId) }
    }
    private var afterQueueUpcoming: [IndexedSong] {
        let after = afterQueueVideoIds
        guard !after.isEmpty else { return [] }
        return indexedUpNext.filter { !player.isManuallyQueued($0.song) && after.contains($0.song.videoId) }
    }
    private var playNextDestination: Int { (manuallyQueued.map(\.index).max() ?? -1) + 1 }

    private func tag(for song: Song) -> String? {
        guard !player.isManuallyQueued(song) else { return nil }
        if djSession.isSessionPick(song) { return String(localized: "DJ") }
        if smartShuffle.recommendationIds.contains(song.videoId) { return String(localized: "For You") }
        return nil
    }

    var body: some View {
        let manuallyQueued = self.manuallyQueued
        let queueUpcoming = self.queueUpcoming
        let afterQueueUpcoming = self.afterQueueUpcoming
        List {
            if let current = player.current {
                Section("Now Playing") {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(current.title)
                                .lineLimit(1)
                                .foregroundStyle(AppTheme.textAccent)
                            Text(subtitle(for: current))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } icon: {
                        artwork(for: current)
                    }
                    .accessibilityLabel("Now Playing: \(current.title) by \(current.artist)")
                }
            }

            Section {
                Button {
                    Haptics.selection()
                    showingAddToQueue = true
                } label: {
                    Label("Add to Queue", systemImage: "plus.circle")
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.textAccent)
                }
                .accessibilityIdentifier("queue-add")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sleep Timer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Sleep Timer", selection: sleepSelection) {
                        ForEach(sleepOptions, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("queue-sleep-timer")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Playback Speed")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Speed", selection: Binding(get: { player.speed }, set: { player.speed = $0 })) {
                        ForEach(PlaybackSpeed.options, id: \.self) { value in
                            Text(PlaybackSpeed.label(value))
                                .font(.caption2.monospacedDigit())
                                .tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("queue-speed")
                }
            } header: {
                HStack {
                    Text("Controls")
                    Spacer()
                    HStack(spacing: 14) {
                        shuffleButton
                        repeatButton
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }

            if !manuallyQueued.isEmpty {
                Section {
                    ForEach(manuallyQueued) { item in
                        queueRow(item, moveToPlayNext: item.index == playNextDestination ? nil : { moveToPlayNext(item) })
                    }
                    .onDelete { offsets in remove(offsets, in: manuallyQueued) }
                    .onMove { source, destination in move(within: manuallyQueued, from: source, to: destination) }
                } header: {
                    HStack {
                        Text("Play Next")
                        Spacer()
                        EditButton()
                    }
                }
            }

            Section {
                if queueUpcoming.isEmpty {
                    Text(player.autoplay ? "No more songs in this queue. Autoplay continues below." : "Nothing up next.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(queueUpcoming) { item in
                        queueRow(item, moveToPlayNext: item.index == playNextDestination ? nil : { moveToPlayNext(item) })
                    }
                    .onDelete { offsets in remove(offsets, in: queueUpcoming) }
                    .onMove { source, destination in move(within: queueUpcoming, from: source, to: destination) }
                }
            } header: {
                HStack {
                    Text("Up Next")
                    Spacer()
                    Toggle("Autoplay", isOn: Binding(get: { player.autoplay }, set: { newValue in
                        player.autoplay = newValue
                        if newValue { player.prepareAfterQueue() }
                    }))
                    .labelsHidden()
                    .tint(AppTheme.accent)
                }
            }

            Section {
                if afterQueueUpcoming.isEmpty {
                    if !player.autoplay {
                        Text("Autoplay is off. Turn it on to keep playing after this queue.")
                            .foregroundStyle(.secondary)
                    } else if player.isPreparingAfterQueue {
                        HStack(spacing: AppSpacing.sm) {
                            ProgressView().controlSize(.small)
                            Text("Finding songs for after this queue…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button {
                            Haptics.selection()
                            player.prepareAfterQueue()
                        } label: {
                            Label("Find Songs for After This Queue", systemImage: "sparkles")
                        }
                        Text("Picks made for you will play when this queue ends.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(afterQueueUpcoming) { item in
                        queueRow(item, moveToPlayNext: item.index == playNextDestination ? nil : { moveToPlayNext(item) })
                    }
                    .onDelete { offsets in remove(offsets, in: afterQueueUpcoming) }
                }
            } header: {
                HStack {
                    Text("After This Queue")
                    Spacer()
                    if player.isPreparingAfterQueue { ProgressView().controlSize(.small) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if player.canUndoQueue {
                        Button {
                            Haptics.impact(.light)
                            player.undoQueueChange()
                        } label: {
                            Label("Undo Queue Change", systemImage: "arrow.uturn.backward")
                        }
                    }
                    Button {
                        onShowHistory?()
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                    if !player.upNext.isEmpty {
                        Divider()
                        Button(role: .destructive) {
                            Haptics.impact(.medium)
                            player.clearUpcoming()
                        } label: {
                            Label("Clear Queue", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Queue options")
                .accessibilityIdentifier("queue-options")
            }
        }
        .sheet(isPresented: $showingAddToQueue) {
            AddToQueueSheet()
        }
        .onAppear { player.prepareAfterQueue() }
        .onChange(of: player.current?.videoId) { _, _ in
            player.prepareAfterQueue()
        }
    }

    private func artwork(for song: Song) -> some View {
        Artwork(url: song.thumbnailUrl, size: Art.row, corner: 6)
            .frame(width: 44, height: 44)
            .clipShape(.rect(cornerRadius: 6))
    }

    private func subtitle(for song: Song) -> String {
        [song.artistLine, song.durationText].compactMap { $0 }.joined(separator: " · ")
    }

    private func queueRow(_ item: IndexedSong, moveToPlayNext: (() -> Void)?) -> some View {
        Button {
            Haptics.selection()
            player.jump(to: player.index + 1 + item.index)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.song.title)
                            .lineLimit(1)
                        if let tag = tag(for: item.song) {
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.textAccent)
                        }
                    }
                    Text(subtitle(for: item.song))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } icon: {
                artwork(for: item.song)
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Haptics.impact(.light)
                player.remove(at: IndexSet(integer: item.index))
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if let moveToPlayNext {
                Button {
                    Haptics.selection()
                    moveToPlayNext()
                } label: {
                    Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .tint(AppTheme.accent)
            }
        }
        .contextMenu {
            Button {
                Haptics.selection()
                SongActionCoordinator.shared.presentAddToPlaylist(item.song)
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
            .tint(AppTheme.accent)
            Button {
                Haptics.selection()
                player.jump(to: player.index + 1 + item.index)
            } label: {
                Label("Play Now", systemImage: "play.fill")
            }
            if let moveToPlayNext {
                Button {
                    Haptics.selection()
                    moveToPlayNext()
                } label: {
                    Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            }
            Button(role: .destructive) {
                Haptics.impact(.light)
                player.remove(at: IndexSet(integer: item.index))
            } label: {
                Label("Remove from Queue", systemImage: "trash")
            }
        }
    }

    private var shuffleButton: some View {
        Button {
            Haptics.selection()
            ShuffleModePresenter.shared.activate(for: player)
        } label: {
            Label("Shuffle", systemImage: "shuffle")
        }
        .tint(player.shuffled ? AppTheme.accent : nil)
        .accessibilityValue(player.shuffled ? player.shuffleMode.title : "")
        .accessibilityIdentifier("queue-shuffle")
    }

    private var repeatButton: some View {
        Button {
            Haptics.selection()
            player.repeatMode = player.repeatMode.next
        } label: {
            Label("Repeat", systemImage: player.repeatMode == .one ? "repeat.1" : "repeat")
        }
        .tint(player.repeatMode == .off ? nil : AppTheme.accent)
        .accessibilityValue(repeatTitle)
        .accessibilityIdentifier("queue-repeat")
    }

    private var repeatTitle: String {
        switch player.repeatMode {
        case .all: return String(localized: "All")
        case .one: return String(localized: "One")
        case .off: return String(localized: "Repeat")
        }
    }

    private func remove(_ offsets: IndexSet, in section: [IndexedSong]) {
        let mapped = IndexSet(offsets.compactMap { section.indices.contains($0) ? section[$0].index : nil })
        guard !mapped.isEmpty else { return }
        Haptics.impact(.light)
        player.remove(at: mapped)
    }

    private func move(within section: [IndexedSong], from localSource: IndexSet, to localDestination: Int) {
        let mappedSource = IndexSet(localSource.filter { section.indices.contains($0) }.map { section[$0].index })
        guard !mappedSource.isEmpty else { return }
        let mappedDestination: Int
        if localDestination >= section.count {
            mappedDestination = (section.last?.index ?? 0) + 1
        } else {
            mappedDestination = section[max(0, localDestination)].index
        }
        Haptics.selection()
        player.move(from: mappedSource, to: mappedDestination)
    }

    private func moveToPlayNext(_ item: IndexedSong) {
        player.move(from: IndexSet(integer: item.index), to: playNextDestination)
    }
}

struct QueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showingHistory = false

    var body: some View {
        NavigationStack {
            QueuePane(onShowHistory: { showingHistory = true })
                .navigationTitle("Queue")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: $showingHistory) {
                    QueueHistorySheet()
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct CrossfadeSheet: View {
    @EnvironmentObject private var player: Player

    private var autoMixOn: Bool {
        player.transitionProfile.automatic && !player.transitionProfile.crossfades
    }

    private var durationBinding: Binding<Double> {
        Binding(
            get: { player.crossfadeDuration },
            set: { player.setCrossfadeDuration($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Crossfade")
                    .font(.headline)
                Spacer()
                Text(player.crossfadeDuration > 0 ? String(format: "%.1f s", player.crossfadeDuration) : String(localized: "Off"))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Toggle("Crossfade songs into each other", isOn: Binding(
                get: { player.crossfadeDuration > 0 },
                set: { player.setCrossfadeDuration($0 ? player.lastCrossfadeDuration : 0) }
            ))
            .tint(AppTheme.accent)
            .disabled(autoMixOn)

            if player.crossfadeDuration > 0 {
                Slider(value: durationBinding, in: TransitionProfile.durationRange, step: 0.5) {
                    Text("Crossfade duration")
                }
                .tint(AppTheme.accent)
                .accessibilityValue(Text(String(format: "%.1f s", player.crossfadeDuration)))

                Picker("Fade curve", selection: $player.crossfadeCurve) {
                    ForEach(CrossfadeCurve.allCases) { curve in
                        Text(curve.title).tag(curve)
                    }
                }
            }

            Text(autoMixOn
                ? "AutoMix is on — turn it off to use Crossfade. They can't run at the same time."
                : "Crossfade and AutoMix can't run at the same time — turning one on switches the other off.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: 440)
        .presentationDetents([.height(player.crossfadeDuration > 0 ? 290 : 210)])
        .presentationDragIndicator(.visible)
    }
}

struct QueueHistorySheet: View {
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss

    private var groupedHistory: [(song: Song, count: Int)] {
        var groups: [(song: Song, count: Int)] = []
        for song in player.queueHistory {
            if groups.last?.song.videoId == song.videoId {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((song, 1))
            }
        }
        return groups
    }

    var body: some View {
        NavigationStack {
            Group {
                if player.queueHistory.isEmpty {
                    ContentUnavailableView(
                        "No queue history yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Tracks you play during this session will appear here.")
                    )
                } else {
                    List {
                        ForEach(Array(groupedHistory.enumerated()), id: \.offset) { _, group in
                            SongRow(song: group.song, trailingText: group.count > 1 ? "×\(group.count)" : nil) {
                                player.play([group.song], source: .named(String(localized: "History"), icon: "clock"))
                                dismiss()
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Queue History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct TrackDiagnosticsSheet: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    let song: Song?
    let artworkTint: Color

    var body: some View {
        NavigationStack {
            List {
                if let song {
                    Section("Track") {
                        LabeledContent("Title", value: song.title)
                        LabeledContent("Artist", value: song.artist)
                        if let album = song.albumName, !album.isEmpty {
                            LabeledContent("Album", value: album)
                        }
                        if let genre = song.genre, !genre.isEmpty {
                            LabeledContent("Genre", value: genre)
                        }
                        if let year = song.releaseYear {
                            LabeledContent("Year", value: String(year))
                        }
                        if player.duration > 0 {
                            LabeledContent("Duration", value: formatTime(player.duration))
                        } else if let duration = song.durationText, !duration.isEmpty {
                            LabeledContent("Duration", value: duration)
                        }
                        LabeledContent("Source", value: sourceDescription(for: song))
                    }
                }

                Section {
                    let d = player.diagnostics
                    LabeledContent("Codec", value: d.codec?.isEmpty == false ? d.codec! : String(localized: "Not reported"))
                    LabeledContent("Bitrate", value: d.bitrateKbps.map { String(localized: "\($0) kbps") } ?? String(localized: "Not reported"))
                    LabeledContent("Delivery", value: deliveryDescription(d))
                    LabeledContent("Output Route", value: d.outputRoute)
                    LabeledContent("Effects", value: player.effectsAreProcessing ? String(localized: "Processing") : String(localized: "Not processing"))
                    LabeledContent("Equalizer", value: player.isEqualizerActive ? String(localized: "Active") : String(localized: "Bypassed"))
                    LabeledContent("Crossfade", value: player.crossfadeDuration > 0 ? String(localized: "\(String(format: "%.1f", player.crossfadeDuration)) s") : String(localized: "Off"))
                    LabeledContent("Loudness Normalization", value: player.loudnessNormalization ? String(localized: "On") : String(localized: "Off"))
                    if let loudness = d.loudnessDb {
                        LabeledContent("Track Loudness", value: String(format: "%+.1f dB", loudness))
                    }
                    if let gain = d.replayGainDb {
                        LabeledContent(d.replayGainSource ?? "ReplayGain", value: String(format: "%+.2f dB", gain))
                    }
                    if let gain = d.normalizationGainDb {
                        LabeledContent("Volume Adjustment", value: String(format: "%+.1f dB", gain))
                    }
                    if d.isGaplessQueued {
                        LabeledContent("Next Track", value: String(localized: "Queued gapless"))
                    }
                    LabeledContent("Mono Audio", value: player.monoAudio && player.effectsAreProcessing ? String(localized: "On") : String(localized: "Off"))
                } header: {
                    Text("Audio Pipeline")
                } footer: {
                    Text("Values are reported by the playback pipeline for the current stream. Streams are lossy-compressed; values that aren't reported are shown as such.")
                }
            }
            .navigationTitle("Track & Audio Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(artworkTint)
        .presentationDetents([.medium, .large])
    }

    private func sourceDescription(for song: Song) -> String {
        if song.isLocalTrack { return String(localized: "Imported File") }
        if library.isDownloaded(song) { return String(localized: "Offline Download") }
        return String(localized: "YouTube Music Stream")
    }

    private func deliveryDescription(_ d: AudioDiagnostics) -> String {
        if d.isOffline { return String(localized: "Local file") }
        return d.isHLS ? String(localized: "Adaptive stream (HLS)") : String(localized: "Progressive stream")
    }
}

struct AirPlayButton: UIViewRepresentable {
    var activeTint: UIColor = AppTheme.currentPreset.uiColor
    var glyphTint: UIColor = .label

    func makeUIView(context: Context) -> AVRoutePickerViewWrapper {
        let view = AVRoutePickerViewWrapper()
        view.setActiveTint(activeTint)
        view.setGlyphTint(glyphTint)
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerViewWrapper, context: Context) {
        uiView.setActiveTint(activeTint)
        uiView.setGlyphTint(glyphTint)
    }
}

final class AVRoutePickerViewWrapper: UIView {
    private let picker = AVRoutePickerView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        picker.tintColor = .label
        picker.prioritizesVideoDevices = false
        addSubview(picker)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setActiveTint(_ color: UIColor) {
        picker.activeTintColor = color
    }

    func setGlyphTint(_ color: UIColor) {
        picker.tintColor = color
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picker.frame = bounds
    }
}

struct VolumeBar: View {
    var tint: Color

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: "speaker.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.tertiaryText)
                .accessibilityHidden(true)
            SystemVolumeSlider(tint: UIColor(tint))
                .frame(height: 30)
                .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.tertiaryText)
                .accessibilityHidden(true)
        }
    }
}

struct SystemVolumeSlider: UIViewRepresentable {
    var tint: UIColor

    func makeUIView(context: Context) -> SystemVolumeContainer {
        SystemVolumeContainer()
    }

    func updateUIView(_ uiView: SystemVolumeContainer, context: Context) {
        uiView.apply(tint: tint)
    }
}

final class SystemVolumeContainer: UIView {
    private let volumeView = MPVolumeView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(volumeView)
    }

    required init?(coder: NSCoder) { nil }

    func apply(tint: UIColor) {
        volumeView.tintColor = tint
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        volumeView.frame = bounds
    }
}

struct PlayerRouteCoverItem: Identifiable {
    let route: Route
    var id: String { String(describing: route) }
}

struct PlayerRouteCover: View {
    let route: Route
    let onBack: () -> Void

    var body: some View {
        RoutedStack {
            Group {
                switch route {
                case let .collection(id, title): SongAlbumView(browseId: id, initialTitle: title)
                case let .artist(id): ArtistView(browseId: id, suppressesCustomBackButton: true)
                case let .playlist(id): LocalPlaylistView(id: id)
                case .radio: RadioBrowseView()
                case let .radioStation(station): RadioNowPlayingView(station: station)
                case let .concerts(artistName, artistId): ConcertsView(artistName: artistName, artistId: artistId)
                case let .artistSongs(name, browseId, artistBrowseId): ArtistSongsView(name: name, browseId: browseId, artistBrowseId: artistBrowseId)
                case let .shelf(browseId, title): CollectionShelfView(browseId: browseId, initialTitle: title)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.selection()
                        onBack()
                    } label: {
                        Label("Back", systemImage: "chevron.backward")
                    }
                    .accessibilityIdentifier("player-route-back")
                }
            }
        }
    }
}

struct PlayerSongLinksSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var artistCredits = ArtistCreditsObserver.shared
    @State private var resolvingArtist: String?
    @State private var unresolvedArtists: Set<String> = []
    @State private var resolvingRelease = false
    @State private var releaseUnavailable = false
    let song: Song
    let open: (Route) -> Void

    private var artists: [SongArtistCredit] { song.creditedArtists }

    private func openArtist(_ credit: SongArtistCredit) {
        if let browseId = credit.browseId {
            open(.artist(browseId: browseId))
            return
        }
        guard resolvingArtist == nil else { return }
        resolvingArtist = credit.id
        Task {
            let browseId = await SearchKit.shared.artistBrowseID(named: credit.name)
            resolvingArtist = nil
            if let browseId {
                open(.artist(browseId: browseId))
            } else {
                unresolvedArtists.insert(credit.id)
            }
        }
    }

    /// Opens the release the track belongs to (album, single or EP). The
    /// catalog identifier is used directly when present; otherwise the
    /// track's watch-next byline resolves the real release — never a text
    /// search, so remasters/compilations are not confused with the original.
    private func openRelease() {
        if let albumId = song.albumId {
            open(.collection(browseId: albumId, title: song.albumName))
            return
        }
        guard !resolvingRelease else { return }
        resolvingRelease = true
        Task {
            let release = await Innertube.shared.releaseBrowse(for: song.videoId)
            resolvingRelease = false
            if let release {
                open(.collection(browseId: release.browseId, title: release.title ?? song.albumName))
            } else {
                releaseUnavailable = true
            }
        }
    }

    private var isSingle: Bool {
        guard let album = song.albumName else { return false }
        return FuzzyMatcher.normalize(album) == FuzzyMatcher.normalize(song.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                Artwork(url: song.thumbnailUrl)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    SubtitleLine(text: song.artistLine, explicit: song.isExplicit == true, font: .subheadline)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, AppSpacing.xs)
            .accessibilityElement(children: .combine)

            if FeatureFlags.isEnabled(FeatureFlags.playerSongNavigation) {
                row(
                    title: String(localized: "Song"),
                    detail: releaseUnavailable
                        ? String(localized: "No release found")
                        : (song.albumName ?? String(localized: "Open the track's release")),
                    systemImage: isSingle ? "opticaldisc" : "square.stack",
                    identifier: "song-links-release",
                    isBusy: resolvingRelease
                ) {
                    openRelease()
                }
                .disabled(releaseUnavailable)
            }
            ForEach(artists) { credit in
                let missing = unresolvedArtists.contains(credit.id)
                row(
                    title: artists.count > 1 ? credit.name : String(localized: "Go to Artist"),
                    detail: missing
                        ? String(localized: "No artist page found")
                        : (artists.count > 1 ? String(localized: "Go to Artist") : credit.name),
                    systemImage: "person.crop.circle",
                    identifier: "song-links-artist",
                    isBusy: resolvingArtist == credit.id
                ) {
                    openArtist(credit)
                }
                .disabled(missing)
            }
        }
        .padding(AppSpacing.lg)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(min(520, 126 + 64 * CGFloat(artists.count + (FeatureFlags.isEnabled(FeatureFlags.playerSongNavigation) ? 1 : 0))))])
        .presentationDragIndicator(.visible)
        .onAppear { ArtistCreditsObserver.request(song, prioritized: true) }
    }

    private func row(
        title: String, detail: String?, systemImage: String, identifier: String, isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(AppTheme.textAccent)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if isBusy {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

struct PlayerRouteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let route: Route

    var body: some View {
        RoutedStack {
            Group {
                switch route {
                case let .collection(id, title): SongAlbumView(browseId: id, initialTitle: title)
                case let .artist(id): ArtistView(browseId: id, suppressesCustomBackButton: true)
                case let .playlist(id): LocalPlaylistView(id: id)
                case .radio: RadioBrowseView()
                case let .radioStation(station): RadioNowPlayingView(station: station)
                case let .concerts(artistName, artistId): ConcertsView(artistName: artistName, artistId: artistId)
                case let .artistSongs(name, browseId, artistBrowseId): ArtistSongsView(name: name, browseId: browseId, artistBrowseId: artistBrowseId)
                case let .shelf(browseId, title): CollectionShelfView(browseId: browseId, initialTitle: title)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct PlaybackSourceButton: View {
    let source: PlaybackSource
    let onDismissPlayer: () -> Void

    @Environment(\.openRoute) private var openRoute
    @Environment(\.openLibraryDestination) private var openLibraryDestination

    var body: some View {
        Button {
            Haptics.selection()
            onDismissPlayer()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                switch source {
                case .route(_, _, let route):
                    openRoute?(route)
                case .library(_, _, let destination):
                    openLibraryDestination?(destination)
                case .dj, .label:
                    break
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image.symbol(source.icon)
                    .font(.caption.weight(.semibold))
                Text(source.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .liquidGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Playing from \(source.title)")
        .accessibilityHint("Opens \(source.title)")
    }
}

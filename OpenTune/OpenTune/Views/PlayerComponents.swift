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

    var body: some View {
        Button {
            Haptics.selection()
            if isLiked, let onAddToPlaylist {
                onAddToPlaylist()
            } else {
                library.toggleLike(song)
            }
        } label: {
            Image(systemName: "checkmark")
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
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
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
    @EnvironmentObject private var library: Library
    @ObservedObject private var djSession = DJSession.shared
    @ObservedObject private var smartShuffle = SmartShuffleController.shared

    var onShowHistory: (() -> Void)?

    @State private var editMode: EditMode = .inactive
    @State private var showingSavePlaylist = false
    @State private var playlistName = ""
    @State private var entered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var indexedUpNext: [IndexedSong] {
        Array(player.upNext).indexed
    }

    private var manuallyQueued: [IndexedSong] {
        indexedUpNext.filter { player.isManuallyQueued($0.song) }
    }

    private var autoplayUpcoming: [IndexedSong] {
        indexedUpNext.filter { !player.isManuallyQueued($0.song) }
    }

    private var playNextDestination: Int {
        (manuallyQueued.map(\.index).max() ?? -1) + 1
    }

    private func badge(for song: Song) -> QueueRowBadge? {
        guard !player.isManuallyQueued(song) else { return nil }
        if djSession.isSessionPick(song) { return .dj }
        if smartShuffle.recommendationIds.contains(song.videoId) { return .recommended }
        return nil
    }

    var body: some View {
        let manuallyQueued = self.manuallyQueued
        let autoplayUpcoming = self.autoplayUpcoming
        VStack(spacing: AppSpacing.xs) {
            queueHeader
                .opacity(entered ? 1 : 0)
                .offset(y: entered ? 0 : -12)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.85), value: entered)

            List {
                Section {
                    playbackControls
                        .queueEntrance(entered, index: 0, reduceMotion: reduceMotion)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                        .listRowSeparator(.hidden)
                }

                if let current = player.current {
                    Section {
                        NowPlayingQueueRow(song: current, badge: badge(for: current))
                            .queueEntrance(entered, index: 1, reduceMotion: reduceMotion)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                            .listRowSeparatorTint(AppTheme.separator.opacity(0.45))
                    } header: {
                        Label("Now Playing", systemImage: "waveform")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .textCase(nil)
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                    }
                }

                if !manuallyQueued.isEmpty {
                    Section {
                        ForEach(manuallyQueued) { item in
                            QueueRow(
                                song: item.song,
                                badge: badge(for: item.song),
                                onTap: {
                                    Haptics.selection()
                                    player.jump(to: player.index + 1 + item.index)
                                },
                                onRemove: {
                                    Haptics.impact(.light)
                                    player.remove(at: IndexSet(integer: item.index))
                                }
                            )
                            .queueEntrance(entered, index: item.index + 2, reduceMotion: reduceMotion)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                            .listRowSeparatorTint(AppTheme.separator.opacity(0.45))
                        }
                        .onDelete { localOffsets in
                            let mapped = IndexSet(localOffsets.compactMap {
                                manuallyQueued.indices.contains($0) ? manuallyQueued[$0].index : nil
                            })
                            Haptics.impact(.light)
                            player.remove(at: mapped)
                        }
                        .onMove { localSource, localDestination in
                            move(within: manuallyQueued, from: localSource, to: localDestination)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Label("Play Next", systemImage: "text.insert")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textAccent)
                            Spacer()
                            Text("\(manuallyQueued.count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.subtle)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AppTheme.primaryText.opacity(0.08), in: Capsule())
                        }
                        .textCase(nil)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                    }
                }

                if player.current != nil || !manuallyQueued.isEmpty || !autoplayUpcoming.isEmpty {
                    Section {
                        if autoplayUpcoming.isEmpty {
                            Text(player.autoplay ? "Autoplay will keep the music going." : "Nothing up next.")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.tertiaryText)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        } else {
                            ForEach(autoplayUpcoming) { item in
                                QueueRow(
                                    song: item.song,
                                    badge: badge(for: item.song),
                                    onTap: {
                                        Haptics.selection()
                                        player.jump(to: player.index + 1 + item.index)
                                    },
                                    onRemove: {
                                        Haptics.impact(.light)
                                        player.remove(at: IndexSet(integer: item.index))
                                    },
                                    onMoveToPlayNext: item.index == playNextDestination ? nil : { moveToPlayNext(item) }
                                )
                                .queueEntrance(entered, index: item.index + 2, reduceMotion: reduceMotion)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                                .listRowSeparatorTint(AppTheme.separator.opacity(0.45))
                            }
                            .onDelete { localOffsets in
                                let mapped = IndexSet(localOffsets.compactMap {
                                    autoplayUpcoming.indices.contains($0) ? autoplayUpcoming[$0].index : nil
                                })
                                Haptics.impact(.light)
                                player.remove(at: mapped)
                            }
                            .onMove { localSource, localDestination in
                                move(within: autoplayUpcoming, from: localSource, to: localDestination)
                            }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            Text("Up Next")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.subtle)
                            Spacer()
                            HStack(spacing: 6) {
                                Text("Autoplay")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.tertiaryText)
                                    .accessibilityHidden(true)
                                Toggle("Autoplay", isOn: Binding(get: { player.autoplay }, set: { player.autoplay = $0 }))
                                    .labelsHidden()
                                    .controlSize(.mini)
                                    .accessibilityLabel("Autoplay")
                                    .tint(AppTheme.accent)
                            }
                        }
                        .textCase(nil)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                    }
                } else {
                    Section {
                        ContentUnavailableView(
                            "Queue is Empty",
                            systemImage: "music.note.list",
                            description: Text("Songs you add to Up Next will appear here.")
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .animation(.default, value: indexedUpNext.map(\.id))
            .environment(\.editMode, $editMode)
        }
        .onAppear { entered = true }
        .alert("Save Queue as Playlist", isPresented: $showingSavePlaylist) {
            TextField("Playlist name", text: $playlistName)
            Button("Save") {
                saveQueueAsPlaylist()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current song and all upcoming tracks to a new playlist.")
        }
    }

    private var sleepIsOn: Bool { player.sleepAt != nil || player.sleepAtSongEnd }

    private var repeatTitle: String {
        switch player.repeatMode {
        case .all: return String(localized: "All")
        case .one: return String(localized: "One")
        case .off: return String(localized: "Repeat")
        }
    }

    private var sleepTitle: String {
        if player.sleepAtSongEnd { return String(localized: "End of Song") }
        if let at = player.sleepAt { return at.formatted(date: .omitted, time: .shortened) }
        return String(localized: "Timer")
    }

    private func controlPill(title: String, systemImage: String, active: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .foregroundStyle(active ? AppTheme.textAccent : AppTheme.primaryText)
            .liquidGlass(in: Capsule(), tint: active ? AppTheme.accent.opacity(0.3) : nil, interactive: true)
    }

    private var playbackControls: some View {
        HStack(spacing: AppSpacing.xs) {
            Button {
                Haptics.selection()
                ShuffleModePresenter.shared.activate(for: player)
            } label: {
                controlPill(
                    title: player.shuffled ? player.shuffleMode.title : String(localized: "Shuffle"),
                    systemImage: "shuffle",
                    active: player.shuffled
                )
            }
            .buttonStyle(PlayerPressButtonStyle(scale: 0.96))
            .accessibilityIdentifier("queue-shuffle")

            Button {
                Haptics.selection()
                player.repeatMode = player.repeatMode.next
            } label: {
                controlPill(
                    title: repeatTitle,
                    systemImage: player.repeatMode == .one ? "repeat.1" : "repeat",
                    active: player.repeatMode != .off
                )
            }
            .buttonStyle(PlayerPressButtonStyle(scale: 0.96))
            .accessibilityIdentifier("queue-repeat")

            Menu {
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    Button(String(localized: "\(minutes) minutes")) {
                        Haptics.selection()
                        player.sleep(inMinutes: minutes)
                    }
                }
                Button("End of Song") {
                    Haptics.selection()
                    player.sleepAtEndOfSong()
                }
                if sleepIsOn {
                    Divider()
                    Button("Turn Off", role: .destructive) {
                        Haptics.selection()
                        player.sleep(inMinutes: nil)
                    }
                }
            } label: {
                controlPill(title: sleepTitle, systemImage: sleepIsOn ? "moon.zzz.fill" : "moon.zzz", active: sleepIsOn)
            }
            .accessibilityIdentifier("queue-sleep-timer")

            Menu {
                Picker("Speed", selection: Binding(get: { player.speed }, set: { player.speed = $0 })) {
                    ForEach(PlaybackSpeed.options, id: \.self) { value in
                        Text(PlaybackSpeed.label(value)).tag(value)
                    }
                }
                Toggle("Keep the pitch", isOn: Binding(get: { player.keepPitch }, set: { player.keepPitch = $0 }))
            } label: {
                controlPill(title: PlaybackSpeed.label(player.speed), systemImage: "gauge.with.needle", active: player.speed != 1)
            }
            .accessibilityIdentifier("queue-speed")
        }
    }

    private var queueSubtitle: String {
        if player.current == nil, player.upNext.isEmpty { return String(localized: "Nothing queued") }
        if player.upNext.isEmpty { return String(localized: "Autoplay keeps it going") }
        return String(localized: "\(player.upNext.count) up next")
    }

    private var queueHeader: some View {
        HStack(spacing: AppSpacing.sm) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Queue")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                Text(queueSubtitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.subtle)
                    .contentTransition(.numericText())
                    .animation(.default, value: player.upNext.count)
            }

            Spacer(minLength: 8)

            if player.canUndoQueue {
                Button {
                    Haptics.impact(.light)
                    player.undoQueueChange()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .liquidGlass(in: Circle(), tint: AppTheme.accent.opacity(0.25), interactive: true)
                .buttonStyle(PlayerPressButtonStyle(scale: 0.92))
                .accessibilityLabel("Undo queue change")
            }

            Button {
                Haptics.selection()
                withAnimation { editMode = editMode == .active ? .inactive : .active }
            } label: {
                Text(editMode == .active ? "Done" : "Edit")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editMode == .active ? AppTheme.textAccent : AppTheme.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Capsule())
            }
            .liquidGlass(in: Capsule(), tint: editMode == .active ? AppTheme.accent.opacity(0.3) : nil, interactive: true)
            .buttonStyle(PlayerPressButtonStyle(scale: 0.94))
            .accessibilityLabel(editMode == .active ? "Done editing queue" : "Edit queue")

            Menu {
                Button {
                    Haptics.selection()
                    onShowHistory?()
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }

                if player.current != nil || !player.upNext.isEmpty {
                    Button {
                        playlistName = player.current.map { "\($0.title) Mix" } ?? "Saved Queue"
                        showingSavePlaylist = true
                    } label: {
                        Label("Save Queue as Playlist", systemImage: "text.badge.plus")
                    }
                }

                if !player.upNext.isEmpty {
                    Button(role: .destructive) {
                        Haptics.impact(.medium)
                        player.clearUpcoming()
                    } label: {
                        Label("Clear Queue", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .liquidGlass(in: Circle(), interactive: true)
            .accessibilityLabel("Queue options")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 2)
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
        Haptics.selection()
        player.move(from: IndexSet(integer: item.index), to: playNextDestination)
    }

    private func saveQueueAsPlaylist() {
        let trimmed = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Saved Queue" : trimmed
        var tracks: [Song] = []
        if let current = player.current { tracks.append(current) }
        tracks.append(contentsOf: player.upNext)
        guard !tracks.isEmpty else { return }
        library.createPlaylist(name, songs: tracks)
        Haptics.notification(.success)
    }
}

struct QueueSheet: View {
    @State private var showingHistory = false

    var body: some View {
        QueuePane(onShowHistory: { showingHistory = true })
            .sheet(isPresented: $showingHistory) {
                QueueHistorySheet()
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

private extension View {
    func queueEntrance(_ entered: Bool, index: Int, reduceMotion: Bool) -> some View {
        self
            .opacity(entered ? 1 : 0)
            .offset(y: entered ? 0 : 16)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : .spring(response: 0.55, dampingFraction: 0.86).delay(min(0.4, Double(index) * 0.035)),
                value: entered
            )
    }
}

private enum QueueRowBadge {
    case dj
    case recommended

    var title: String {
        switch self {
        case .dj: "DJ"
        case .recommended: "Recommended"
        }
    }

    var systemImage: String {
        switch self {
        case .dj: "waveform"
        case .recommended: "sparkles"
        }
    }
}

private struct QueueBadgeLabel: View {
    let badge: QueueRowBadge

    var body: some View {
        Label(badge.title, systemImage: badge.systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.textAccent)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(AppTheme.accent.opacity(0.14), in: Capsule())
            .accessibilityHidden(true)
    }
}

private struct QueueTrackContent: View {
    @EnvironmentObject private var status: NowPlayingStatus

    let song: Song
    let badge: QueueRowBadge?
    var isNowPlaying = false

    private var subtitleText: String {
        [song.artistLine, song.durationText].compactMap { $0 }.joined(separator: " • ")
    }

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            ZStack {
                Artwork(url: song.thumbnailUrl)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(AppTheme.primaryText.opacity(0.10), lineWidth: 0.5)
                    )
                if isNowPlaying {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.black.opacity(0.5))
                        .frame(width: 44, height: 44)
                    NowPlayingBars(playing: status.isPlaying)
                }
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isNowPlaying ? AppTheme.textAccent : AppTheme.primaryText)
                    .lineLimit(1)
                SubtitleLine(text: subtitleText, explicit: song.isExplicit == true, font: .caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            if let badge {
                QueueBadgeLabel(badge: badge)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(AppTheme.card.opacity(isNowPlaying ? 0.97 : 0.84))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            isNowPlaying ? AppTheme.accent.opacity(0.34) : AppTheme.primaryText.opacity(0.055),
                            lineWidth: isNowPlaying ? 1 : 0.5
                        )
                }
        }
    }
}

private struct QueueRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let song: Song
    let badge: QueueRowBadge?
    let onTap: () -> Void
    let onRemove: () -> Void
    var onMoveToPlayNext: (() -> Void)? = nil

    var body: some View {
        let motionSafe = reduceMotion
        return Button(action: onTap) {
            QueueTrackContent(song: song, badge: badge)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onTap) {
                Label("Play Now", systemImage: "play.fill")
            }
            if let onMoveToPlayNext {
                Button(action: onMoveToPlayNext) {
                    Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            }
            Button(role: .destructive, action: onRemove) {
                Label("Remove from Queue", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if let onMoveToPlayNext {
                Button(action: onMoveToPlayNext) {
                    Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .tint(AppTheme.accent)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .scrollTransition(.interactive.threshold(.centered)) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.65)
                .scaleEffect(motionSafe || phase.isIdentity ? 1 : 0.96)
                .offset(y: motionSafe ? 0 : 8 * phase.value)
        }
    }

    private var accessibilityLabel: String {
        var label = "\(song.title) by \(song.artist)"
        if let badge {
            label += ", \(badge.title)"
        }
        return label
    }
}

private struct NowPlayingQueueRow: View {
    let song: Song
    let badge: QueueRowBadge?

    var body: some View {
        QueueTrackContent(song: song, badge: badge, isNowPlaying: true)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Now Playing: \(song.title) by \(song.artist)")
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
                case let .collection(id, title): CollectionView(browseId: id, initialTitle: title)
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
                case let .collection(id, title): CollectionView(browseId: id, initialTitle: title)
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

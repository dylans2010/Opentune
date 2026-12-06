import AppKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialSharedPlaylistsView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer

    @State private var sessionName = ""
    @State private var visibility: SharedPlaylistVisibility = .friendsOnly
    @State private var playbackMode: SessionPlaybackMode = .collaborative
    @State private var syncMode: SharedPlaylistSyncMode = .individualDevices
    @State private var requireHostApproval = false
    @State private var joinCodeInput = ""

    @State private var showTrackPicker = false
    @State private var showQRPopover = false
    @State private var showSavePlaylistAlert = false
    @State private var savePlaylistTitle = ""
    @State private var isWorking = false

    private let reactionEmojis = ["🔥", "❤️", "🎵", "👏", "🤩", "🙌"]

    private var liveState: SharedPlaylistLiveState { socialCenter.sharedPlaylistState }
    private var sharedService: SharedPlaylistService { socialCenter.ecosystem.sharedPlaylistService }
    private var sharePlayService: SharePlayService { socialCenter.ecosystem.sharePlayService }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                MacSocialHeader(
                    title: "Shared Playlists",
                    subtitle: "Listen in real-time sync with friends, build a shared queue, vote to skip, and react live."
                ) {
                    if let session = liveState.session {
                        HStack(spacing: MacSpacing.xs) {
                            Button {
                                showQRPopover = true
                            } label: {
                                Label("QR & Link", systemImage: "qrcode")
                            }
                            .buttonStyle(MacGlassButtonStyle())
                            .popover(isPresented: $showQRPopover) {
                                let shareURL = QRCodeGenerator.sharedPlaylistURL(
                                    sessionId: session.id,
                                    joinCode: session.joinCode
                                )
                                MacSocialQRCodeView(
                                    cgImage: QRCodeGenerator.generateForSharedPlaylist(
                                        sessionId: session.id,
                                        joinCode: session.joinCode
                                    ),
                                    caption: "Join Code: \(session.joinCode)",
                                    shareURL: shareURL
                                )
                            }

                            Button {
                                Task {
                                    await socialCenter.quickStartSharePlay(
                                        title: session.title,
                                        initialTrack: session.playbackState.currentTrack
                                    )
                                }
                            } label: {
                                Label(sharePlayService.isSharePlayActive ? "SharePlay Live" : "SharePlay", systemImage: "shareplay")
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: sharePlayService.isSharePlayActive))
                        }
                    }
                }

                if let session = liveState.session {
                    activeSessionView(session)
                } else {
                    createAndJoinView
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .onAppear { handlePendingDeepLinkIfNeeded() }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in handlePendingDeepLinkIfNeeded() }
        .sheet(isPresented: $showTrackPicker) {
            MacSocialTrackPickerSheet(title: "Add to Shared Playlist Queue") { track in
                Task {
                    do {
                        _ = try await sharedService.addSong(track)
                    } catch {
                        socialCenter.presentError(error)
                    }
                }
            }
        }
        .alert("Save Shared Queue as Local Playlist", isPresented: $showSavePlaylistAlert) {
            TextField("Playlist Title", text: $savePlaylistTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                Task {
                    do {
                        _ = try await sharedService.saveQueueAsLocalPlaylist(
                            title: savePlaylistTitle.isEmpty ? nil : savePlaylistTitle
                        )
                        socialCenter.showStatusBanner("Saved Shared Playlist queue to your library")
                    } catch {
                        socialCenter.presentError(error)
                    }
                }
            }
        }
    }

    // MARK: - Create & Join

    private var createAndJoinView: some View {
        VStack(alignment: .leading, spacing: MacSpacing.lg) {
            HStack(alignment: .top, spacing: MacSpacing.lg) {
                // Start a Session
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Start a Shared Playlist")
                        .font(MacType.sectionHeading)

                    TextField("Session Title (e.g. Friday Mix)", text: $sessionName)
                        .textFieldStyle(.roundedBorder)

                    Picker("Visibility", selection: $visibility) {
                        Text("Invite Only").tag(SharedPlaylistVisibility.inviteOnly)
                        Text("Friends Only").tag(SharedPlaylistVisibility.friendsOnly)
                        Text("Link Only").tag(SharedPlaylistVisibility.linkOnly)
                    }

                    Picker("Control Mode", selection: $playbackMode) {
                        Text("Collaborative").tag(SessionPlaybackMode.collaborative)
                        Text("Host Controlled").tag(SessionPlaybackMode.hostControlled)
                        Text("Democratic").tag(SessionPlaybackMode.democratic)
                    }

                    Picker("Audio Sync", selection: $syncMode) {
                        Text("Individual Devices").tag(SharedPlaylistSyncMode.individualDevices)
                        Text("Shared Speaker").tag(SharedPlaylistSyncMode.sharedSpeaker)
                    }

                    Toggle("Require Host Approval to Join", isOn: $requireHostApproval)

                    HStack(spacing: MacSpacing.xs) {
                        Button("Start Session") {
                            Task { await createSession() }
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))
                        .disabled(isWorking)

                        Button {
                            Task {
                                let title = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
                                await socialCenter.quickStartSharePlay(
                                    title: title.isEmpty ? "OpenTune SharePlay" : title,
                                    initialTrack: player.current?.asSocialTrackRef
                                )
                            }
                        } label: {
                            Label("Start SharePlay", systemImage: "shareplay")
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                    .padding(.top, MacSpacing.xs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md)

                // Join a Session
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Join by Code")
                        .font(MacType.sectionHeading)

                    Text("Enter a 6-character join code or session ID shared by a friend.")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)

                    TextField("Join Code (e.g. AB12CD)", text: $joinCodeInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { await joinSessionByCode() }
                        }

                    Button("Join Shared Playlist") {
                        Task { await joinSessionByCode() }
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))
                    .disabled(joinCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
                }
                .frame(maxWidth: 320, alignment: .leading)
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md)
            }

            if !socialCenter.recentSharedSessions.isEmpty {
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Recent Sessions")
                        .font(MacType.sectionHeading)

                    ForEach(socialCenter.recentSharedSessions) { recent in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(recent.title)
                                    .font(MacType.songTitle)
                                Text("Code \(recent.joinCode) · \(recent.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                            }
                            Spacer()
                            if recent.isActive {
                                Button("Rejoin") {
                                    Task { await joinSession(sessionId: recent.id) }
                                }
                                .buttonStyle(MacGlassButtonStyle())
                            }
                        }
                        .padding(MacSpacing.sm)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                    }
                }
            }
        }
    }

    // MARK: - Active Session

    private func activeSessionView(_ session: SharedPlaylistSession) -> some View {
        let isHost = liveState.myRole == .host
        let isHostOrCoHost = liveState.myRole == .host || liveState.myRole == .coHost

        return VStack(alignment: .leading, spacing: MacSpacing.lg) {
            // Session Control Card
            VStack(alignment: .leading, spacing: MacSpacing.md) {
                HStack(spacing: MacSpacing.md) {
                    MacArtworkImage(
                        url: session.playbackState.currentTrack?.artworkURL?.absoluteString,
                        size: 64,
                        cornerRadius: MacRadius.md
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: MacSpacing.xs) {
                            Text(session.title)
                                .font(MacType.sectionHeading)
                            Text("Code: \(session.joinCode)")
                                .font(.caption.monospaced().weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(MacTheme.elevatedSurface, in: Capsule())
                                .textSelection(.enabled)
                        }

                        if let track = session.playbackState.currentTrack {
                            Text("\(track.title) — \(track.artist)")
                                .font(.subheadline)
                                .foregroundStyle(MacTheme.textAccent)
                        } else {
                            Text("Add songs to start synchronized playback")
                                .font(.subheadline)
                                .foregroundStyle(MacTheme.subtle)
                        }
                    }

                    Spacer()

                    HStack(spacing: MacSpacing.xs) {
                        Button {
                            Task {
                                do {
                                    if session.playbackState.isPlaying {
                                        try await sharedService.pause()
                                    } else {
                                        try await sharedService.resume()
                                    }
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        } label: {
                            Image(systemName: session.playbackState.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))

                        Button {
                            Task {
                                do {
                                    try await sharedService.skipToNext()
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        } label: {
                            Image(systemName: "forward.fill")
                        }
                        .buttonStyle(MacGlassButtonStyle())
                        .help("Skip Track")

                        Button {
                            Task {
                                do {
                                    let skipped = try await sharedService.castSkipVote()
                                    socialCenter.showStatusBanner(skipped ? "Vote threshold reached — skipping track" : "Skip vote recorded")
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        } label: {
                            Label("Vote Skip (\(liveState.votes.activeSkipVoterIds.count))", systemImage: "hand.raised")
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                }

                // Reactions & Actions Bar
                HStack(spacing: MacSpacing.sm) {
                    ForEach(reactionEmojis, id: \.self) { emoji in
                        Button(emoji) {
                            Task {
                                try? await sharedService.sendReaction(
                                    emoji: emoji,
                                    trackId: session.playbackState.currentTrack?.id
                                )
                            }
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }

                    Spacer()

                    Button {
                        Task { await fillWithGroupDJ() }
                    } label: {
                        Label("Group DJ Fill", systemImage: "sparkles")
                    }
                    .buttonStyle(MacGlassButtonStyle())

                    Button {
                        savePlaylistTitle = session.title
                        showSavePlaylistAlert = true
                    } label: {
                        Label("Save as Playlist", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(MacGlassButtonStyle())

                    Button("Leave") {
                        Task {
                            try? await sharedService.leaveSession()
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle())

                    if isHost {
                        Button("End Session", role: .destructive) {
                            Task {
                                do {
                                    try await sharedService.endSession()
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                }

                if !liveState.recentReactions.isEmpty {
                    HStack(spacing: MacSpacing.xs) {
                        Text("Live Reactions:")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                        ForEach(liveState.recentReactions.suffix(8)) { reaction in
                            Text(reaction.emoji)
                                .font(.callout)
                        }
                    }
                }
            }
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.md, tint: MacTheme.accent.opacity(0.10))

            HStack(alignment: .top, spacing: MacSpacing.lg) {
                // Shared Queue
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    HStack {
                        Text("Shared Queue (\(session.queue.count))")
                            .font(MacType.sectionHeading)
                        Spacer()
                        Button {
                            showTrackPicker = true
                        } label: {
                            Label("Add Song", systemImage: "plus")
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))
                    }

                    if session.queue.isEmpty {
                        ContentUnavailableView(
                            "Queue is Empty",
                            systemImage: "music.note.list",
                            description: Text("Add songs or use Group DJ Fill to populate the queue.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .macGlassCard(cornerRadius: MacRadius.md)
                    } else {
                        LazyVStack(spacing: MacSpacing.xs) {
                            ForEach(Array(session.queue.enumerated()), id: \.element.id) { idx, entry in
                                queueEntryRow(entry, index: idx, queue: session.queue)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                // Participants
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Participants (\(session.participants.count))")
                        .font(MacType.sectionHeading)

                    VStack(spacing: MacSpacing.xs) {
                        ForEach(session.participants) { participant in
                            HStack(spacing: MacSpacing.xs) {
                                MacSocialAvatarView(url: participant.avatarURL, name: participant.displayName, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(participant.displayName)
                                        .font(MacType.songTitle)
                                        .lineLimit(1)
                                    Text(participant.role.rawValue.capitalized)
                                        .font(.caption2)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                Circle()
                                    .fill(participant.isConnected ? MacTheme.success : MacTheme.subtle)
                                    .frame(width: 7, height: 7)
                            }
                            .padding(MacSpacing.xs)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                            .contextMenu {
                                if isHostOrCoHost && participant.userId != socialCenter.currentUser?.uid {
                                    if isHost && participant.role != .coHost {
                                        Button("Promote to Co-Host") {
                                            Task { try? await sharedService.promoteToCoHost(userId: participant.userId) }
                                        }
                                    }
                                    if isHost && participant.role == .coHost {
                                        Button("Demote Co-Host") {
                                            Task { try? await sharedService.demoteCoHost(userId: participant.userId) }
                                        }
                                    }
                                    if isHost {
                                        Button("Transfer Host Ownership") {
                                            Task { try? await sharedService.transferHostOwnership(to: participant.userId) }
                                        }
                                    }
                                    Divider()
                                    Button("Remove Participant", role: .destructive) {
                                        Task { try? await sharedService.removeParticipant(userId: participant.userId) }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(width: 240)
            }
        }
    }

    private func queueEntryRow(_ entry: SharedQueueEntry, index: Int, queue: [SharedQueueEntry]) -> some View {
        let voteScore = liveState.votes.score(for: entry.id)
        return HStack(spacing: MacSpacing.sm) {
            MacArtworkImage(url: entry.track.artworkURL?.absoluteString, size: 40, cornerRadius: MacRadius.xs)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.track.title)
                    .font(MacType.songTitle)
                    .lineLimit(1)
                Text(entry.track.artist)
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)
            }
            Spacer()

            HStack(spacing: 4) {
                Button {
                    Task { try? await sharedService.upvoteSong(entryId: entry.id) }
                } label: {
                    Image(systemName: "arrow.up.circle")
                }
                .buttonStyle(.plain)

                Text("\(voteScore)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 20)

                Button {
                    Task { try? await sharedService.downvoteSong(entryId: entry.id) }
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .buttonStyle(.plain)
            }

            if index > 0 {
                Button {
                    let beforeId = queue[index - 1].id
                    let afterId = index > 1 ? queue[index - 2].id : nil
                    Task {
                        try? await sharedService.reorderSong(
                            entryId: entry.id,
                            afterEntryId: afterId,
                            beforeEntryId: beforeId
                        )
                    }
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.plain)
                .help("Move Up")
            }

            Button {
                Task {
                    try? await sharedService.play(track: entry.track, entryId: entry.id)
                }
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.plain)
            .help("Play Now")

            Button(role: .destructive) {
                Task { try? await sharedService.removeSong(entryId: entry.id) }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(MacTheme.subtle)
            }
            .buttonStyle(.plain)
            .help("Remove from Queue")
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.sm)
    }

    // MARK: - Actions

    private func handlePendingDeepLinkIfNeeded() {
        if case .sharedSession(let sessionId, let code) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            Task {
                if let code, !code.isEmpty {
                    joinCodeInput = code
                    await joinSessionByCode()
                } else {
                    await joinSession(sessionId: sessionId)
                }
            }
        }
    }

    private func createSession() async {
        isWorking = true
        defer { isWorking = false }
        let title = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = SharedPlaylistSessionOptions(
            name: title.isEmpty ? "Shared Playlist" : title,
            visibility: visibility,
            playbackMode: playbackMode,
            syncMode: syncMode,
            requireHostApproval: requireHostApproval
        )
        do {
            _ = try await sharedService.createSession(
                options: options,
                initialTrack: player.current?.asSocialTrackRef,
                initialQueue: player.queue.prefix(10).map(\.asSocialTrackRef)
            )
            socialCenter.showStatusBanner("Shared Playlist started")
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func joinSessionByCode() async {
        let trimmed = joinCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await sharedService.joinSession(code: trimmed)
            joinCodeInput = ""
            socialCenter.showStatusBanner("Joined Shared Playlist")
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func joinSession(sessionId: String) async {
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await sharedService.joinSession(sessionId: sessionId)
            socialCenter.showStatusBanner("Joined Shared Playlist")
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func fillWithGroupDJ() async {
        do {
            let added = try await sharedService.fillQueueWithGroupDJ(limit: 8)
            socialCenter.showStatusBanner("Group DJ added \(added.count) tracks")
        } catch {
            socialCenter.presentError(error)
        }
    }
}

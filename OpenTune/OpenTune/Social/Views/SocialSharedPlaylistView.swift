import OpenSocialKit
import OpenTuneCore
import SwiftUI

// MARK: - Shared Playlists Directory & Launcher

struct SocialSharedPlaylistsView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var sessionName = ""
    @State private var visibility: SharedPlaylistVisibility = .friendsOnly
    @State private var playbackMode: SessionPlaybackMode = .collaborative
    @State private var syncMode: SharedPlaylistSyncMode = .individualDevices
    @State private var joinCodeInput = ""
    @State private var recentSessions: [SharedPlaylistSession] = []
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }

    var body: some View {
        Form {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            if let active = socialCenter.activeSharedSession {
                Section("Active Session") {
                    NavigationLink(value: SocialDestination.sharedPlaylistSession(id: active.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(active.title).font(.headline)
                            Text("Join Code: \(active.joinCode) · \(active.participants.filter(\.isConnected).count) listening")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textAccent)
                        }
                    }
                }
            }

            Section("Join by Code") {
                HStack {
                    TextField("6-character code", text: $joinCodeInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Button("Join") { joinByCode() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isBusy || joinCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("Start a Shared Playlist") {
                TextField("Session Name", text: $sessionName)

                Picker("Visibility", selection: $visibility) {
                    Text("Invite Only").tag(SharedPlaylistVisibility.inviteOnly)
                    Text("Friends Only").tag(SharedPlaylistVisibility.friendsOnly)
                    Text("Anyone with Link").tag(SharedPlaylistVisibility.linkOnly)
                }

                Picker("Playback Control", selection: $playbackMode) {
                    Text("Collaborative").tag(SessionPlaybackMode.collaborative)
                    Text("Host Controlled").tag(SessionPlaybackMode.hostControlled)
                    Text("Democratic Voting").tag(SessionPlaybackMode.democratic)
                }

                Picker("Audio Output", selection: $syncMode) {
                    Text("Individual Devices").tag(SharedPlaylistSyncMode.individualDevices)
                    Text("Shared Speaker").tag(SharedPlaylistSyncMode.sharedSpeaker)
                }

                Button {
                    createSession()
                } label: {
                    HStack {
                        Spacer()
                        if isBusy { ProgressView() }
                        else { Label("Start Shared Playlist", systemImage: "waveform.badge.plus").fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(isBusy)
            }

            Section("SharePlay") {
                if ecosystem.sharePlayService.isSharePlayActive {
                    Label("SharePlay Active (\(ecosystem.sharePlayService.activeParticipantIds.count) participants)", systemImage: "shareplay")
                        .foregroundStyle(AppTheme.textAccent)
                    Button("Leave SharePlay", role: .destructive) {
                        ecosystem.sharePlayService.leaveSession()
                    }
                } else {
                    Button {
                        startSharePlay()
                    } label: {
                        Label("Start SharePlay via FaceTime", systemImage: "shareplay")
                    }
                }
            }

            if !recentSessions.isEmpty {
                Section("Recent Sessions") {
                    ForEach(recentSessions) { session in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title).font(.body.weight(.medium))
                                Text("Code \(session.joinCode) · \(session.queue.count) tracks")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            if session.isActive {
                                Button("Rejoin") {
                                    joinBySessionId(session.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Shared Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            recentSessions = (try? await ecosystem.sharedPlaylistService.recentSessions()) ?? []
        }
    }

    private func createSession() {
        let trimmed = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "Shared Playlist" : trimmed
        let options = SharedPlaylistSessionOptions(
            name: title,
            visibility: visibility,
            playbackMode: playbackMode,
            syncMode: syncMode
        )
        let currentRef = player.current?.toSocialTrackRef()
        let upcomingRefs = Array(player.queue.dropFirst(min(player.index + 1, player.queue.count)).prefix(15)).map { $0.toSocialTrackRef() }

        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let created = try await ecosystem.sharedPlaylistService.createSession(
                    options: options,
                    initialTrack: currentRef,
                    initialQueue: upcomingRefs
                )
                openSocial?(.sharedPlaylistSession(id: created.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func joinByCode() {
        let code = joinCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let joined = try await ecosystem.sharedPlaylistService.joinSession(code: code)
                openSocial?(.sharedPlaylistSession(id: joined.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func joinBySessionId(_ id: String) {
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let joined = try await ecosystem.sharedPlaylistService.joinSession(sessionId: id)
                openSocial?(.sharedPlaylistSession(id: joined.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func startSharePlay() {
        let activity = OpenTuneListeningActivity(
            title: player.current?.title ?? "OpenTune Listening Session",
            subtitle: player.current?.artist,
            initialTrack: player.current?.toSocialTrackRef()
        )
        Task {
            do {
                _ = try await ecosystem.sharePlayService.activate(activity: activity)
                statusMessage = "SharePlay activity activated."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

// MARK: - Live Shared Playlist Session View

struct SocialSharedPlaylistSessionView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.dismiss) private var dismiss

    let sessionId: String

    @State private var showingQRCode = false
    @State private var showingAddSongSearch = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var confirmEnd = false

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var liveState: SharedPlaylistLiveState { socialCenter.sharedPlaylistState }
    private var session: SharedPlaylistSession? { liveState.session }
    private var isHost: Bool { liveState.myRole == .host }
    private var isHostOrCoHost: Bool { liveState.myRole == .host || liveState.myRole == .coHost }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            if let session {
                nowPlayingSection(session)
                reactionsSection(session)
                queueSection(session)
                participantsSection(session)
                sessionControlsSection(session)
            } else {
                Section {
                    ContentUnavailableView {
                        Label("Connecting to Shared Playlist…", systemImage: "waveform")
                    } description: {
                        Text("Session ID: \(sessionId)")
                    } actions: {
                        Button("Join Session") {
                            Task {
                                do {
                                    _ = try await ecosystem.sharedPlaylistService.joinSession(sessionId: sessionId)
                                } catch {
                                    errorMessage = SocialErrorMessage.localized(error)
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle(session?.title ?? "Shared Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let session {
                    let url = QRCodeGenerator.sharedPlaylistURL(sessionId: session.id, joinCode: session.joinCode)
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button {
                        showingQRCode = true
                    } label: {
                        Image(systemName: "qrcode")
                    }
                    .accessibilityLabel("Show Join QR Code")
                }
            }
        }
        .task {
            if socialCenter.activeSharedSession?.id != sessionId {
                try? await ecosystem.sharedPlaylistService.joinSession(sessionId: sessionId)
            }
        }
        .sheet(isPresented: $showingQRCode) {
            if let session {
                let url = QRCodeGenerator.sharedPlaylistURL(sessionId: session.id, joinCode: session.joinCode)
                NavigationStack {
                    VStack(spacing: AppSpacing.md) {
                        SocialQRCodeView(url: url, size: 220)
                        Text("Join Code: \(session.joinCode)")
                            .font(.title2.monospaced().bold())
                        ShareLink(item: url) {
                            Label("Share Invite Link", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .navigationTitle("Invite to Shared Playlist")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showingQRCode = false }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddSongSearch) {
            SocialTrackSearchPickerSheet(title: "Add to Shared Queue") { track in
                Task {
                    do {
                        _ = try await ecosystem.sharedPlaylistService.addSong(track)
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
        }
        .confirmationDialog("End Shared Playlist for everyone?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End Session", role: .destructive) {
                Task {
                    do {
                        try await ecosystem.sharedPlaylistService.endSession()
                        dismiss()
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func nowPlayingSection(_ session: SharedPlaylistSession) -> some View {
        Section {
            HStack(spacing: AppSpacing.md) {
                Artwork(url: session.playbackState.currentTrack?.artworkURL?.absoluteString, size: Art.card)
                    .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.playbackState.currentTrack?.title ?? "Nothing Playing")
                        .font(.headline)
                    Text(session.playbackState.currentTrack?.artist ?? "Add songs to start listening together")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                    Label(syncStatusLabel, systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            HStack(spacing: AppSpacing.md) {
                Button {
                    Task {
                        do {
                            if session.playbackState.isPlaying {
                                try await ecosystem.sharedPlaylistService.pause()
                            } else {
                                try await ecosystem.sharedPlaylistService.resume()
                            }
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label(session.playbackState.isPlaying ? "Pause" : "Play",
                          systemImage: session.playbackState.isPlaying ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task {
                        do {
                            if isHostOrCoHost || session.playbackMode == .collaborative {
                                try await ecosystem.sharedPlaylistService.skipToNext()
                            } else {
                                let skipped = try await ecosystem.sharedPlaylistService.castSkipVote()
                                statusMessage = skipped ? "Track skipped by group vote." : "Skip vote recorded."
                            }
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label(session.playbackMode == .democratic && !isHostOrCoHost ? "Vote Skip" : "Skip",
                          systemImage: "forward.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        } header: {
            HStack {
                Text("Now Playing")
                Spacer()
                Text("Code: \(session.joinCode)")
                    .font(.caption.monospaced())
            }
        }
    }

    private func reactionsSection(_ session: SharedPlaylistSession) -> some View {
        Section("Live Reactions") {
            HStack(spacing: AppSpacing.sm) {
                ForEach(["🔥", "❤️", "🎵", "🙌", "✨"], id: \.self) { emoji in
                    Button {
                        Haptics.impact(.light)
                        Task {
                            try? await ecosystem.sharedPlaylistService.sendReaction(
                                emoji: emoji,
                                trackId: session.playbackState.currentTrack?.id
                            )
                        }
                    } label: {
                        Text(emoji)
                            .font(.title3)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(AppTheme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !liveState.recentReactions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(liveState.recentReactions.suffix(12)) { reaction in
                            Text(reaction.emoji)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppTheme.accent.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func queueSection(_ session: SharedPlaylistSession) -> some View {
        let upcoming = session.queue.filter { !$0.isPlayed }
        return Section {
            HStack {
                Button {
                    showingAddSongSearch = true
                } label: {
                    Label("Add Song", systemImage: "plus.circle.fill")
                }
                Spacer()
                if let current = player.current {
                    Button {
                        Task {
                            do {
                                _ = try await ecosystem.sharedPlaylistService.playNext(current.toSocialTrackRef())
                                statusMessage = "Queued \(current.title) next."
                            } catch {
                                errorMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    } label: {
                        Label("Queue Current", systemImage: "text.insert")
                    }
                }
            }

            Button {
                Task {
                    do {
                        let added = try await ecosystem.sharedPlaylistService.fillQueueWithGroupDJ(limit: 8)
                        statusMessage = "Group DJ added \(added.count) tracks."
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Fill Queue with Group DJ", systemImage: "sparkles")
            }

            if upcoming.isEmpty {
                Text("Queue is empty. Add songs or tap Group DJ.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(upcoming) { entry in
                    HStack(spacing: AppSpacing.sm) {
                        Artwork(url: entry.track.artworkURL?.absoluteString, size: Art.row)
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.track.title).font(.body.weight(.medium)).lineLimit(1)
                            Text(entry.track.artist).font(.caption).foregroundStyle(AppTheme.subtle).lineLimit(1)
                        }
                        Spacer()
                        let score = liveState.votes.score(for: entry.id)
                        Button {
                            Task { try? await ecosystem.sharedPlaylistService.upvoteSong(entryId: entry.id) }
                        } label: {
                            Label("\(score)", systemImage: "arrow.up.circle")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .contextMenu {
                        Button {
                            Task {
                                try? await ecosystem.sharedPlaylistService.play(track: entry.track, entryId: entry.id)
                            }
                        } label: {
                            Label("Play Now", systemImage: "play.fill")
                        }
                        Button {
                            Task { try? await ecosystem.sharedPlaylistService.downvoteSong(entryId: entry.id) }
                        } label: {
                            Label("Downvote", systemImage: "arrow.down.circle")
                        }
                        Button(role: .destructive) {
                            Task { try? await ecosystem.sharedPlaylistService.removeSong(entryId: entry.id) }
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }
        } header: {
            Text("Shared Queue (\(upcoming.count))")
        }
    }

    private func participantsSection(_ session: SharedPlaylistSession) -> some View {
        Section("Participants (\(session.participants.count))") {
            ForEach(session.participants) { participant in
                HStack(spacing: AppSpacing.sm) {
                    SocialAvatarView(url: participant.avatarURL, initials: participant.displayName, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(participant.displayName).font(.body.weight(.medium))
                        Text("\(participant.role.rawValue.capitalized) · \(participant.isConnected ? "Connected" : "Away")")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Spacer()
                }
                .contextMenu {
                    if isHost && participant.userId != socialCenter.currentUser?.uid {
                        if participant.role != .coHost {
                            Button {
                                Task { try? await ecosystem.sharedPlaylistService.promoteToCoHost(userId: participant.userId) }
                            } label: {
                                Label("Promote to Co-Host", systemImage: "star")
                            }
                        } else {
                            Button {
                                Task { try? await ecosystem.sharedPlaylistService.demoteCoHost(userId: participant.userId) }
                            } label: {
                                Label("Demote Co-Host", systemImage: "star.slash")
                            }
                        }
                        Button {
                            Task { try? await ecosystem.sharedPlaylistService.transferHostOwnership(to: participant.userId) }
                        } label: {
                            Label("Transfer Host", systemImage: "crown")
                        }
                        Button(role: .destructive) {
                            Task { try? await ecosystem.sharedPlaylistService.removeParticipant(userId: participant.userId) }
                        } label: {
                            Label("Remove Participant", systemImage: "person.badge.minus")
                        }
                    }
                }
            }
        }
    }

    private func sessionControlsSection(_ session: SharedPlaylistSession) -> some View {
        Section("Session Actions") {
            Button {
                Task {
                    do {
                        let activity = OpenTuneListeningActivity(
                            sessionId: session.id,
                            title: session.title,
                            initialTrack: session.playbackState.currentTrack,
                            fallbackURL: QRCodeGenerator.sharedPlaylistURL(sessionId: session.id, joinCode: session.joinCode)
                        )
                        _ = try await ecosystem.sharePlayService.activate(activity: activity)
                        statusMessage = "Handed off to SharePlay."
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Hand Off to SharePlay", systemImage: "shareplay")
            }

            Button {
                Task {
                    do {
                        _ = try await ecosystem.sharedPlaylistService.saveQueueAsLocalPlaylist(title: session.title)
                        statusMessage = "Saved queue to your Library."
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Save Queue as Local Playlist", systemImage: "square.and.arrow.down")
            }

            Button("Leave Session", role: .destructive) {
                Task {
                    do {
                        try await ecosystem.sharedPlaylistService.leaveSession()
                        dismiss()
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            }

            if isHost {
                Button("End Session for Everyone", role: .destructive) {
                    confirmEnd = true
                }
            }
        }
    }

    private var syncStatusLabel: String {
        switch socialCenter.playbackSyncStatus {
        case .idle: return "Ready"
        case .syncing: return "Syncing…"
        case .inSync(_, let driftMs): return "In Sync (\(Int(abs(driftMs)))ms)"
        case .correcting: return "Adjusting sync…"
        case .buffering: return "Buffering…"
        case .reconnecting: return "Reconnecting…"
        case .hostDisconnected: return "Host disconnected"
        case .trackUnavailable: return "Track unavailable"
        case .yieldedToExternalAuthority(let reason): return reason
        }
    }
}

// MARK: - Shared Catalog Track Picker

struct SocialTrackSearchPickerSheet: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.dismiss) private var dismiss

    let title: String
    var onSelect: (SocialTrackRef) -> Void

    @State private var query = ""
    @State private var results: [SocialTrackRef] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                if isSearching {
                    ProgressView("Searching catalog…")
                } else if results.isEmpty {
                    ContentUnavailableView {
                        Label("Search Songs", systemImage: "magnifyingglass")
                    } description: {
                        Text("Find tracks from the OpenTune catalog to add.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(results) { track in
                        Button {
                            onSelect(track)
                            dismiss()
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                Artwork(url: track.artworkURL?.absoluteString, size: Art.row)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(AppTheme.textAccent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Song or artist")
            .onSubmit(of: .search) { search() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func search() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        Task {
            defer { isSearching = false }
            do {
                if let catalog = socialCenter.ecosystem.bridges.catalog {
                    results = try await catalog.searchTracks(query: trimmed, limit: 20)
                } else {
                    let songs = try await MusicCatalogSearch().songs(trimmed)
                    results = songs.prefix(20).map { $0.toSocialTrackRef() }
                }
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

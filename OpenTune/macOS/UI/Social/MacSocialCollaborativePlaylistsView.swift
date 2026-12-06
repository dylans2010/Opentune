import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialCollaborativePlaylistsView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    @State private var selectedPlaylistId: String?
    @State private var liveState: CollaborativePlaylistLiveState?
    @State private var observeTask: Task<Void, Never>?

    @State private var showCreateSheet = false
    @State private var newTitle = ""
    @State private var newDescription = ""
    @State private var newVisibility: VisibilityScope = .friendsOnly
    @State private var showConvertSheet = false
    @State private var openIdInput = ""

    @State private var showTrackPicker = false
    @State private var showInviteSheet = false
    @State private var inviteUserId = ""
    @State private var inviteRole: CollaborativePlaylistRole = .contributor

    @State private var showRevisionsSheet = false
    @State private var revisions: [CollaborativePlaylistRevisionSnapshot] = []
    @State private var revisionCheckpointSummary = ""

    @State private var showMetadataEditor = false
    @State private var editTitle = ""
    @State private var editDescription = ""
    @State private var editVisibility: VisibilityScope = .friendsOnly

    private var collabService: CollaborativePlaylistService { socialCenter.ecosystem.collaborativePlaylistService }
    private var friendshipService: FriendshipService { socialCenter.ecosystem.friendshipService }
    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }

    var body: some View {
        HSplitView {
            playlistListSidebar
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)

            detailEditorView
                .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { handlePendingDeepLinkIfNeeded() }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in handlePendingDeepLinkIfNeeded() }
        .onChange(of: selectedPlaylistId) { _, newId in
            observeSelectedPlaylist(newId)
        }
        .onDisappear {
            observeTask?.cancel()
            if let id = selectedPlaylistId {
                Task { await collabService.stopObservingPlaylist(id: id) }
            }
        }
        .sheet(isPresented: $showCreateSheet) { createPlaylistSheet }
        .sheet(isPresented: $showConvertSheet) { convertLocalPlaylistSheet }
        .sheet(isPresented: $showTrackPicker) {
            MacSocialTrackPickerSheet(title: "Add Track to Collaborative Playlist") { track in
                guard let playlistId = selectedPlaylistId else { return }
                Task {
                    do {
                        _ = try await collabService.addTrack(track, to: playlistId)
                    } catch {
                        socialCenter.presentError(error)
                    }
                }
            }
        }
        .sheet(isPresented: $showInviteSheet) { inviteCollaboratorSheet }
        .sheet(isPresented: $showRevisionsSheet) { revisionsSheet }
        .sheet(isPresented: $showMetadataEditor) { metadataEditorSheet }
    }

    // MARK: - Sidebar

    private var playlistListSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Collaborative")
                    .font(MacType.sectionHeading)
                Spacer()
                Menu {
                    Button {
                        newTitle = ""
                        newDescription = ""
                        showCreateSheet = true
                    } label: {
                        Label("New Collaborative Playlist…", systemImage: "plus")
                    }
                    Button {
                        showConvertSheet = true
                    } label: {
                        Label("Convert Local Playlist…", systemImage: "arrow.triangle.2.circlepath")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .macGlassCapsule(interactive: true)
            }
            .padding(MacSpacing.md)

            HStack(spacing: 6) {
                TextField("Open by Playlist ID…", text: $openIdInput)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .onSubmit { openById() }
                Button("Open") { openById() }
                    .font(.caption)
                    .disabled(openIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, MacSpacing.sm)
            .padding(.vertical, 6)
            .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
            .padding(.horizontal, MacSpacing.md)
            .padding(.bottom, MacSpacing.sm)

            Divider()

            List(selection: $selectedPlaylistId) {
                if socialCenter.trackedCollaborativePlaylistIds.isEmpty {
                    Text("Create a new collaborative playlist or convert a local playlist to get started.")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                } else {
                    ForEach(socialCenter.trackedCollaborativePlaylistIds, id: \.self) { pid in
                        let title = liveState?.playlist.id == pid ? liveState?.playlist.title ?? pid : pid
                        Label(title, systemImage: "music.note.list")
                            .tag(pid)
                            .contextMenu {
                                Button("Remove from List", role: .destructive) {
                                    socialCenter.forgetCollaborativePlaylistId(pid)
                                    if selectedPlaylistId == pid { selectedPlaylistId = nil }
                                }
                            }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    // MARK: - Detail Editor

    @ViewBuilder
    private var detailEditorView: some View {
        if let state = liveState {
            let playlist = state.playlist
            let isOwner = playlist.ownerUserId == socialCenter.currentUser?.uid
            ScrollView {
                VStack(alignment: .leading, spacing: MacSpacing.lg) {
                    // Header
                    HStack(alignment: .top, spacing: MacSpacing.md) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(playlist.title)
                                .font(MacType.pageTitle)
                            if let desc = playlist.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.subheadline)
                                    .foregroundStyle(MacTheme.subtle)
                            }
                            Text("\(state.tracks.count) tracks · \(state.members.count) collaborators · Rev \(playlist.revisionNumber)")
                                .font(.caption)
                                .foregroundStyle(MacTheme.subtle)
                        }
                        Spacer()

                        HStack(spacing: MacSpacing.xs) {
                            Button {
                                player.playAll(state.tracks.map(\.track.asSong))
                            } label: {
                                Label("Play", systemImage: "play.fill")
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                            .disabled(state.tracks.isEmpty)

                            Button {
                                showTrackPicker = true
                            } label: {
                                Label("Add Track", systemImage: "plus")
                            }
                            .buttonStyle(MacGlassButtonStyle())

                            Menu {
                                Button("Edit Details…") {
                                    editTitle = playlist.title
                                    editDescription = playlist.description ?? ""
                                    editVisibility = playlist.visibility
                                    showMetadataEditor = true
                                }
                                Button("Invite Collaborator…") {
                                    inviteUserId = ""
                                    showInviteSheet = true
                                }
                                Button("Revision History…") {
                                    Task { await loadRevisions(playlistId: playlist.id) }
                                }
                                Button("Sync Pending Edits") {
                                    Task {
                                        do {
                                            let count = try await collabService.reconcilePendingOperations(forPlaylistId: playlist.id)
                                            socialCenter.showStatusBanner("Reconciled \(count) pending edit(s)")
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                Divider()
                                if isOwner {
                                    Button("Disable Collaboration", role: .destructive) {
                                        Task {
                                            do {
                                                try await collabService.disableCollaboration(playlistId: playlist.id)
                                                socialCenter.showStatusBanner("Collaboration disabled")
                                            } catch {
                                                socialCenter.presentError(error)
                                            }
                                        }
                                    }
                                } else {
                                    Button("Leave Playlist", role: .destructive) {
                                        Task {
                                            do {
                                                try await collabService.leaveCollaboration(playlistId: playlist.id)
                                                socialCenter.forgetCollaborativePlaylistId(playlist.id)
                                                selectedPlaylistId = nil
                                            } catch {
                                                socialCenter.presentError(error)
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }

                    // Tracks
                    VStack(alignment: .leading, spacing: MacSpacing.sm) {
                        Text("Tracks")
                            .font(MacType.sectionHeading)

                        if state.tracks.isEmpty {
                            ContentUnavailableView(
                                "No Tracks Yet",
                                systemImage: "music.note",
                                description: Text("Add tracks to start collaborating.")
                            )
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .macGlassCard(cornerRadius: MacRadius.md)
                        } else {
                            LazyVStack(spacing: MacSpacing.xs) {
                                ForEach(Array(state.tracks.enumerated()), id: \.element.id) { idx, entry in
                                    trackEntryRow(entry, index: idx, tracks: state.tracks, playlistId: playlist.id)
                                }
                            }
                        }
                    }

                    // Collaborators RBAC
                    VStack(alignment: .leading, spacing: MacSpacing.sm) {
                        HStack {
                            Text("Collaborators (\(state.members.count))")
                                .font(MacType.sectionHeading)
                            Spacer()
                            Button("Invite") {
                                inviteUserId = ""
                                showInviteSheet = true
                            }
                            .buttonStyle(MacGlassButtonStyle())
                        }

                        VStack(spacing: MacSpacing.xs) {
                            ForEach(state.members) { member in
                                let profile = profileService.observedProfiles[member.userId]
                                let name = profile?.displayName ?? member.userId
                                HStack(spacing: MacSpacing.sm) {
                                    MacSocialAvatarView(url: profile?.avatarURL, name: name, size: 32)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(name)
                                            .font(MacType.songTitle)
                                        Text(member.role.rawValue.capitalized)
                                            .font(.caption)
                                            .foregroundStyle(MacTheme.subtle)
                                    }
                                    Spacer()

                                    if isOwner && member.userId != playlist.ownerUserId {
                                        Menu("Role: \(member.role.rawValue.capitalized)") {
                                            ForEach(CollaborativePlaylistRole.allCases.filter { $0 != .owner }, id: \.self) { role in
                                                Button(role.rawValue.capitalized) {
                                                    Task {
                                                        do {
                                                            try await collabService.updateCollaboratorRole(
                                                                playlistId: playlist.id,
                                                                userId: member.userId,
                                                                role: role
                                                            )
                                                        } catch {
                                                            socialCenter.presentError(error)
                                                        }
                                                    }
                                                }
                                            }
                                            Divider()
                                            Button("Transfer Ownership") {
                                                Task {
                                                    do {
                                                        try await collabService.transferOwnership(
                                                            playlistId: playlist.id,
                                                            to: member.userId
                                                        )
                                                        socialCenter.showStatusBanner("Ownership transferred")
                                                    } catch {
                                                        socialCenter.presentError(error)
                                                    }
                                                }
                                            }
                                            Button("Remove Collaborator", role: .destructive) {
                                                Task {
                                                    do {
                                                        try await collabService.removeCollaborator(
                                                            playlistId: playlist.id,
                                                            userId: member.userId
                                                        )
                                                    } catch {
                                                        socialCenter.presentError(error)
                                                    }
                                                }
                                            }
                                        }
                                        .menuStyle(.borderlessButton)
                                        .fixedSize()
                                    }
                                }
                                .padding(MacSpacing.sm)
                                .macGlassCard(cornerRadius: MacRadius.sm)
                            }
                        }
                    }
                }
                .padding(.horizontal, MacSpacing.lg)
                .padding(.top, MacSpacing.lg)
                .padding(.bottom, 100)
            }
        } else {
            ContentUnavailableView(
                "Select a Collaborative Playlist",
                systemImage: "music.note.list",
                description: Text("Choose a collaborative playlist on the left, create a new one, or convert a local playlist.")
            )
        }
    }

    private func trackEntryRow(
        _ entry: CollaborativeTrackEntry,
        index: Int,
        tracks: [CollaborativeTrackEntry],
        playlistId: String
    ) -> some View {
        let adderName = profileService.observedProfiles[entry.addedByUserId]?.displayName ?? entry.addedByUserId
        return HStack(spacing: MacSpacing.sm) {
            MacArtworkImage(url: entry.track.artworkURL?.absoluteString, size: 40, cornerRadius: MacRadius.xs)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.track.title)
                    .font(MacType.songTitle)
                    .lineLimit(1)
                Text("\(entry.track.artist) · Added by \(adderName)")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)
            }
            Spacer()

            if index > 0 {
                Button {
                    let beforeId = tracks[index - 1].id
                    let afterId = index > 1 ? tracks[index - 2].id : nil
                    Task {
                        _ = try? await collabService.reorderTrack(
                            entryId: entry.id,
                            in: playlistId,
                            afterEntryId: afterId,
                            beforeEntryId: beforeId
                        )
                    }
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.plain)
            }

            Button {
                player.play(entry.track.asSong)
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                Task {
                    do {
                        try await collabService.removeTrack(entryId: entry.id, from: playlistId)
                    } catch {
                        socialCenter.presentError(error)
                    }
                }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(MacTheme.subtle)
            }
            .buttonStyle(.plain)
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.sm)
    }

    // MARK: - Sheets

    private var createPlaylistSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("New Collaborative Playlist")
                .font(MacType.sectionHeading)
            TextField("Title", text: $newTitle)
                .textFieldStyle(.roundedBorder)
            TextField("Description (optional)", text: $newDescription)
                .textFieldStyle(.roundedBorder)
            Picker("Visibility", selection: $newVisibility) {
                Text("Friends Only").tag(VisibilityScope.friendsOnly)
                Text("Everyone").tag(VisibilityScope.everyone)
                Text("Private").tag(VisibilityScope.nobody)
            }
            HStack {
                Spacer()
                Button("Cancel") { showCreateSheet = false }
                Button("Create") {
                    Task {
                        do {
                            let created = try await collabService.createPlaylist(
                                title: newTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                description: newDescription.isEmpty ? nil : newDescription,
                                visibility: newVisibility
                            )
                            socialCenter.rememberCollaborativePlaylistId(created.id)
                            selectedPlaylistId = created.id
                            showCreateSheet = false
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 400)
    }

    private var convertLocalPlaylistSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text("Convert Local Playlist")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Close") { showConvertSheet = false }
            }

            if library.playlists.isEmpty {
                ContentUnavailableView("No Local Playlists", systemImage: "music.note.list")
            } else {
                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(library.playlists) { playlist in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(playlist.name)
                                        .font(MacType.songTitle)
                                    Text("\(playlist.songs.count) songs")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                Button("Convert") {
                                    Task {
                                        do {
                                            let converted = try await collabService.convertLocalPlaylist(
                                                localPlaylistId: playlist.id,
                                                visibility: .friendsOnly
                                            )
                                            socialCenter.rememberCollaborativePlaylistId(converted.id)
                                            selectedPlaylistId = converted.id
                                            showConvertSheet = false
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                .buttonStyle(MacGlassButtonStyle(prominent: true))
                            }
                            .padding(MacSpacing.sm)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                        }
                    }
                }
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 420, height: 380)
    }

    private var inviteCollaboratorSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Invite Collaborator")
                .font(MacType.sectionHeading)

            Picker("Role", selection: $inviteRole) {
                ForEach(CollaborativePlaylistRole.allCases.filter { $0 != .owner }, id: \.self) { role in
                    Text(role.rawValue.capitalized).tag(role)
                }
            }

            if !friendshipService.friendships.isEmpty {
                Text("Select a Friend")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.subtle)
                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(friendshipService.friendships) { friend in
                            let name = friend.nickname ?? profileService.observedProfiles[friend.friendUserId]?.displayName ?? friend.friendUserId
                            HStack {
                                Text(name)
                                Spacer()
                                Button("Invite") {
                                    Task { await sendCollaboratorInvite(userId: friend.friendUserId) }
                                }
                                .buttonStyle(MacGlassButtonStyle(prominent: true))
                            }
                            .padding(MacSpacing.xs)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }

            TextField("Or enter User ID", text: $inviteUserId)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Close") { showInviteSheet = false }
                Button("Send Invite") {
                    Task { await sendCollaboratorInvite(userId: inviteUserId.trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(inviteUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 400)
    }

    private var revisionsSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text("Revision History")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Close") { showRevisionsSheet = false }
            }

            HStack {
                TextField("Checkpoint note…", text: $revisionCheckpointSummary)
                    .textFieldStyle(.roundedBorder)
                Button("Save Checkpoint") {
                    guard let pid = selectedPlaylistId else { return }
                    Task {
                        do {
                            let summary = revisionCheckpointSummary.isEmpty ? "Manual checkpoint" : revisionCheckpointSummary
                            _ = try await collabService.saveRevisionSnapshot(playlistId: pid, summary: summary)
                            revisionCheckpointSummary = ""
                            await loadRevisions(playlistId: pid)
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }

            if revisions.isEmpty {
                ContentUnavailableView("No Revisions Saved", systemImage: "clock.arrow.circlepath")
            } else {
                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(revisions) { snap in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Rev \(snap.revision.revisionNumber) · \(snap.revision.summary)")
                                        .font(MacType.songTitle)
                                    Text("\(snap.trackEntries.count) tracks · \(snap.revision.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                Button("Restore") {
                                    guard let pid = selectedPlaylistId else { return }
                                    Task {
                                        do {
                                            try await collabService.restoreRevision(playlistId: pid, revisionId: snap.id)
                                            socialCenter.showStatusBanner("Restored revision \(snap.revision.revisionNumber)")
                                            showRevisionsSheet = false
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                .buttonStyle(MacGlassButtonStyle())
                            }
                            .padding(MacSpacing.sm)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                        }
                    }
                }
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 480, height: 420)
    }

    private var metadataEditorSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Edit Playlist Details")
                .font(MacType.sectionHeading)
            TextField("Title", text: $editTitle)
                .textFieldStyle(.roundedBorder)
            TextField("Description", text: $editDescription)
                .textFieldStyle(.roundedBorder)
            Picker("Visibility", selection: $editVisibility) {
                Text("Friends Only").tag(VisibilityScope.friendsOnly)
                Text("Everyone").tag(VisibilityScope.everyone)
                Text("Private").tag(VisibilityScope.nobody)
            }
            HStack {
                Spacer()
                Button("Cancel") { showMetadataEditor = false }
                Button("Save") {
                    guard let pid = selectedPlaylistId else { return }
                    Task {
                        do {
                            try await collabService.updateMetadata(
                                playlistId: pid,
                                title: editTitle,
                                description: editDescription,
                                visibility: editVisibility
                            )
                            showMetadataEditor = false
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 400)
    }

    // MARK: - Helpers

    private func handlePendingDeepLinkIfNeeded() {
        if case .collaborativePlaylist(let pid) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            socialCenter.rememberCollaborativePlaylistId(pid)
            selectedPlaylistId = pid
        }
    }

    private func openById() {
        let trimmed = openIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        socialCenter.rememberCollaborativePlaylistId(trimmed)
        selectedPlaylistId = trimmed
        openIdInput = ""
    }

    private func observeSelectedPlaylist(_ playlistId: String?) {
        observeTask?.cancel()
        liveState = nil
        guard let playlistId else { return }
        observeTask = Task { @MainActor in
            do {
                let stream = try await collabService.observePlaylist(id: playlistId)
                for await state in stream {
                    guard !Task.isCancelled else { break }
                    self.liveState = state
                }
            } catch {
                socialCenter.presentError(error)
            }
        }
    }

    private func sendCollaboratorInvite(userId: String) async {
        guard let pid = selectedPlaylistId, !userId.isEmpty else { return }
        do {
            _ = try await collabService.inviteCollaborator(playlistId: pid, inviteeUserId: userId, role: inviteRole)
            socialCenter.showStatusBanner("Collaborator invitation sent")
            showInviteSheet = false
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func loadRevisions(playlistId: String) async {
        do {
            revisions = try await collabService.fetchRevisions(playlistId: playlistId)
            showRevisionsSheet = true
        } catch {
            socialCenter.presentError(error)
        }
    }
}

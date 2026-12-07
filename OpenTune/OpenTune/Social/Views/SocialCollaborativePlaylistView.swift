import OpenSocialKit
import OpenTuneCore
import SwiftUI

// MARK: - Collaborative Playlists List & Creation

struct SocialCollaborativePlaylistsView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var newTitle = ""
    @State private var newDescription = ""
    @State private var visibility: VisibilityScope = .friendsOnly
    @State private var openPlaylistIdInput = ""
    @State private var createdPlaylists: [CollaborativePlaylist] = []
    @State private var isBusy = false
    @State private var errorMessage: String?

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

            Section("Create Collaborative Playlist") {
                TextField("Playlist Title", text: $newTitle)
                TextField("Description (optional)", text: $newDescription)
                Picker("Visibility", selection: $visibility) {
                    Text("Friends Only").tag(VisibilityScope.friendsOnly)
                    Text("Everyone").tag(VisibilityScope.everyone)
                    Text("Invite Only").tag(VisibilityScope.nobody)
                }
                Button {
                    createPlaylist()
                } label: {
                    HStack {
                        Spacer()
                        if isBusy { ProgressView() }
                        else { Label("Create Collaborative Playlist", systemImage: "plus.circle.fill").fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(isBusy || newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !library.playlists.isEmpty {
                Section("Convert Local Playlist") {
                    ForEach(library.playlists) { local in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(local.name).font(.body.weight(.medium))
                                Text(songCount(local.songs.count))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            Button("Make Collaborative") {
                                convertLocal(local.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isBusy)
                        }
                    }
                }
            }

            Section("Open by Playlist ID") {
                HStack {
                    TextField("Collaborative Playlist ID", text: $openPlaylistIdInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Open") {
                        let id = openPlaylistIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !id.isEmpty { openSocial?(.collaborativePlaylist(id: id)) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(openPlaylistIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if !createdPlaylists.isEmpty {
                Section("Your Collaborative Playlists") {
                    ForEach(createdPlaylists) { playlist in
                        NavigationLink(value: SocialDestination.collaborativePlaylist(id: playlist.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.title).font(.body.weight(.medium))
                                Text("\(playlist.trackCount) tracks · Rev \(playlist.revisionNumber)")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Collaborative Playlists")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func createPlaylist() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = newDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let created = try await ecosystem.collaborativePlaylistService.createPlaylist(
                    title: title,
                    description: desc.isEmpty ? nil : desc,
                    visibility: visibility
                )
                createdPlaylists.insert(created, at: 0)
                newTitle = ""
                newDescription = ""
                openSocial?(.collaborativePlaylist(id: created.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func convertLocal(_ localId: String) {
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let converted = try await ecosystem.collaborativePlaylistService.convertLocalPlaylist(
                    localPlaylistId: localId,
                    visibility: visibility
                )
                createdPlaylists.insert(converted, at: 0)
                openSocial?(.collaborativePlaylist(id: converted.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

// MARK: - Collaborative Playlist Detail View

struct SocialCollaborativePlaylistDetailView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.dismiss) private var dismiss

    let playlistId: String

    @State private var liveState: CollaborativePlaylistLiveState?
    @State private var revisions: [CollaborativePlaylistRevisionSnapshot] = []
    @State private var showingAddSong = false
    @State private var showingInviteSheet = false
    @State private var showingRevisionsSheet = false
    @State private var showingQRCode = false
    @State private var inviteUserId = ""
    @State private var inviteRole: CollaborativePlaylistRole = .contributor
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var myMember: CollaborativePlaylistMember? {
        guard let uid = socialCenter.currentUser?.uid else { return nil }
        return liveState?.members.first(where: { $0.userId == uid })
    }
    private var myRole: CollaborativePlaylistRole {
        if let myMember { return myMember.role }
        if liveState?.playlist.ownerUserId == socialCenter.currentUser?.uid { return .owner }
        return .viewer
    }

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

            if let state = liveState {
                headerSection(state)
                tracksSection(state)
                collaboratorsSection(state)
                managementSection(state)
            } else {
                Section {
                    ProgressView("Loading collaborative playlist…")
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
        }
        .navigationTitle(liveState?.playlist.title ?? "Collaborative Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                let url = QRCodeGenerator.playlistURL(playlistId: playlistId)
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                Button {
                    showingQRCode = true
                } label: {
                    Image(systemName: "qrcode")
                }
                .accessibilityLabel("Show QR Code")
            }
        }
        .task {
            await observePlaylist()
        }
        .onDisappear {
            Task { await ecosystem.collaborativePlaylistService.stopObservingPlaylist(id: playlistId) }
        }
        .sheet(isPresented: $showingAddSong) {
            SocialTrackSearchPickerSheet(title: "Add Track") { track in
                Task {
                    do {
                        _ = try await ecosystem.collaborativePlaylistService.addTrack(track, to: playlistId)
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
        }
        .sheet(isPresented: $showingInviteSheet) {
            inviteCollaboratorSheet
        }
        .sheet(isPresented: $showingRevisionsSheet) {
            revisionsSheet
        }
        .sheet(isPresented: $showingQRCode) {
            let url = QRCodeGenerator.playlistURL(playlistId: playlistId)
            NavigationStack {
                VStack(spacing: AppSpacing.md) {
                    SocialQRCodeView(url: url, size: 220)
                    ShareLink(item: url) {
                        Label("Share Playlist Link", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .navigationTitle("Share Playlist")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showingQRCode = false }
                    }
                }
            }
        }
    }

    private func headerSection(_ state: CollaborativePlaylistLiveState) -> some View {
        Section {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(state.playlist.title)
                    .font(.title3.weight(.bold))
                if let desc = state.playlist.description, !desc.isEmpty {
                    Text(desc)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
                Text("\(state.tracks.count) tracks · \(state.members.count) collaborators · Rev \(state.playlist.revisionNumber)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textAccent)
            }
            .padding(.vertical, 4)

            HStack(spacing: AppSpacing.sm) {
                Button {
                    let songs = state.tracks.map { $0.track.toSong() }
                    if !songs.isEmpty { player.play(songs, source: .named(state.playlist.title)) }
                } label: {
                    Label("Play All", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.tracks.isEmpty)

                if myRole >= .contributor {
                    Button {
                        showingAddSong = true
                    } label: {
                        Label("Add Track", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func tracksSection(_ state: CollaborativePlaylistLiveState) -> some View {
        let activeTracks = state.tracks.filter { !$0.isRemoved }
        return Section("Tracks (\(activeTracks.count))") {
            if activeTracks.isEmpty {
                Text("No tracks yet. Add songs to start collaborating.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(activeTracks) { entry in
                    let contributor = ecosystem.profileService.observedProfiles[entry.addedByUserId]?.displayName ?? entry.addedByUserId
                    Button {
                        player.play(activeTracks.map { $0.track.toSong() }, from: activeTracks.firstIndex(of: entry) ?? 0, source: .named(state.playlist.title))
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: entry.track.artworkURL?.absoluteString, size: Art.row)
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.track.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                Text("\(entry.track.artist) · Added by \(contributor)")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        let canRemove = myRole >= .editor || entry.addedByUserId == socialCenter.currentUser?.uid
                        if canRemove {
                            Button(role: .destructive) {
                                Task {
                                    do {
                                        try await ecosystem.collaborativePlaylistService.removeTrack(entryId: entry.id, from: playlistId)
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            } label: {
                                Label("Remove Track", systemImage: "trash")
                            }
                        }
                    }
                }
                .onMove { from, to in
                    guard myRole >= .editor,
                          let sourceIdx = from.first,
                          sourceIdx < activeTracks.count else { return }
                    let moved = activeTracks[sourceIdx]
                    let destination = to > sourceIdx ? to - 1 : to
                    let afterId = destination > 0 ? activeTracks[min(destination - 1, activeTracks.count - 1)].id : nil
                    let beforeId = destination < activeTracks.count ? activeTracks[destination].id : nil
                    Task {
                        do {
                            _ = try await ecosystem.collaborativePlaylistService.reorderTrack(
                                entryId: moved.id,
                                in: playlistId,
                                afterEntryId: afterId == moved.id ? nil : afterId,
                                beforeEntryId: beforeId == moved.id ? nil : beforeId
                            )
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
            }
        }
    }

    private func collaboratorsSection(_ state: CollaborativePlaylistLiveState) -> some View {
        Section("Collaborators (\(state.members.count))") {
            if myRole >= .administrator {
                Button {
                    showingInviteSheet = true
                } label: {
                    Label("Invite Collaborator", systemImage: "person.badge.plus")
                }
            }

            ForEach(state.members) { member in
                let profile = ecosystem.profileService.observedProfiles[member.userId]
                let name = profile?.displayName ?? member.userId
                HStack {
                    SocialAvatarView(url: profile?.avatarURL, initials: name, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.body.weight(.medium))
                        Text(member.role.rawValue.capitalized)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Spacer()
                }
                .contextMenu {
                    if myRole >= .administrator && member.role < myRole && member.userId != socialCenter.currentUser?.uid {
                        Menu("Change Role") {
                            ForEach([CollaborativePlaylistRole.viewer, .contributor, .editor, .administrator], id: \.self) { role in
                                if role < myRole {
                                    Button(role.rawValue.capitalized) {
                                        Task {
                                            do {
                                                try await ecosystem.collaborativePlaylistService.updateCollaboratorRole(
                                                    playlistId: playlistId,
                                                    userId: member.userId,
                                                    role: role
                                                )
                                            } catch {
                                                errorMessage = SocialErrorMessage.localized(error)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        if myRole == .owner {
                            Button {
                                Task {
                                    do {
                                        try await ecosystem.collaborativePlaylistService.transferOwnership(
                                            playlistId: playlistId,
                                            to: member.userId
                                        )
                                        statusMessage = "Ownership transferred to \(name)."
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            } label: {
                                Label("Transfer Ownership", systemImage: "crown")
                            }
                        }

                        Button(role: .destructive) {
                            Task {
                                do {
                                    try await ecosystem.collaborativePlaylistService.removeCollaborator(
                                        playlistId: playlistId,
                                        userId: member.userId
                                    )
                                } catch {
                                    errorMessage = SocialErrorMessage.localized(error)
                                }
                            }
                        } label: {
                            Label("Remove Collaborator", systemImage: "person.badge.minus")
                        }
                    }
                }
            }
        }
    }

    private func managementSection(_ state: CollaborativePlaylistLiveState) -> some View {
        Section("History & Controls") {
            Button {
                loadRevisions()
                showingRevisionsSheet = true
            } label: {
                Label("Revision History", systemImage: "clock.arrow.circlepath")
            }

            if myRole >= .editor {
                Button {
                    Task {
                        do {
                            _ = try await ecosystem.collaborativePlaylistService.saveRevisionSnapshot(
                                playlistId: playlistId,
                                summary: "Saved checkpoint"
                            )
                            statusMessage = "Revision checkpoint saved."
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label("Save Revision Checkpoint", systemImage: "bookmark")
                }
            }

            if myRole == .owner {
                Button("Disable Collaboration", role: .destructive) {
                    Task {
                        do {
                            try await ecosystem.collaborativePlaylistService.disableCollaboration(playlistId: playlistId)
                            statusMessage = "Collaboration disabled."
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
            } else {
                Button("Leave Playlist", role: .destructive) {
                    Task {
                        do {
                            try await ecosystem.collaborativePlaylistService.leaveCollaboration(playlistId: playlistId)
                            dismiss()
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
            }
        }
    }

    private var inviteCollaboratorSheet: some View {
        NavigationStack {
            Form {
                Section("Collaborator") {
                    TextField("User ID", text: $inviteUserId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Role", selection: $inviteRole) {
                        Text("Viewer").tag(CollaborativePlaylistRole.viewer)
                        Text("Contributor").tag(CollaborativePlaylistRole.contributor)
                        Text("Editor").tag(CollaborativePlaylistRole.editor)
                        Text("Administrator").tag(CollaborativePlaylistRole.administrator)
                    }
                }
            }
            .navigationTitle("Invite Collaborator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingInviteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Invite") {
                        let uid = inviteUserId.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            do {
                                _ = try await ecosystem.collaborativePlaylistService.inviteCollaborator(
                                    playlistId: playlistId,
                                    inviteeUserId: uid,
                                    role: inviteRole
                                )
                                showingInviteSheet = false
                                inviteUserId = ""
                                statusMessage = "Invitation sent."
                            } catch {
                                errorMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                    .disabled(inviteUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var revisionsSheet: some View {
        NavigationStack {
            List {
                if revisions.isEmpty {
                    ContentUnavailableView("No Revisions Saved", systemImage: "clock.arrow.circlepath")
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(revisions) { snapshot in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Rev #\(snapshot.revision.revisionNumber) · \(snapshot.revision.summary)")
                                    .font(.body.weight(.medium))
                                Text("\(snapshot.trackEntries.count) tracks · \(snapshot.revision.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            if myRole >= .administrator {
                                Button("Restore") {
                                    Task {
                                        do {
                                            try await ecosystem.collaborativePlaylistService.restoreRevision(
                                                playlistId: playlistId,
                                                revisionId: snapshot.id
                                            )
                                            showingRevisionsSheet = false
                                            statusMessage = "Restored revision #\(snapshot.revision.revisionNumber)."
                                        } catch {
                                            errorMessage = SocialErrorMessage.localized(error)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Revision History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showingRevisionsSheet = false }
                }
            }
        }
    }

    private func observePlaylist() async {
        do {
            let stream = try await ecosystem.collaborativePlaylistService.observePlaylist(id: playlistId)
            for await state in stream {
                liveState = state
            }
        } catch {
            errorMessage = SocialErrorMessage.localized(error)
        }
    }

    private func loadRevisions() {
        Task {
            do {
                revisions = try await ecosystem.collaborativePlaylistService.fetchRevisions(playlistId: playlistId)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

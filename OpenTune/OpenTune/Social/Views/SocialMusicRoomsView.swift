import OpenSocialKit
import OpenTuneCore
import SwiftUI

// MARK: - Music Rooms Directory

struct SocialMusicRoomsView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var roomName = ""
    @State private var roomTopic = ""
    @State private var visibility: MusicRoomVisibility = .friendsOnly
    @State private var moderationEnabled = true
    @State private var joinRoomId = ""
    @State private var publicRooms: [DiscoverableMusicRoom] = []
    @State private var createdRooms: [MusicRoom] = []
    @State private var isBusy = false
    @State private var errorMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section("Create a Music Room") {
                TextField("Room Name", text: $roomName)
                TextField("Topic (optional)", text: $roomTopic)
                Picker("Visibility", selection: $visibility) {
                    Text("Private").tag(MusicRoomVisibility.private)
                    Text("Friends Only").tag(MusicRoomVisibility.friendsOnly)
                    Text("Public (Moderated)").tag(MusicRoomVisibility.public)
                }
                .onChange(of: visibility) { _, newValue in
                    if newValue == .public { moderationEnabled = true }
                }
                Toggle("Moderation Enabled", isOn: $moderationEnabled)
                    .disabled(visibility == .public)

                Button {
                    createRoom()
                } label: {
                    HStack {
                        Spacer()
                        if isBusy { ProgressView() }
                        else { Label("Create Room", systemImage: "hifispeaker.2.fill").fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(isBusy || roomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Section("Join Room by ID") {
                HStack {
                    TextField("Room ID", text: $joinRoomId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Join") {
                        joinRoom(id: joinRoomId.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || joinRoomId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if !createdRooms.isEmpty {
                Section("Your Rooms") {
                    ForEach(createdRooms) { room in
                        NavigationLink(value: SocialDestination.musicRoomDetail(id: room.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.name).font(.body.weight(.semibold))
                                if let topic = room.topic, !topic.isEmpty {
                                    Text(topic).font(.caption).foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
            }

            Section("Moderated Public Rooms") {
                if publicRooms.isEmpty {
                    ContentUnavailableView {
                        Label("No Public Rooms Found", systemImage: "hifispeaker.2")
                    } description: {
                        Text("Pull to refresh or create your own Music Room above.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(publicRooms) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.room.name).font(.body.weight(.semibold))
                                Text(item.room.topic ?? "\(item.room.memberIds.count) members")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            Button("Join") {
                                joinRoom(id: item.room.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .navigationTitle("Music Rooms")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadPublicRooms() }
        .refreshable { await loadPublicRooms() }
    }

    private func loadPublicRooms() async {
        do {
            publicRooms = try await ecosystem.musicRoomService.discoverPublicRooms()
        } catch {
            errorMessage = SocialErrorMessage.localized(error)
        }
    }

    private func createRoom() {
        let name = roomName.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = roomTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let room = try await ecosystem.musicRoomService.createRoom(
                    name: name,
                    topic: topic.isEmpty ? nil : topic,
                    visibility: visibility,
                    moderationEnabled: visibility == .public ? true : moderationEnabled
                )
                createdRooms.insert(room, at: 0)
                roomName = ""
                roomTopic = ""
                openSocial?(.musicRoomDetail(id: room.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func joinRoom(id: String) {
        guard !id.isEmpty else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                try await ecosystem.musicRoomService.joinRoom(roomId: id)
                openSocial?(.musicRoomDetail(id: id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

// MARK: - Music Room Detail View

struct SocialMusicRoomDetailView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial
    @Environment(\.dismiss) private var dismiss

    let roomId: String

    @State private var liveState: MusicRoomLiveState?
    @State private var messageInput = ""
    @State private var announcementTitle = ""
    @State private var announcementBody = ""
    @State private var showingAnnouncementSheet = false
    @State private var showingReportSheet = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var isOwner: Bool { liveState?.room.ownerUserId == socialCenter.currentUser?.uid }
    private var isModeratorOrOwner: Bool {
        guard let uid = socialCenter.currentUser?.uid,
              let member = liveState?.members.first(where: { $0.userId == uid }) else { return isOwner }
        return member.role == .owner || member.role == .moderator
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
                headerAndLiveActionsSection(state)
                pinnedSection(state)
                chatSection(state)
                linkedPlaylistsSection(state)
                membersSection(state)
                roomManagementSection(state)
            } else {
                Section {
                    ProgressView("Loading Music Room…")
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
        }
        .navigationTitle(liveState?.room.name ?? "Music Room")
        .navigationBarTitleDisplayMode(.inline)
        .task { await observeRoom() }
        .onDisappear {
            Task { await ecosystem.musicRoomService.stopObservingRoom(roomId: roomId) }
        }
        .sheet(isPresented: $showingAnnouncementSheet) {
            NavigationStack {
                Form {
                    TextField("Title", text: $announcementTitle)
                    TextField("Announcement", text: $announcementBody, axis: .vertical)
                        .lineLimit(3...6)
                }
                .navigationTitle("Post Announcement")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingAnnouncementSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Post") {
                            Task {
                                do {
                                    _ = try await ecosystem.musicRoomService.postAnnouncement(
                                        roomId: roomId,
                                        title: announcementTitle,
                                        body: announcementBody
                                    )
                                    announcementTitle = ""
                                    announcementBody = ""
                                    showingAnnouncementSheet = false
                                } catch {
                                    errorMessage = SocialErrorMessage.localized(error)
                                }
                            }
                        }
                        .disabled(announcementTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .sheet(isPresented: $showingReportSheet) {
            SocialReportSheet(targetType: .room, targetId: roomId)
        }
    }

    private func headerAndLiveActionsSection(_ state: MusicRoomLiveState) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.room.name).font(.title3.weight(.bold))
                if let topic = state.room.topic, !topic.isEmpty {
                    Text(topic).font(.subheadline).foregroundStyle(AppTheme.subtle)
                }
                Text("\(state.liveActivity.onlineCount) online · \(state.members.count) members")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textAccent)
            }

            if let activeSessionId = state.liveActivity.activeSessionId ?? state.room.activeSessionId {
                Button {
                    Task {
                        do {
                            let session = try await ecosystem.musicRoomService.joinActiveRoomSession(roomId: roomId)
                            openSocial?(.sharedPlaylistSession(id: session.id))
                        } catch {
                            openSocial?(.sharedPlaylistSession(id: activeSessionId))
                        }
                    }
                } label: {
                    Label("Join Live Shared Playlist", systemImage: "waveform.circle.fill")
                }
            } else {
                Button {
                    Task {
                        do {
                            let options = SharedPlaylistSessionOptions(name: "\(state.room.name) Session")
                            let session = try await ecosystem.musicRoomService.startSharedPlaylistSession(
                                inRoomId: roomId,
                                options: options,
                                initialTrack: player.current?.toSocialTrackRef()
                            )
                            openSocial?(.sharedPlaylistSession(id: session.id))
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label("Start Shared Playlist in Room", systemImage: "waveform.badge.plus")
                }
            }

            Button {
                Task {
                    do {
                        let session = try await ecosystem.musicRoomService.startGroupDiscovery(
                            inRoomId: roomId,
                            title: "\(state.room.name) Discovery"
                        )
                        openSocial?(.groupDiscoverySession(id: session.id))
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Start Group Discovery", systemImage: "sparkles.rectangle.stack")
            }
        }
    }

    @ViewBuilder
    private func pinnedSection(_ state: MusicRoomLiveState) -> some View {
        Section("Pinned & Announcements") {
            if isModeratorOrOwner {
                Button {
                    showingAnnouncementSheet = true
                } label: {
                    Label("Post Announcement", systemImage: "megaphone")
                }
            }
            if state.room.pinnedItems.isEmpty {
                Text("No pinned items yet.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(state.room.pinnedItems) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        if let subtitle = item.subtitle, !subtitle.isEmpty {
                            Text(subtitle).font(.caption).foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .contextMenu {
                        if isModeratorOrOwner {
                            Button(role: .destructive) {
                                Task { try? await ecosystem.musicRoomService.unpinItem(roomId: roomId, itemId: item.id) }
                            } label: {
                                Label("Unpin", systemImage: "pin.slash")
                            }
                        }
                    }
                }
            }
        }
    }

    private func chatSection(_ state: MusicRoomLiveState) -> some View {
        Section("Room Chat") {
            if state.messages.isEmpty {
                Text("No messages yet. Say hello!")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(state.messages.suffix(20)) { msg in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ecosystem.profileService.observedProfiles[msg.senderId]?.displayName ?? msg.senderId)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                        Text(msg.text ?? msg.attachment?.track?.title ?? "")
                            .font(.subheadline)
                    }
                }
            }

            HStack {
                TextField("Send message to room…", text: $messageInput)
                Button("Send") {
                    let text = messageInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    messageInput = ""
                    Task {
                        do {
                            _ = try await ecosystem.musicRoomService.sendMessage(roomId: roomId, text: text)
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
                .disabled(messageInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func linkedPlaylistsSection(_ state: MusicRoomLiveState) -> some View {
        Section("Shared Room Playlists") {
            if state.room.linkedPlaylistIds.isEmpty {
                Text("No playlists linked to this room yet.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(state.room.linkedPlaylistIds, id: \.self) { pid in
                    NavigationLink(value: SocialDestination.collaborativePlaylist(id: pid)) {
                        Label(pid, systemImage: "music.note.list")
                    }
                }
            }
        }
    }

    private func membersSection(_ state: MusicRoomLiveState) -> some View {
        Section("Members (\(state.members.count))") {
            ForEach(state.members) { member in
                let name = ecosystem.profileService.observedProfiles[member.userId]?.displayName ?? member.userId
                HStack {
                    Text(name)
                    Spacer()
                    Text(member.role.rawValue.capitalized)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .contextMenu {
                    if isModeratorOrOwner && member.userId != socialCenter.currentUser?.uid {
                        if isOwner {
                            Button {
                                Task {
                                    do {
                                        try await ecosystem.musicRoomService.transferOwnership(roomId: roomId, to: member.userId)
                                        statusMessage = "Ownership transferred."
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            } label: {
                                Label("Transfer Ownership", systemImage: "crown")
                            }
                        }
                        Button(role: .destructive) {
                            Task { try? await ecosystem.musicRoomService.removeMember(roomId: roomId, userId: member.userId) }
                        } label: {
                            Label("Remove Member", systemImage: "person.badge.minus")
                        }
                        Button(role: .destructive) {
                            Task { try? await ecosystem.musicRoomService.banMember(roomId: roomId, userId: member.userId) }
                        } label: {
                            Label("Ban Member", systemImage: "hand.raised.slash")
                        }
                    }
                }
            }
        }
    }

    private func roomManagementSection(_ state: MusicRoomLiveState) -> some View {
        Section("Room Options") {
            Button(role: .destructive) {
                showingReportSheet = true
            } label: {
                Label("Report Room", systemImage: "flag")
            }

            if isOwner {
                Button("Delete Room", role: .destructive) {
                    Task {
                        do {
                            try await ecosystem.musicRoomService.deleteRoom(roomId: roomId)
                            dismiss()
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
            } else {
                Button("Leave Room", role: .destructive) {
                    Task {
                        do {
                            try await ecosystem.musicRoomService.leaveRoom(roomId: roomId)
                            dismiss()
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
            }
        }
    }

    private func observeRoom() async {
        do {
            let stream = try await ecosystem.musicRoomService.observeRoom(roomId: roomId)
            for await state in stream {
                liveState = state
            }
        } catch {
            errorMessage = SocialErrorMessage.localized(error)
        }
    }
}

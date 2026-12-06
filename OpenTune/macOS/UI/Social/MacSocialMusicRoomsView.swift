import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialMusicRoomsView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer

    let onSelectSection: (MacSocialSection) -> Void

    @State private var selectedRoomId: String?
    @State private var liveState: MusicRoomLiveState?
    @State private var observeTask: Task<Void, Never>?
    @State private var publicRooms: [DiscoverableMusicRoom] = []
    @State private var isLoadingPublic = false

    @State private var showCreateSheet = false
    @State private var newRoomName = ""
    @State private var newRoomTopic = ""
    @State private var newRoomVisibility: MusicRoomVisibility = .friendsOnly
    @State private var newRoomModeration = true

    @State private var chatDraft = ""
    @State private var showAnnouncementSheet = false
    @State private var announcementTitle = ""
    @State private var announcementBody = ""
    @State private var showReportSheet = false
    @State private var reportReason: ModerationReport.Reason = .inappropriateContent
    @State private var reportDetails = ""

    private var roomService: MusicRoomService { socialCenter.ecosystem.musicRoomService }
    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }

    var body: some View {
        HSplitView {
            roomsSidebar
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)

            roomDetailView
                .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            handlePendingDeepLinkIfNeeded()
            Task { await refreshPublicRooms() }
        }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in handlePendingDeepLinkIfNeeded() }
        .onChange(of: selectedRoomId) { _, newId in observeRoom(newId) }
        .onDisappear {
            observeTask?.cancel()
            if let id = selectedRoomId {
                Task { await roomService.stopObservingRoom(roomId: id) }
            }
        }
        .sheet(isPresented: $showCreateSheet) { createRoomSheet }
        .sheet(isPresented: $showAnnouncementSheet) { announcementSheet }
        .sheet(isPresented: $showReportSheet) { reportRoomSheet }
    }

    // MARK: - Sidebar

    private var roomsSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Music Rooms")
                    .font(MacType.sectionHeading)
                Spacer()
                Button {
                    Task { await refreshPublicRooms() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(MacGlassButtonStyle())
                .help("Refresh Public Rooms")

                Button {
                    newRoomName = ""
                    newRoomTopic = ""
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(MacGlassButtonStyle())
                .help("Create Music Room")
            }
            .padding(MacSpacing.md)

            Divider()

            List(selection: $selectedRoomId) {
                if !socialCenter.trackedMusicRoomIds.isEmpty {
                    Section("Your Rooms") {
                        ForEach(socialCenter.trackedMusicRoomIds, id: \.self) { rid in
                            let label = liveState?.room.id == rid ? (liveState?.room.name ?? rid) : rid
                            Label(label, systemImage: "hifispeaker.2")
                                .tag(rid)
                        }
                    }
                }

                Section("Discover Public Rooms") {
                    if isLoadingPublic {
                        ProgressView().controlSize(.small)
                    } else if publicRooms.isEmpty {
                        Text("No public rooms discovered right now.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    } else {
                        ForEach(publicRooms) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.room.name)
                                    .font(MacType.songTitle)
                                if let topic = item.room.topic, !topic.isEmpty {
                                    Text(topic)
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                        .lineLimit(1)
                                }
                            }
                            .tag(item.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var roomDetailView: some View {
        if let state = liveState {
            let room = state.room
            let isOwner = room.ownerUserId == socialCenter.currentUser?.uid
            let isMember = room.memberIds.contains(socialCenter.currentUser?.uid ?? "")

            VStack(spacing: 0) {
                // Header
                HStack(alignment: .center, spacing: MacSpacing.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: MacSpacing.xs) {
                            Text(room.name)
                                .font(MacType.sectionHeading)
                            Text("\(state.liveActivity.onlineCount) online")
                                .font(.caption)
                                .foregroundStyle(MacTheme.success)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(MacTheme.success.opacity(0.12), in: Capsule())
                        }
                        if let topic = room.topic, !topic.isEmpty {
                            Text(topic)
                                .font(.caption)
                                .foregroundStyle(MacTheme.subtle)
                        }
                    }
                    Spacer()

                    HStack(spacing: MacSpacing.xs) {
                        if !isMember {
                            Button("Join Room") {
                                Task {
                                    do {
                                        try await roomService.joinRoom(roomId: room.id)
                                        socialCenter.rememberMusicRoomId(room.id)
                                        socialCenter.showStatusBanner("Joined \(room.name)")
                                    } catch {
                                        socialCenter.presentError(error)
                                    }
                                }
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                        }

                        if state.liveActivity.activeSessionId != nil {
                            Button("Join Shared Playlist") {
                                Task {
                                    do {
                                        _ = try await roomService.joinActiveRoomSession(roomId: room.id)
                                        onSelectSection(.sharedPlaylists)
                                    } catch {
                                        socialCenter.presentError(error)
                                    }
                                }
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                        } else {
                            Button("Host Shared Playlist") {
                                Task {
                                    do {
                                        let opts = SharedPlaylistSessionOptions(name: "\(room.name) Live")
                                        _ = try await roomService.startSharedPlaylistSession(
                                            inRoomId: room.id,
                                            options: opts,
                                            initialTrack: player.current?.asSocialTrackRef
                                        )
                                        onSelectSection(.sharedPlaylists)
                                    } catch {
                                        socialCenter.presentError(error)
                                    }
                                }
                            }
                            .buttonStyle(MacGlassButtonStyle())
                        }

                        Menu {
                            Button("Start Group Discovery") {
                                Task {
                                    do {
                                        _ = try await roomService.startGroupDiscovery(
                                            inRoomId: room.id,
                                            title: "\(room.name) Discovery"
                                        )
                                        onSelectSection(.groupDiscovery)
                                    } catch {
                                        socialCenter.presentError(error)
                                    }
                                }
                            }
                            Button("Post Announcement…") {
                                announcementTitle = ""
                                announcementBody = ""
                                showAnnouncementSheet = true
                            }
                            if let current = player.current {
                                Button("Pin Now Playing (\(current.title))") {
                                    Task {
                                        do {
                                            let item = PinnedRoomItem(
                                                kind: .track,
                                                title: current.title,
                                                subtitle: current.artist,
                                                track: current.asSocialTrackRef,
                                                pinnedByUserId: socialCenter.currentUser?.uid ?? ""
                                            )
                                            try await roomService.pinItem(roomId: room.id, item: item)
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("Report Room") { showReportSheet = true }
                            if isOwner {
                                Button("Delete Room", role: .destructive) {
                                    Task {
                                        do {
                                            try await roomService.deleteRoom(roomId: room.id)
                                            socialCenter.forgetMusicRoomId(room.id)
                                            selectedRoomId = nil
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                            } else if isMember {
                                Button("Leave Room", role: .destructive) {
                                    Task {
                                        try? await roomService.leaveRoom(roomId: room.id)
                                        socialCenter.forgetMusicRoomId(room.id)
                                        selectedRoomId = nil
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
                .padding(.horizontal, MacSpacing.md)
                .padding(.vertical, MacSpacing.sm)

                Divider()

                // Pinned Content
                if !room.pinnedItems.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: MacSpacing.sm) {
                            ForEach(room.pinnedItems) { item in
                                HStack(spacing: MacSpacing.xs) {
                                    Image(systemName: item.kind == .announcement ? "megaphone.fill" : "pin.fill")
                                        .foregroundStyle(MacTheme.accent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.caption.weight(.semibold))
                                        if let subtitle = item.subtitle, !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(MacTheme.subtle)
                                                .lineLimit(1)
                                        }
                                    }
                                    if let track = item.track {
                                        Button {
                                            player.play(track.asSong)
                                        } label: {
                                            Image(systemName: "play.circle.fill")
                                                .foregroundStyle(MacTheme.accent)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    if isOwner {
                                        Button {
                                            Task { try? await roomService.unpinItem(roomId: room.id, itemId: item.id) }
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.caption2)
                                                .foregroundStyle(MacTheme.subtle)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, MacSpacing.sm)
                                .padding(.vertical, MacSpacing.xs)
                                .macGlassCard(cornerRadius: MacRadius.sm)
                            }
                        }
                        .padding(.horizontal, MacSpacing.md)
                        .padding(.vertical, MacSpacing.xs)
                    }
                    Divider()
                }

                // Chat + Members Split
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: MacSpacing.xs) {
                                ForEach(state.messages) { msg in
                                    let sender = profileService.observedProfiles[msg.senderId]?.displayName ?? msg.senderId
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(sender)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(MacTheme.textAccent)
                                            Text(msg.createdAt.formatted(date: .omitted, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(MacTheme.subtle)
                                        }
                                        if let text = msg.text {
                                            Text(text)
                                                .font(.body)
                                        }
                                    }
                                    .padding(MacSpacing.xs)
                                    .macGlassCard(cornerRadius: MacRadius.sm)
                                }
                            }
                            .padding(MacSpacing.md)
                        }

                        Divider()

                        HStack(spacing: MacSpacing.xs) {
                            TextField("Message \(room.name)…", text: $chatDraft)
                                .textFieldStyle(.plain)
                                .padding(.horizontal, MacSpacing.sm)
                                .padding(.vertical, 7)
                                .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
                                .onSubmit { Task { await sendRoomMessage(roomId: room.id) } }

                            Button("Send") {
                                Task { await sendRoomMessage(roomId: room.id) }
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                            .disabled(chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(MacSpacing.sm)
                    }

                    Divider()

                    // Members Sidebar
                    VStack(alignment: .leading, spacing: MacSpacing.xs) {
                        Text("Members (\(state.members.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MacTheme.subtle)
                            .padding(.horizontal, MacSpacing.sm)
                            .padding(.top, MacSpacing.sm)

                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(state.members) { member in
                                    let name = profileService.observedProfiles[member.userId]?.displayName ?? member.userId
                                    HStack {
                                        Text(name)
                                            .font(.caption)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(member.role.rawValue.capitalized)
                                            .font(.caption2)
                                            .foregroundStyle(MacTheme.subtle)
                                    }
                                    .padding(.horizontal, MacSpacing.sm)
                                    .padding(.vertical, 4)
                                    .contextMenu {
                                        if isOwner && member.userId != room.ownerUserId {
                                            Button("Transfer Ownership") {
                                                Task { try? await roomService.transferOwnership(roomId: room.id, to: member.userId) }
                                            }
                                            Button("Remove Member", role: .destructive) {
                                                Task { try? await roomService.removeMember(roomId: room.id, userId: member.userId) }
                                            }
                                            Button("Ban Member", role: .destructive) {
                                                Task { try? await roomService.banMember(roomId: room.id, userId: member.userId) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: 200)
                }
            }
        } else {
            ContentUnavailableView(
                "Select a Music Room",
                systemImage: "hifispeaker.2",
                description: Text("Choose a room on the left or create a new persistent space for your music community.")
            )
        }
    }

    // MARK: - Sheets

    private var createRoomSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Create Music Room")
                .font(MacType.sectionHeading)
            TextField("Room Name", text: $newRoomName)
                .textFieldStyle(.roundedBorder)
            TextField("Topic (optional)", text: $newRoomTopic)
                .textFieldStyle(.roundedBorder)
            Picker("Visibility", selection: $newRoomVisibility) {
                Text("Friends Only").tag(MusicRoomVisibility.friendsOnly)
                Text("Public").tag(MusicRoomVisibility.public)
                Text("Private").tag(MusicRoomVisibility.private)
            }
            Toggle("Enable Moderation", isOn: $newRoomModeration)
            HStack {
                Spacer()
                Button("Cancel") { showCreateSheet = false }
                Button("Create Room") {
                    Task {
                        do {
                            let created = try await roomService.createRoom(
                                name: newRoomName.trimmingCharacters(in: .whitespacesAndNewlines),
                                topic: newRoomTopic.isEmpty ? nil : newRoomTopic,
                                visibility: newRoomVisibility,
                                moderationEnabled: newRoomVisibility == .public ? true : newRoomModeration
                            )
                            socialCenter.rememberMusicRoomId(created.id)
                            selectedRoomId = created.id
                            showCreateSheet = false
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(newRoomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 400)
    }

    private var announcementSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Post Room Announcement")
                .font(MacType.sectionHeading)
            TextField("Title", text: $announcementTitle)
                .textFieldStyle(.roundedBorder)
            TextField("Announcement body", text: $announcementBody)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { showAnnouncementSheet = false }
                Button("Post") {
                    guard let rid = selectedRoomId else { return }
                    Task {
                        do {
                            _ = try await roomService.postAnnouncement(
                                roomId: rid,
                                title: announcementTitle,
                                body: announcementBody
                            )
                            showAnnouncementSheet = false
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(announcementTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 400)
    }

    private var reportRoomSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Report Music Room")
                .font(MacType.sectionHeading)
            Picker("Reason", selection: $reportReason) {
                ForEach(ModerationReport.Reason.allCases, id: \.self) { reason in
                    Text(reason.rawValue.capitalized).tag(reason)
                }
            }
            TextField("Details (optional)", text: $reportDetails)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { showReportSheet = false }
                Button("Submit Report", role: .destructive) {
                    guard let rid = selectedRoomId else { return }
                    Task {
                        do {
                            _ = try await roomService.reportRoom(
                                roomId: rid,
                                reason: reportReason,
                                details: reportDetails.isEmpty ? nil : reportDetails
                            )
                            socialCenter.showStatusBanner("Room report submitted")
                            showReportSheet = false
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
        if case .musicRoom(let rid) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            socialCenter.rememberMusicRoomId(rid)
            selectedRoomId = rid
        }
    }

    private func refreshPublicRooms() async {
        isLoadingPublic = true
        defer { isLoadingPublic = false }
        if let rooms = try? await roomService.discoverPublicRooms() {
            publicRooms = rooms
        }
    }

    private func observeRoom(_ roomId: String?) {
        observeTask?.cancel()
        liveState = nil
        guard let roomId else { return }
        observeTask = Task { @MainActor in
            do {
                let stream = try await roomService.observeRoom(roomId: roomId)
                for await state in stream {
                    guard !Task.isCancelled else { break }
                    self.liveState = state
                }
            } catch {
                socialCenter.presentError(error)
            }
        }
    }

    private func sendRoomMessage(roomId: String) async {
        let trimmed = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        chatDraft = ""
        do {
            _ = try await roomService.sendMessage(roomId: roomId, text: trimmed)
        } catch {
            socialCenter.presentError(error)
        }
    }
}

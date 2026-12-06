import AppKit
import OpenAuthKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI

// MARK: - Root Container

struct MacSocialRootContainer: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter

    let section: MacSocialSection
    let onSelectSection: (MacSocialSection) -> Void

    var body: some View {
        OpenAuthGate(featureName: section.title, systemImage: section.systemImage) {
            VStack(spacing: 0) {
                MacSocialInlineBanners()

                Group {
                    switch section {
                    case .hub:
                        MacSocialHubView(onSelectSection: onSelectSection)
                    case .friends:
                        MacSocialFriendsView(onSelectSection: onSelectSection)
                    case .messages:
                        MacSocialMessagesView()
                    case .sharedPlaylists:
                        MacSocialSharedPlaylistsView()
                    case .collaborativePlaylists:
                        MacSocialCollaborativePlaylistsView()
                    case .blend:
                        MacSocialBlendView()
                    case .musicRooms:
                        MacSocialMusicRoomsView(onSelectSection: onSelectSection)
                    case .groupDiscovery:
                        MacSocialGroupDiscoveryView()
                    case .musicDrop:
                        MacSocialMusicDropView()
                    case .invitations:
                        MacSocialInvitationsView(onSelectSection: onSelectSection)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert(
            "Social Action Needed",
            isPresented: Binding(
                get: { socialCenter.inlineErrorMessage != nil },
                set: { if !$0 { socialCenter.inlineErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                socialCenter.inlineErrorMessage = nil
            }
        } message: {
            Text(socialCenter.inlineErrorMessage ?? "")
        }
    }
}

// MARK: - Shared Reusable Social Components

struct MacSocialInlineBanners: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter

    var body: some View {
        VStack(spacing: MacSpacing.xs) {
            if let status = socialCenter.statusBannerMessage {
                HStack(spacing: MacSpacing.xs) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(MacTheme.success)
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.primaryText)
                    Spacer()
                    Button {
                        socialCenter.statusBannerMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, MacSpacing.md)
                .padding(.vertical, MacSpacing.xs)
                .macGlassCard(cornerRadius: MacRadius.sm, tint: MacTheme.success.opacity(0.14))
                .padding(.horizontal, MacSpacing.lg)
                .padding(.top, MacSpacing.sm)
            }
        }
    }
}

struct MacSocialHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    init(
        title: String,
        subtitle: String,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: MacSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(MacType.pageTitle)
                    .foregroundStyle(MacTheme.primaryText)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
            }
            Spacer()
            trailing()
        }
    }
}

struct MacSocialAvatarView: View {
    let url: URL?
    let name: String
    var size: CGFloat = 40

    private var initials: String {
        let parts = name.split(separator: " ")
        let letters = parts.prefix(2).compactMap { $0.first.map(String.init) }.joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    var body: some View {
        if let url {
            MacArtworkImage(url: url.absoluteString, size: size, cornerRadius: size / 2)
        } else {
            ZStack {
                Circle()
                    .fill(MacTheme.accent.opacity(0.18))
                Text(initials)
                    .font(.system(size: max(11, size * 0.36), weight: .semibold))
                    .foregroundStyle(MacTheme.textAccent)
            }
            .frame(width: size, height: size)
        }
    }
}

struct MacSocialQRCodeView: View {
    let cgImage: CGImage?
    let caption: String
    let shareURL: URL?

    var body: some View {
        VStack(spacing: MacSpacing.sm) {
            if let cgImage {
                let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 220, height: 220))
                Image(nsImage: nsImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 200, height: 200)
                    .padding(MacSpacing.sm)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: MacRadius.md, style: .continuous))
            } else {
                ContentUnavailableView("QR Unavailable", systemImage: "qrcode")
                    .frame(width: 200, height: 200)
            }

            Text(caption)
                .font(.caption)
                .foregroundStyle(MacTheme.subtle)
                .multilineTextAlignment(.center)

            if let shareURL {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shareURL.absoluteString, forType: .string)
                } label: {
                    Label("Copy Link", systemImage: "doc.on.doc")
                }
                .buttonStyle(MacGlassButtonStyle())
            }
        }
        .padding(MacSpacing.lg)
    }
}

// MARK: - Track Picker Sheet (Library + Real Catalog Search)

struct MacSocialTrackPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MacLibrary

    let title: String
    let onSelect: (SocialTrackRef) -> Void

    @State private var query = ""
    @State private var catalogResults: [Song] = []
    @State private var isSearching = false

    private var filteredLibrary: [Song] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array((library.recent + library.liked).prefix(30)) }
        return library.allLibrarySongs.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.artist.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Close") { dismiss() }
            }
            .padding(MacSpacing.md)

            HStack(spacing: MacSpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(MacTheme.subtle)
                TextField("Search library or catalog…", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        Task { await searchCatalog() }
                    }
                if isSearching {
                    ProgressView().controlSize(.small)
                } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Search Catalog") {
                        Task { await searchCatalog() }
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }
            }
            .padding(.horizontal, MacSpacing.sm)
            .padding(.vertical, 7)
            .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
            .padding(.horizontal, MacSpacing.md)
            .padding(.bottom, MacSpacing.sm)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: MacSpacing.xs) {
                    if !catalogResults.isEmpty {
                        Text("Catalog Results")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MacTheme.subtle)
                            .padding(.horizontal, MacSpacing.md)
                            .padding(.top, MacSpacing.sm)

                        ForEach(catalogResults) { song in
                            pickerRow(song)
                        }
                    }

                    Text("From Your Library")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MacTheme.subtle)
                        .padding(.horizontal, MacSpacing.md)
                        .padding(.top, MacSpacing.sm)

                    if filteredLibrary.isEmpty {
                        Text("No matching songs in your library. Press Return to search the catalog.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                            .padding(.horizontal, MacSpacing.md)
                            .padding(.vertical, MacSpacing.sm)
                    } else {
                        ForEach(filteredLibrary) { song in
                            pickerRow(song)
                        }
                    }
                }
                .padding(.bottom, MacSpacing.md)
            }
        }
        .frame(width: 480, height: 520)
    }

    private func pickerRow(_ song: Song) -> some View {
        Button {
            onSelect(song.asSocialTrackRef)
            dismiss()
        } label: {
            HStack(spacing: MacSpacing.sm) {
                MacArtworkImage(url: song.thumbnailUrl, size: 38, cornerRadius: MacRadius.xs)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(MacType.songTitle)
                        .foregroundStyle(MacTheme.primaryText)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(MacType.artist)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(MacTheme.accent)
            }
            .padding(.horizontal, MacSpacing.md)
            .padding(.vertical, MacSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func searchCatalog() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        if let (results, _) = try? await MusicCatalogSearch.shared.page(
            trimmed,
            params: MusicCatalogSearch.songsParams,
            retry: .none
        ) {
            catalogResults = Array(MusicCatalogSearch.songs(from: results).prefix(20))
        }
    }
}

// MARK: - Share Composer Sheet (Messages / Music Drop)

enum MacSocialShareItem: Identifiable {
    case song(Song)
    case playlist(LocalPlaylist)

    var id: String {
        switch self {
        case .song(let song): return "song:\(song.videoId)"
        case .playlist(let playlist): return "playlist:\(playlist.id)"
        }
    }

    var title: String {
        switch self {
        case .song(let song): return song.title
        case .playlist(let playlist): return playlist.name
        }
    }

    var subtitle: String {
        switch self {
        case .song(let song): return song.artist
        case .playlist(let playlist): return "\(playlist.songs.count) songs"
        }
    }
}

enum MacSocialShareMode: String, Identifiable {
    case messages = "Send in Messages"
    case musicDrop = "Send with Music Drop"

    var id: String { rawValue }
}

struct MacSocialShareComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var socialCenter: MacSocialCenter

    let item: MacSocialShareItem
    let mode: MacSocialShareMode

    @State private var note = ""
    @State private var isSending = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text(mode.rawValue)
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Close") { dismiss() }
            }

            HStack(spacing: MacSpacing.sm) {
                Image(systemName: isSong ? "music.note" : "music.note.list")
                    .font(.title2)
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 40, height: 40)
                    .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: MacRadius.sm))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(MacType.cardTitle)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
                Spacer()
            }
            .padding(MacSpacing.sm)
            .macGlassCard(cornerRadius: MacRadius.sm)

            TextField("Optional note…", text: $note)
                .textFieldStyle(.roundedBorder)

            Divider()

            if mode == .messages {
                messagesTargetList
            } else {
                musicDropTargetList
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 460, height: 460)
        .onAppear {
            if mode == .musicDrop && !socialCenter.ecosystem.musicDropService.isBrowsing {
                socialCenter.ecosystem.musicDropService.startBrowsing()
            }
        }
    }

    private var isSong: Bool {
        if case .song = item { return true }
        return false
    }

    private var messagesTargetList: some View {
        let conversations = socialCenter.ecosystem.messagingService.conversations
        let friends = socialCenter.ecosystem.friendshipService.friendships
        return ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                if !conversations.isEmpty {
                    Text("Conversations")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MacTheme.subtle)
                    ForEach(conversations) { conv in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(conv.title ?? "Conversation")
                                    .font(MacType.songTitle)
                                if let preview = conv.lastMessagePreview {
                                    Text(preview)
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Button("Send") {
                                Task { await sendToConversation(conv.id) }
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                            .disabled(isSending)
                        }
                        .padding(MacSpacing.xs)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                    }
                }

                if !friends.isEmpty {
                    Text("Friends")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MacTheme.subtle)
                        .padding(.top, MacSpacing.xs)
                    ForEach(friends) { friendship in
                        let profile = socialCenter.ecosystem.profileService.observedProfiles[friendship.friendUserId]
                        let displayName = friendship.nickname ?? profile?.displayName ?? friendship.friendUserId
                        HStack {
                            MacSocialAvatarView(url: profile?.avatarURL, name: displayName, size: 30)
                            Text(displayName)
                                .font(MacType.songTitle)
                            Spacer()
                            Button("Send") {
                                Task { await sendToFriend(friendship.friendUserId) }
                            }
                            .buttonStyle(MacGlassButtonStyle())
                            .disabled(isSending)
                        }
                        .padding(MacSpacing.xs)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                    }
                }

                if conversations.isEmpty && friends.isEmpty {
                    ContentUnavailableView(
                        "No Conversations Yet",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Sign in and add friends to send songs and playlists directly in Messages.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 160)
                }
            }
        }
    }

    private var musicDropTargetList: some View {
        let peers = socialCenter.ecosystem.musicDropService.nearbyPeers
        return ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                if peers.isEmpty {
                    ContentUnavailableView(
                        "Looking for Nearby Devices…",
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text("Ask a nearby listener to open Music Drop and set discoverability to Friends Only or Everyone Nearby.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    ForEach(peers) { peer in
                        HStack {
                            MacSocialAvatarView(url: nil, name: peer.displayName, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.displayName)
                                    .font(MacType.songTitle)
                                if let username = peer.username {
                                    Text("@\(username)")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                            }
                            Spacer()
                            Button("Drop") {
                                Task { await sendViaMusicDrop(to: peer) }
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                            .disabled(isSending)
                        }
                        .padding(MacSpacing.xs)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                    }
                }
            }
        }
    }

    private func sendToFriend(_ userId: String) async {
        isSending = true
        defer { isSending = false }
        do {
            let conv = try await socialCenter.ecosystem.messagingService.createOrGetDirectConversation(with: userId)
            await sendToConversation(conv.id)
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func sendToConversation(_ conversationId: String) async {
        isSending = true
        defer { isSending = false }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let draft: OutgoingMessageDraft
            switch item {
            case .song(let song):
                draft = OutgoingMessageDraft(
                    kind: .song,
                    text: trimmedNote.isEmpty ? "Shared \(song.title)" : trimmedNote,
                    track: song.asSocialTrackRef
                )
            case .playlist(let playlist):
                draft = OutgoingMessageDraft(
                    kind: .playlist,
                    text: trimmedNote.isEmpty ? "Shared playlist \(playlist.name)" : trimmedNote,
                    entityId: playlist.id,
                    entityTitle: playlist.name
                )
            }
            _ = try await socialCenter.ecosystem.messagingService.sendMessage(in: conversationId, draft: draft)
            socialCenter.showStatusBanner("Sent \"\(item.title)\" in Messages")
            dismiss()
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func sendViaMusicDrop(to peer: NearbyPeer) async {
        isSending = true
        defer { isSending = false }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch item {
            case .song(let song):
                _ = try await socialCenter.ecosystem.musicDropService.sendSong(
                    song.asSocialTrackRef,
                    to: peer,
                    note: trimmedNote.isEmpty ? nil : trimmedNote
                )
            case .playlist(let playlist):
                _ = try await socialCenter.ecosystem.musicDropService.sendPlaylist(
                    title: playlist.name,
                    tracks: playlist.songs.map(\.asSocialTrackRef),
                    to: peer,
                    note: trimmedNote.isEmpty ? nil : trimmedNote
                )
            }
            socialCenter.showStatusBanner("Sent \"\(item.title)\" to \(peer.displayName)")
            dismiss()
        } catch {
            socialCenter.presentError(error)
        }
    }
}

// MARK: - Social Hub View

struct MacSocialHubView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer

    let onSelectSection: (MacSocialSection) -> Void

    @State private var showAccountBoard = false
    @State private var showProfileEditor = false
    @State private var editDisplayName = ""
    @State private var editBio = ""
    @State private var editUsername = ""
    @State private var editGenres = ""

    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }
    private var friendshipService: FriendshipService { socialCenter.ecosystem.friendshipService }
    private var invitationService: InvitationService { socialCenter.ecosystem.invitationService }
    private var notificationService: SocialNotificationService { socialCenter.ecosystem.notificationService }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                MacSocialHeader(
                    title: "Social Hub",
                    subtitle: "Connect with friends, listen together in Shared Playlists, and discover music."
                ) {
                    Button {
                        MacSettingsRouter.open(.social)
                    } label: {
                        Label("Social Settings", systemImage: "gearshape")
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }

                if socialCenter.hasActiveSharedSession {
                    activeSessionBanner
                }

                accountCard

                friendsListeningActivitySection

                invitationsAndNotificationsSummary

                quickNavigationGrid
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .sheet(isPresented: $showProfileEditor) {
            profileEditorSheet
        }
        .sheet(isPresented: $showAccountBoard) {
            OpenTuneAccountBoard(featureContext: "Social Hub")
        }
    }

    // MARK: - Active Session Banner

    private var activeSessionBanner: some View {
        HStack(spacing: MacSpacing.md) {
            Image(systemName: socialCenter.ecosystem.sharePlayService.isSharePlayActive ? "shareplay" : "waveform.badge.plus")
                .font(.title2)
                .foregroundStyle(MacTheme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(socialCenter.ecosystem.sharePlayService.isSharePlayActive ? "SharePlay Active" : "Shared Playlist Live")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(MacTheme.textAccent)
                Text(socialCenter.activeSessionTitle ?? "Listening Session")
                    .font(MacType.cardTitle)
                if let session = socialCenter.sharedPlaylistState.session {
                    Text("\(session.participants.count) participants · Join Code \(session.joinCode)")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
            }

            Spacer()

            Button("Open Session") {
                onSelectSection(.sharedPlaylists)
            }
            .buttonStyle(MacGlassButtonStyle(prominent: true))
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md, tint: MacTheme.accent.opacity(0.14))
    }

    // MARK: - Account Card

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            if let authUser = authManager.currentUser {
                let socialUser = socialCenter.currentUser
                let profile = profileService.currentProfile
                let displayName = profile?.displayName ?? authUser.displayName
                HStack(spacing: MacSpacing.md) {
                    MacSocialAvatarView(
                        url: profile?.avatarURL ?? authUser.pictureURL ?? socialUser?.photoURL,
                        name: displayName,
                        size: 56
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName)
                            .font(MacType.sectionHeading)

                        if let username = profile?.username, !username.isEmpty {
                            Text("@\(username)")
                                .font(.subheadline)
                                .foregroundStyle(MacTheme.textAccent)
                        } else if let email = authUser.email ?? socialUser?.email, !email.isEmpty {
                            Text(email)
                                .font(.subheadline)
                                .foregroundStyle(MacTheme.subtle)
                        }

                        if let bio = profile?.bio, !bio.isEmpty {
                            Text(bio)
                                .font(.caption)
                                .foregroundStyle(MacTheme.subtle)
                                .lineLimit(2)
                        }
                    }

                    Spacer()

                    HStack(spacing: MacSpacing.xs) {
                        Button("Edit Profile") {
                            editDisplayName = profile?.displayName ?? authUser.displayName
                            editBio = profile?.bio ?? ""
                            editUsername = profile?.username ?? ""
                            editGenres = (profile?.favoriteGenres ?? []).joined(separator: ", ")
                            showProfileEditor = true
                        }
                        .buttonStyle(MacGlassButtonStyle())

                        Button("Sign Out", role: .destructive) {
                            Task {
                                await authManager.signOut()
                                socialCenter.showStatusBanner("Signed out")
                            }
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                }
            } else {
                HStack(spacing: MacSpacing.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("OpenTunes Account")
                            .font(MacType.sectionHeading)
                        Text("Sign in or create an account to share playlists, listen live in Shared Playlists, blend tastes, and message friends.")
                            .font(.subheadline)
                            .foregroundStyle(MacTheme.subtle)
                    }
                    Spacer()
                    Button("Sign In or Create Account") {
                        showAccountBoard = true
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))
                }
            }
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    // MARK: - Friends Listening Activity

    private var friendsListeningActivitySection: some View {
        let activeFriends = friendshipService.friendships.compactMap { friendship -> (Friendship, ListeningStatusSnapshot)? in
            guard let status = socialCenter.friendListeningStatuses[friendship.friendUserId]
                ?? socialCenter.ecosystem.presenceService.friendPresences[friendship.friendUserId]?.listeningStatus,
                  status.track != nil else {
                return nil
            }
            return (friendship, status)
        }

        return VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text("Friends Listening Activity")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("All Friends") {
                    onSelectSection(.friends)
                }
                .buttonStyle(.plain)
                .foregroundStyle(MacTheme.textAccent)
            }

            if activeFriends.isEmpty {
                HStack(spacing: MacSpacing.sm) {
                    Image(systemName: "headphones")
                        .font(.title3)
                        .foregroundStyle(MacTheme.subtle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No friends are sharing live listening activity right now.")
                            .font(.subheadline)
                            .foregroundStyle(MacTheme.primaryText)
                        Text("When friends opt in to Listening Status, you can see what they're playing and Listen Along.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                    Spacer()
                }
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                LazyVStack(spacing: MacSpacing.xs) {
                    ForEach(activeFriends, id: \.0.id) { friendship, status in
                        let profile = profileService.observedProfiles[friendship.friendUserId]
                        let name = friendship.nickname ?? profile?.displayName ?? friendship.friendUserId
                        HStack(spacing: MacSpacing.sm) {
                            MacSocialAvatarView(url: profile?.avatarURL, name: name, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(MacType.songTitle)
                                if let track = status.track {
                                    Text("\(track.title) — \(track.artist)")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if status.isPlaying {
                                MacLiveEqualizerView(isAnimating: true, color: MacTheme.accent, barWidth: 2, maxHeight: 12)
                            }
                            Button("Listen Along") {
                                Task {
                                    do {
                                        _ = try await socialCenter.ecosystem.listenAlongService.requestListenAlong(
                                            hostUserId: friendship.friendUserId,
                                            statusSnapshot: status,
                                            mode: .readOnlyListener
                                        )
                                        socialCenter.showStatusBanner("Listening along with \(name)")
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

    // MARK: - Invitations & Notifications Summary

    private var invitationsAndNotificationsSummary: some View {
        let pendingInvites = invitationService.incomingInvitations.filter { $0.status == .pending }
        let unreadNotes = notificationService.notifications.filter { !$0.isRead }

        return HStack(spacing: MacSpacing.md) {
            VStack(alignment: .leading, spacing: MacSpacing.xs) {
                HStack {
                    Label("Invitations", systemImage: "envelope.badge")
                        .font(MacType.cardTitle)
                    Spacer()
                    Text("\(pendingInvites.count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(MacTheme.elevatedSurface, in: Capsule())
                }
                Text(pendingInvites.isEmpty ? "No pending invitations." : "\(pendingInvites.count) pending invitation(s) waiting for your response.")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                Button("Open Invitations") {
                    onSelectSection(.invitations)
                }
                .buttonStyle(MacGlassButtonStyle())
                .padding(.top, MacSpacing.xxs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.md)

            VStack(alignment: .leading, spacing: MacSpacing.xs) {
                HStack {
                    Label("Notifications", systemImage: "bell.badge")
                        .font(MacType.cardTitle)
                    Spacer()
                    Text("\(unreadNotes.count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(MacTheme.elevatedSurface, in: Capsule())
                }
                Text(unreadNotes.isEmpty ? "You're all caught up." : "\(unreadNotes.count) unread notification(s).")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                Button("View Inbox") {
                    onSelectSection(.invitations)
                }
                .buttonStyle(MacGlassButtonStyle())
                .padding(.top, MacSpacing.xxs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.md)
        }
    }

    // MARK: - Quick Navigation Grid

    private var quickNavigationGrid: some View {
        let sections = MacSocialSection.allCases.filter { $0 != .hub }
        let columns = [GridItem(.adaptive(minimum: 210), spacing: MacSpacing.sm)]

        return VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Explore Social")
                .font(MacType.sectionHeading)

            LazyVGrid(columns: columns, spacing: MacSpacing.sm) {
                ForEach(sections) { section in
                    Button {
                        onSelectSection(section)
                    } label: {
                        HStack(spacing: MacSpacing.sm) {
                            Image(systemName: section.systemImage)
                                .font(.title3)
                                .foregroundStyle(MacTheme.accent)
                                .frame(width: 34, height: 34)
                                .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: MacRadius.sm))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.rawValue)
                                    .font(MacType.cardTitle)
                                    .foregroundStyle(MacTheme.primaryText)
                                Text(section.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(MacSpacing.sm)
                        .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Profile Editor Sheet

    private var profileEditorSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text("Edit Social Profile")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Cancel") { showProfileEditor = false }
            }

            Form {
                TextField("Display Name", text: $editDisplayName)
                TextField("Username (without @)", text: $editUsername)
                TextField("Bio", text: $editBio)
                TextField("Favorite Genres (comma-separated)", text: $editGenres)
            }
            .formStyle(.grouped)

            HStack {
                Button("Reserve Username") {
                    Task {
                        do {
                            let reserved = try await profileService.reserveUsername(editUsername)
                            socialCenter.showStatusBanner("Reserved @\(reserved)")
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle())
                .disabled(editUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Button("Save Profile") {
                    Task { await saveProfile() }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 440, height: 340)
    }

    // MARK: - Profile Actions

    private func saveProfile() async {
        let genres = editGenres
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        do {
            if profileService.currentProfile == nil {
                _ = try await profileService.createProfile(
                    username: editUsername.trimmingCharacters(in: .whitespacesAndNewlines),
                    displayName: editDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
                    bio: editBio.isEmpty ? nil : editBio,
                    favoriteGenres: genres
                )
            } else {
                _ = try await profileService.updateProfile(
                    UserProfileUpdate(
                        displayName: editDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
                        bio: editBio,
                        favoriteGenres: genres
                    )
                )
            }
            showProfileEditor = false
            socialCenter.showStatusBanner("Profile saved")
        } catch {
            socialCenter.presentError(error)
        }
    }
}

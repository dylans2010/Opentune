import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialMessagesView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var library: MacLibrary

    @State private var selectedConversationId: String?
    @State private var messageDraft = ""
    @State private var replyToMessage: SocialMessage?
    @State private var editingMessage: SocialMessage?
    @State private var editDraftText = ""
    @State private var hasMoreOlder = true
    @State private var isLoadingOlder = false

    @State private var showNewChatSheet = false
    @State private var newGroupTitle = ""
    @State private var selectedFriendIds: Set<String> = []
    @State private var showTrackPicker = false
    @State private var showPlaylistPicker = false

    private let quickEmojis = ["❤️", "🔥", "🎵", "👏", "😂", "🙌"]

    private var messagingService: MessagingService { socialCenter.ecosystem.messagingService }
    private var friendshipService: FriendshipService { socialCenter.ecosystem.friendshipService }
    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }

    private var selectedConversation: Conversation? {
        messagingService.conversations.first(where: { $0.id == selectedConversationId })
            ?? messagingService.messageRequests.first(where: { $0.id == selectedConversationId })
    }

    var body: some View {
        HSplitView {
            conversationSidebar
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)

            threadDetailView
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            handlePendingDeepLinkIfNeeded()
        }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in
            handlePendingDeepLinkIfNeeded()
        }
        .onChange(of: selectedConversationId) { _, newId in
            Task { await openConversation(newId) }
        }
        .sheet(isPresented: $showNewChatSheet) {
            newConversationSheet
        }
        .sheet(isPresented: $showTrackPicker) {
            MacSocialTrackPickerSheet(title: "Send Song in Messages") { track in
                Task { await sendTrackCard(track) }
            }
        }
        .sheet(isPresented: $showPlaylistPicker) {
            playlistAttachmentSheet
        }
        .alert("Edit Message", isPresented: Binding(
            get: { editingMessage != nil },
            set: { if !$0 { editingMessage = nil } }
        )) {
            TextField("Message", text: $editDraftText)
            Button("Cancel", role: .cancel) { editingMessage = nil }
            Button("Save") {
                guard let msg = editingMessage else { return }
                Task {
                    do {
                        try await messagingService.editMessage(
                            in: msg.conversationId,
                            messageId: msg.id,
                            newText: editDraftText
                        )
                    } catch {
                        socialCenter.presentError(error)
                    }
                    editingMessage = nil
                }
            }
        }
    }

    // MARK: - Left Conversation List

    private var conversationSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Messages")
                    .font(MacType.sectionHeading)
                Spacer()
                if !messagingService.pendingOutboxMessages.isEmpty {
                    Button {
                        Task { await messagingService.flushPendingOutbox() }
                    } label: {
                        Label("\(messagingService.pendingOutboxMessages.count)", systemImage: "arrow.clockwise.circle")
                            .font(.caption)
                    }
                    .buttonStyle(MacGlassButtonStyle())
                    .help("Retry pending offline messages")
                }
                Button {
                    selectedFriendIds.removeAll()
                    newGroupTitle = ""
                    showNewChatSheet = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(MacGlassButtonStyle())
                .help("New Conversation")
            }
            .padding(MacSpacing.md)

            Divider()

            List(selection: $selectedConversationId) {
                if !messagingService.messageRequests.isEmpty {
                    Section("Message Requests (\(messagingService.messageRequests.count))") {
                        ForEach(messagingService.messageRequests) { conv in
                            conversationRow(conv, isRequest: true)
                                .tag(conv.id)
                        }
                    }
                }

                Section("Conversations") {
                    if messagingService.conversations.isEmpty {
                        Text("No conversations yet.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    } else {
                        ForEach(messagingService.conversations) { conv in
                            conversationRow(conv, isRequest: false)
                                .tag(conv.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func conversationRow(_ conv: Conversation, isRequest: Bool) -> some View {
        let title = conversationDisplayTitle(conv)
        return HStack(spacing: MacSpacing.xs) {
            MacSocialAvatarView(url: conv.avatarURL, name: title, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title)
                        .font(MacType.songTitle)
                        .lineLimit(1)
                    Spacer()
                    if conv.unreadCount > 0 {
                        Text("\(conv.unreadCount)")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(MacTheme.accent, in: Capsule())
                    }
                }
                if let preview = conv.lastMessagePreview {
                    Text(preview)
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            if isRequest {
                Button("Accept Request") {
                    Task {
                        do {
                            try await messagingService.acceptMessageRequest(conversationId: conv.id)
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                Button("Decline Request", role: .destructive) {
                    Task {
                        do {
                            try await messagingService.declineMessageRequest(conversationId: conv.id)
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
            } else {
                Button("Mute") {
                    Task { try? await messagingService.setMuted(true, for: conv.id) }
                }
                Button("Archive") {
                    Task { try? await messagingService.setArchived(true, for: conv.id) }
                }
            }
        }
    }

    // MARK: - Right Thread View

    @ViewBuilder
    private var threadDetailView: some View {
        if let conversation = selectedConversation {
            VStack(spacing: 0) {
                threadHeader(conversation)
                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: MacSpacing.sm) {
                        if hasMoreOlder && !messagingService.activeMessages.isEmpty {
                            HStack {
                                Spacer()
                                Button(isLoadingOlder ? "Loading…" : "Load Older Messages") {
                                    Task { await loadOlder(in: conversation.id) }
                                }
                                .buttonStyle(MacGlassButtonStyle())
                                .disabled(isLoadingOlder)
                                Spacer()
                            }
                            .padding(.top, MacSpacing.sm)
                        }

                        ForEach(messagingService.activeMessages) { message in
                            messageBubble(message)
                        }

                        if let typing = messagingService.typingUserIdsByConversation[conversation.id],
                           !typing.isEmpty {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Typing…")
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                            }
                            .padding(.horizontal, MacSpacing.md)
                        }
                    }
                    .padding(MacSpacing.md)
                }

                Divider()
                composerBar(for: conversation)
            }
        } else {
            ContentUnavailableView(
                "Select a Conversation",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Choose a direct or group thread on the left, or start a new conversation.")
            )
        }
    }

    private func threadHeader(_ conversation: Conversation) -> some View {
        HStack(spacing: MacSpacing.sm) {
            let title = conversationDisplayTitle(conversation)
            MacSocialAvatarView(url: conversation.avatarURL, name: title, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(MacType.cardTitle)
                Text("\(conversation.memberIds.count) participants")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
            }
            Spacer()

            if messagingService.messageRequests.contains(where: { $0.id == conversation.id }) {
                Button("Accept") {
                    Task {
                        do {
                            try await messagingService.acceptMessageRequest(conversationId: conversation.id)
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))

                Button("Decline", role: .destructive) {
                    Task {
                        do {
                            try await messagingService.declineMessageRequest(conversationId: conversation.id)
                            selectedConversationId = nil
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle())
            }
        }
        .padding(.horizontal, MacSpacing.md)
        .padding(.vertical, MacSpacing.sm)
    }

    private func messageBubble(_ message: SocialMessage) -> some View {
        let isMine = message.senderId == socialCenter.currentUser?.uid
        let senderName = profileService.observedProfiles[message.senderId]?.displayName ?? message.senderId

        return HStack {
            if isMine { Spacer(minLength: 60) }

            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                if !isMine {
                    Text(senderName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MacTheme.subtle)
                }

                if let replyId = message.replyToMessageId,
                   let original = messagingService.activeMessages.first(where: { $0.id == replyId }) {
                    Text("Replying to: \(original.text ?? "Shared item")")
                        .font(.caption2)
                        .foregroundStyle(MacTheme.subtle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MacTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: MacSpacing.xs) {
                    if message.deletedAt != nil {
                        Text("Message deleted")
                            .font(.callout.italic())
                            .foregroundStyle(MacTheme.subtle)
                    } else {
                        if let attachment = message.attachment {
                            attachmentCard(attachment, type: message.type)
                        }
                        if let text = message.text, !text.isEmpty {
                            Text(text)
                                .font(.body)
                                .foregroundStyle(MacTheme.primaryText)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(MacTheme.subtle)
                        if message.editedAt != nil {
                            Text("Edited")
                                .font(.caption2)
                                .foregroundStyle(MacTheme.subtle)
                        }
                        if message.deliveryState == .failed {
                            Button("Retry") {
                                Task { await messagingService.flushPendingOutbox() }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(MacTheme.destructive)
                            .buttonStyle(.plain)
                        } else if message.deliveryState == .pending {
                            Text("Sending…")
                                .font(.caption2)
                                .foregroundStyle(MacTheme.subtle)
                        }
                    }
                }
                .padding(MacSpacing.sm)
                .macGlassCard(
                    cornerRadius: MacRadius.md,
                    tint: isMine ? MacTheme.accent.opacity(0.16) : nil
                )
                .contextMenu {
                    Button("Reply") {
                        replyToMessage = message
                    }
                    Menu("React") {
                        ForEach(quickEmojis, id: \.self) { emoji in
                            Button(emoji) {
                                Task {
                                    try? await messagingService.toggleReaction(
                                        emoji: emoji,
                                        in: message.conversationId,
                                        messageId: message.id
                                    )
                                }
                            }
                        }
                    }
                    if isMine && message.deletedAt == nil {
                        Divider()
                        Button("Edit") {
                            editDraftText = message.text ?? ""
                            editingMessage = message
                        }
                        Button("Delete", role: .destructive) {
                            Task {
                                try? await messagingService.softDeleteMessage(
                                    in: message.conversationId,
                                    messageId: message.id
                                )
                            }
                        }
                    }
                }

                if !message.reactions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(message.reactions.keys.sorted(), id: \.self) { emoji in
                            let count = message.reactions[emoji]?.count ?? 0
                            if count > 0 {
                                Button {
                                    Task {
                                        try? await messagingService.toggleReaction(
                                            emoji: emoji,
                                            in: message.conversationId,
                                            messageId: message.id
                                        )
                                    }
                                } label: {
                                    Text("\(emoji) \(count)")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(MacTheme.elevatedSurface, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if !isMine { Spacer(minLength: 60) }
        }
    }

    @ViewBuilder
    private func attachmentCard(_ attachment: MessageAttachment, type: MessageType) -> some View {
        if let track = attachment.track {
            HStack(spacing: MacSpacing.sm) {
                MacArtworkImage(url: track.artworkURL?.absoluteString, size: 42, cornerRadius: MacRadius.xs)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(MacType.songTitle)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    player.play(track.asSong)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(MacTheme.accent)
                }
                .buttonStyle(.plain)
                .help("Play Track")
            }
            .padding(MacSpacing.xs)
            .background(MacTheme.elevatedSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: MacRadius.sm))
        } else if let title = attachment.playlistTitle {
            HStack(spacing: MacSpacing.sm) {
                Image(systemName: type == .sessionInvite || type == .blendInvite ? "envelope.open.fill" : "music.note.list")
                    .foregroundStyle(MacTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(MacType.songTitle)
                    Text(type == .blendInvite ? "Blend Invitation" : (type == .sessionInvite ? "Session Invitation" : "Shared Playlist"))
                        .font(.caption2)
                        .foregroundStyle(MacTheme.subtle)
                }
                Spacer()
                if let url = attachment.deepLinkURL {
                    Button("Open") {
                        socialCenter.handleOpenURL(url)
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }
            }
            .padding(MacSpacing.xs)
            .background(MacTheme.elevatedSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: MacRadius.sm))
        }
    }

    private func composerBar(for conversation: Conversation) -> some View {
        VStack(spacing: MacSpacing.xs) {
            if let replyToMessage {
                HStack {
                    Text("Replying to: \(replyToMessage.text ?? "Shared item")")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        self.replyToMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(MacTheme.subtle)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, MacSpacing.md)
                .padding(.top, MacSpacing.xs)
            }

            HStack(spacing: MacSpacing.xs) {
                Menu {
                    Button {
                        showTrackPicker = true
                    } label: {
                        Label("Share Song…", systemImage: "music.note")
                    }
                    Button {
                        showPlaylistPicker = true
                    } label: {
                        Label("Share Playlist…", systemImage: "music.note.list")
                    }
                    if let current = player.current {
                        Divider()
                        Button {
                            Task { await sendTrackCard(current.asSocialTrackRef) }
                        } label: {
                            Label("Send Now Playing (\(current.title))", systemImage: "waveform")
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.title3)
                        .foregroundStyle(MacTheme.accent)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                TextField("Write a message…", text: $messageDraft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, MacSpacing.sm)
                    .padding(.vertical, 7)
                    .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
                    .onChange(of: messageDraft) { _, newValue in
                        messagingService.setTyping(!newValue.isEmpty, in: conversation.id)
                    }
                    .onSubmit {
                        Task { await sendTextMessage(in: conversation.id) }
                    }

                Button("Send") {
                    Task { await sendTextMessage(in: conversation.id) }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(messageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(MacSpacing.sm)
        }
    }

    // MARK: - Sheets

    private var newConversationSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text("New Conversation")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Cancel") { showNewChatSheet = false }
            }

            if selectedFriendIds.count > 1 {
                TextField("Group Name", text: $newGroupTitle)
                    .textFieldStyle(.roundedBorder)
            }

            Text("Select Friends")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MacTheme.subtle)

            if friendshipService.friendships.isEmpty {
                ContentUnavailableView(
                    "No Friends Available",
                    systemImage: "person.2",
                    description: Text("Add friends first to start a direct or group conversation.")
                )
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(friendshipService.friendships) { friend in
                            let profile = profileService.observedProfiles[friend.friendUserId]
                            let name = friend.nickname ?? profile?.displayName ?? friend.friendUserId
                            let isSelected = selectedFriendIds.contains(friend.friendUserId)
                            Button {
                                if isSelected {
                                    selectedFriendIds.remove(friend.friendUserId)
                                } else {
                                    selectedFriendIds.insert(friend.friendUserId)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSelected ? MacTheme.accent : MacTheme.subtle)
                                    MacSocialAvatarView(url: profile?.avatarURL, name: name, size: 28)
                                    Text(name)
                                    Spacer()
                                }
                                .padding(MacSpacing.xs)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button(selectedFriendIds.count > 1 ? "Create Group" : "Start Chat") {
                    Task { await createConversation() }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(selectedFriendIds.isEmpty)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 420, height: 380)
    }

    private var playlistAttachmentSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text("Share Playlist")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Close") { showPlaylistPicker = false }
            }

            if library.playlists.isEmpty {
                ContentUnavailableView("No Local Playlists", systemImage: "music.note.list")
            } else {
                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(library.playlists) { playlist in
                            Button {
                                showPlaylistPicker = false
                                Task { await sendPlaylistCard(playlist) }
                            } label: {
                                HStack {
                                    Image(systemName: "music.note.list")
                                        .foregroundStyle(MacTheme.accent)
                                    VStack(alignment: .leading) {
                                        Text(playlist.name)
                                            .font(MacType.songTitle)
                                        Text("\(playlist.songs.count) songs")
                                            .font(.caption)
                                            .foregroundStyle(MacTheme.subtle)
                                    }
                                    Spacer()
                                }
                                .padding(MacSpacing.xs)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 380, height: 360)
    }

    // MARK: - Helpers

    private func conversationDisplayTitle(_ conv: Conversation) -> String {
        if let title = conv.title, !title.isEmpty { return title }
        let myId = socialCenter.currentUser?.uid
        let otherIds = conv.memberIds.filter { $0 != myId }
        if let first = otherIds.first,
           let profile = profileService.observedProfiles[first] {
            return profile.displayName
        }
        return otherIds.first ?? "Direct Message"
    }

    private func handlePendingDeepLinkIfNeeded() {
        if case .conversation(let convId, _) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            selectedConversationId = convId
        }
    }

    private func openConversation(_ conversationId: String?) async {
        guard let conversationId else {
            await messagingService.stopObservingActiveConversation()
            return
        }
        hasMoreOlder = true
        do {
            try await messagingService.openConversation(conversationId)
            if let last = messagingService.activeMessages.last {
                try? await messagingService.markAsRead(conversationId: conversationId, lastMessageId: last.id)
            }
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func loadOlder(in conversationId: String) async {
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await messagingService.loadOlderMessages(in: conversationId)
            hasMoreOlder = page.hasMore
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func createConversation() async {
        do {
            let conv: Conversation
            if selectedFriendIds.count == 1, let target = selectedFriendIds.first {
                conv = try await messagingService.createOrGetDirectConversation(with: target)
            } else {
                let title = newGroupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                conv = try await messagingService.createGroupConversation(
                    title: title.isEmpty ? "Group Chat" : title,
                    memberUserIds: Array(selectedFriendIds)
                )
            }
            selectedConversationId = conv.id
            showNewChatSheet = false
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func sendTextMessage(in conversationId: String) async {
        let trimmed = messageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let replyId = replyToMessage?.id
        messageDraft = ""
        replyToMessage = nil
        messagingService.setTyping(false, in: conversationId)
        do {
            _ = try await messagingService.sendMessage(
                in: conversationId,
                draft: OutgoingMessageDraft(kind: .text, text: trimmed, replyToMessageId: replyId)
            )
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func sendTrackCard(_ track: SocialTrackRef) async {
        guard let conversationId = selectedConversationId else { return }
        do {
            _ = try await messagingService.sendMessage(
                in: conversationId,
                draft: OutgoingMessageDraft(
                    kind: .song,
                    text: "Shared \(track.title)",
                    track: track,
                    replyToMessageId: replyToMessage?.id
                )
            )
            replyToMessage = nil
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func sendPlaylistCard(_ playlist: LocalPlaylist) async {
        guard let conversationId = selectedConversationId else { return }
        do {
            _ = try await messagingService.sendMessage(
                in: conversationId,
                draft: OutgoingMessageDraft(
                    kind: .playlist,
                    text: "Shared playlist \(playlist.name)",
                    entityId: playlist.id,
                    entityTitle: playlist.name,
                    replyToMessageId: replyToMessage?.id
                )
            )
            replyToMessage = nil
        } catch {
            socialCenter.presentError(error)
        }
    }
}

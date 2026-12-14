import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct SocialMessagesView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var showArchived = false
    @State private var showingNewConversation = false
    @State private var errorMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var messaging: MessagingService { ecosystem.messagingService }

    private var visibleConversations: [Conversation] {
        messaging.conversations.filter { convo in
            let archived = messaging.archivedConversationIds.contains(convo.id)
            return showArchived ? archived : !archived
        }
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

            if !messaging.messageRequests.isEmpty && !showArchived {
                Section("Message Requests (\(messaging.messageRequests.count))") {
                    ForEach(messaging.messageRequests) { request in
                        VStack(alignment: .leading, spacing: AppSpacing.xs) {
                            Text(conversationTitle(request))
                                .font(.body.weight(.semibold))
                            if let preview = request.lastMessagePreview {
                                Text(preview)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(2)
                            }
                            HStack(spacing: AppSpacing.sm) {
                                Button("Accept") {
                                    Task {
                                        do {
                                            try await messaging.acceptMessageRequest(conversationId: request.id)
                                        } catch {
                                            errorMessage = SocialErrorMessage.localized(error)
                                        }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("Decline", role: .destructive) {
                                    Task {
                                        do {
                                            try await messaging.declineMessageRequest(conversationId: request.id)
                                        } catch {
                                            errorMessage = SocialErrorMessage.localized(error)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section(showArchived ? "Archived Conversations" : "Conversations") {
                if visibleConversations.isEmpty {
                    ContentUnavailableView {
                        Label(showArchived ? "No Archived Chats" : "No Messages Yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text(showArchived
                             ? "Archived conversations will appear here."
                             : "Start a direct or group conversation to share songs, playlists, and session invites.")
                    } actions: {
                        if !showArchived {
                            Button("New Conversation") { showingNewConversation = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(visibleConversations) { convo in
                        NavigationLink(value: SocialDestination.conversation(id: convo.id)) {
                            conversationRow(convo)
                        }
                        .contextMenu {
                            let isMuted = convo.members.first(where: { $0.userId == socialCenter.currentUser?.uid })?.isMuted ?? false
                            Button {
                                Task {
                                    do {
                                        try await messaging.setMuted(!isMuted, for: convo.id)
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            } label: {
                                Label(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "bell" : "bell.slash")
                            }

                            let isArchived = messaging.archivedConversationIds.contains(convo.id)
                            Button {
                                Task {
                                    do {
                                        try await messaging.setArchived(!isArchived, for: convo.id)
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            } label: {
                                Label(isArchived ? "Unarchive" : "Archive", systemImage: isArchived ? "tray.and.arrow.up" : "archivebox")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Messages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    showArchived.toggle()
                } label: {
                    Image(systemName: showArchived ? "tray.full" : "archivebox")
                }
                .accessibilityLabel(showArchived ? "Show Active Conversations" : "Show Archived Conversations")

                if let uid = socialCenter.currentUser?.uid {
                    ShareLink(item: shareIdentityText(uid: uid)) {
                        Image(internalSymbol: .account).symbolRenderingMode(.multicolor)
                    }
                    .accessibilityLabel("Share My ID")
                    .accessibilityHint("Shares your Listenify ID so someone else can message you")
                }

                Button {
                    showingNewConversation = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("New Conversation")
            }
        }
        .sheet(isPresented: $showingNewConversation) {
            NewConversationSheet { convo in
                openSocial?(.conversation(id: convo.id))
            }
        }
        .refreshable {
            do {
                try await messaging.observeConversations()
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func conversationRow(_ convo: Conversation) -> some View {
        let title = conversationTitle(convo)
        return HStack(spacing: AppSpacing.sm) {
            SocialAvatarView(url: convo.avatarURL, initials: title, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Spacer()
                    if let date = convo.lastMessageAt {
                        Text(date, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                HStack {
                    Text(convo.lastMessagePreview ?? (convo.kind == .group ? "\(convo.memberIds.count) members" : "No messages yet"))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                    Spacer()
                    if convo.unreadCount > 0 {
                        Text("\(convo.unreadCount)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.onAccentGlyph)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.accent, in: Capsule())
                    }
                }
            }
        }
    }

    private func shareIdentityText(uid: String) -> String {
        var lines = ["Add me on Listenify", "Listenify ID: \(uid)"]
        if let username = ecosystem.profileService.currentProfile?.username, !username.isEmpty {
            lines.append("Username: @\(username)")
        }
        return lines.joined(separator: "\n")
    }

    private func conversationTitle(_ convo: Conversation) -> String {
        if let title = convo.title, !title.isEmpty { return title }
        if convo.kind == .direct,
           let otherId = convo.memberIds.first(where: { $0 != socialCenter.currentUser?.uid }) {
            return ecosystem.profileService.observedProfiles[otherId]?.displayName ?? otherId
        }
        return convo.kind == .group ? "Group Chat" : "Conversation"
    }
}

private struct NewConversationSheet: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.dismiss) private var dismiss

    var onCreated: (Conversation) -> Void

    @State private var isGroup = false
    @State private var groupTitle = ""
    @State private var manualUserId = ""
    @State private var usernameQuery = ""
    @State private var searchResults: [SocialUserProfile] = []
    @State private var isSearching = false
    @State private var selectedFriendIds: Set<String> = []
    @State private var isBusy = false
    @State private var errorMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    Toggle("Group Conversation", isOn: $isGroup)
                    if isGroup {
                        TextField("Group Name", text: $groupTitle)
                    }
                }

                if !ecosystem.friendshipService.friendships.isEmpty {
                    Section("Friends") {
                        ForEach(ecosystem.friendshipService.friendships) { friendship in
                            let profile = ecosystem.profileService.observedProfiles[friendship.friendUserId]
                            let name = friendship.nickname ?? profile?.displayName ?? friendship.friendUserId
                            let isSelected = selectedFriendIds.contains(friendship.friendUserId)
                            Button {
                                if isGroup {
                                    if isSelected { selectedFriendIds.remove(friendship.friendUserId) }
                                    else { selectedFriendIds.insert(friendship.friendUserId) }
                                } else {
                                    selectedFriendIds = [friendship.friendUserId]
                                }
                            } label: {
                                HStack {
                                    Text(name).foregroundStyle(AppTheme.primaryText)
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(AppTheme.textAccent)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Search by Username") {
                    HStack {
                        TextField("@username", text: $usernameQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { runUsernameSearch() }
                        Button("Search") { runUsernameSearch() }
                            .disabled(isSearching || usernameQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if isSearching {
                        HStack(spacing: AppSpacing.sm) {
                            ProgressView()
                            Text("Searching…").foregroundStyle(AppTheme.subtle)
                        }
                    }

                    ForEach(searchResults) { profile in
                        Button {
                            toggleSelection(profile.id)
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                SocialAvatarView(url: profile.avatarURL, initials: profile.displayName, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(profile.displayName)
                                        .foregroundStyle(AppTheme.primaryText)
                                    Text("@\(profile.username)")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                if selectedFriendIds.contains(profile.id) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppTheme.textAccent)
                                }
                            }
                        }
                    }
                }

                Section("Or Enter User ID") {
                    TextField("User ID", text: $manualUserId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("New Conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { create() }
                        .disabled(isBusy || resolvedMemberIds.isEmpty)
                }
            }
        }
    }

    private func runUsernameSearch() {
        let query = usernameQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        Task {
            defer { isSearching = false }
            do {
                let found = try await ecosystem.userDiscoveryService.searchUsers(query: query)
                searchResults = found
                if found.isEmpty {
                    errorMessage = "No one found with that username."
                }
            } catch {
                searchResults = []
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func toggleSelection(_ userId: String) {
        if isGroup {
            if selectedFriendIds.contains(userId) {
                selectedFriendIds.remove(userId)
            } else {
                selectedFriendIds.insert(userId)
            }
        } else {
            selectedFriendIds = [userId]
        }
    }

    private var resolvedMemberIds: [String] {
        var ids = Array(selectedFriendIds)
        let manual = manualUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty && !ids.contains(manual) {
            ids.append(manual)
        }
        return ids
    }

    private func create() {
        let members = resolvedMemberIds
        guard !members.isEmpty else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let convo: Conversation
                if isGroup || members.count > 1 {
                    let title = groupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    convo = try await ecosystem.messagingService.createGroupConversation(
                        title: title.isEmpty ? "Music Group" : title,
                        memberUserIds: members
                    )
                } else {
                    convo = try await ecosystem.messagingService.createOrGetDirectConversation(with: members[0])
                }
                dismiss()
                onCreated(convo)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

struct SocialConversationView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    let conversationId: String

    @State private var draftText = ""
    @State private var replyToMessage: SocialMessage?
    @State private var editingMessage: SocialMessage?
    @State private var hasMoreOlder = true
    @State private var isLoadingOlder = false
    @State private var errorMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var messaging: MessagingService { ecosystem.messagingService }

    private var conversation: Conversation? {
        messaging.conversations.first(where: { $0.id == conversationId })
    }

    private var messages: [SocialMessage] {
        let active = messaging.activeConversationId == conversationId ? messaging.activeMessages : []
        let pending = messaging.pendingOutboxMessages.filter { $0.conversationId == conversationId }
        let existingIds = Set(active.map(\.id))
        return (active + pending.filter { !existingIds.contains($0.id) })
            .sorted { $0.createdAt < $1.createdAt }
    }

    private var typingUsers: [String] {
        let set = messaging.typingUserIdsByConversation[conversationId] ?? []
        return set.filter { $0 != socialCenter.currentUser?.uid }.sorted()
    }

    var body: some View {
        VStack(spacing: 0) {
            if let errorMessage {
                SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    .padding(.horizontal)
                    .padding(.top, AppSpacing.xs)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: AppSpacing.sm) {
                        if hasMoreOlder && !messages.isEmpty {
                            Button {
                                loadOlder()
                            } label: {
                                if isLoadingOlder {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Load Earlier Messages")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, AppSpacing.xs)
                        }

                        if messages.isEmpty {
                            ContentUnavailableView {
                                Label("No Messages Yet", systemImage: "bubble.left")
                            } description: {
                                Text("Send a message or share the song you're listening to.")
                            }
                            .padding(.vertical, AppSpacing.xl)
                        }

                        ForEach(messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }

                        if !typingUsers.isEmpty {
                            HStack {
                                Text("\(typingUsers.count == 1 ? "Someone is" : "\(typingUsers.count) people are") typing…")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                Spacer()
                            }
                            .padding(.horizontal)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, AppSpacing.sm)
                }
                .onChange(of: messages.last?.id) { _, lastId in
                    if let lastId {
                        withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                        Task { try? await messaging.markAsRead(conversationId: conversationId, lastMessageId: lastId) }
                    }
                }
            }

            composerBar
        }
        .background(AppTheme.background)
        .navigationTitle(conversation?.title ?? String(localized: "Chat"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                try await messaging.openConversation(conversationId)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
        .onDisappear {
            messaging.setTyping(false, in: conversationId)
            Task { await messaging.stopObservingActiveConversation() }
        }
        .keyboardConversationContext {
            conversationSnapshot()
        }
        .onChange(of: messages.last?.id) {
            UIConversationContextManager.shared.refreshFirstResponderContext()
        }
    }

    /// Maps the genuine thread into the keyboard's conversation context: real participants,
    /// real message text, real senders and dates — nothing invented. Only the most recent
    /// messages are included since smart replies react to the latest exchange.
    private func conversationSnapshot() -> UIConversationContextManager.Snapshot? {
        guard let selfId = socialCenter.currentUser?.uid else { return nil }
        let recent = messages.suffix(15)
        let entries: [(id: String, text: String, senderId: String, sentDate: Date, recipients: Set<String>, replyThreadId: String?)] = recent.compactMap { message in
            guard message.deletedAt == nil else { return nil }
            let body: String
            if let text = message.text, !text.isEmpty {
                body = text
            } else if let attachment = message.attachment {
                body = attachment.track?.title ?? attachment.playlistTitle ?? "Shared music"
            } else {
                return nil
            }
            let others = Set((conversation?.memberIds ?? []).filter { $0 != message.senderId })
            return (message.id, body, message.senderId, message.createdAt, others.isEmpty ? [selfId] : others, message.replyToMessageId)
        }
        guard !entries.isEmpty else { return nil }
        return UIConversationContextManager.Snapshot(
            threadIdentifier: conversationId,
            selfIdentifiers: [selfId],
            entries: entries,
            participants: [:]
        )
    }

    private func messageRow(_ message: SocialMessage) -> some View {
        let isMine = message.senderId == socialCenter.currentUser?.uid
        let isDeleted = message.deletedAt != nil

        return HStack {
            if isMine { Spacer(minLength: 44) }

            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                if let replyId = message.replyToMessageId,
                   let original = messages.first(where: { $0.id == replyId }) {
                    Text("Replying to: \(original.text ?? original.attachment?.track?.title ?? "Attachment")")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }

                if isDeleted {
                    Text("Message deleted")
                        .font(.footnote.italic())
                        .foregroundStyle(AppTheme.subtle)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if let attachment = message.attachment {
                            attachmentCard(attachment, type: message.type)
                        }

                        if let text = message.text, !text.isEmpty {
                            Text(text)
                                .font(.body)
                                .foregroundStyle(isMine ? AppTheme.onAccentGlyph : AppTheme.primaryText)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        isMine ? AppTheme.accent : AppTheme.card,
                        in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    )
                    .contextMenu {
                        Button {
                            replyToMessage = message
                        } label: {
                            Label("Reply", systemImage: "arrowshape.turn.up.left")
                        }

                        Menu("React") {
                            ForEach(["❤️", "🔥", "🎵", "👏", "😮"], id: \.self) { emoji in
                                Button(emoji) {
                                    Task {
                                        try? await messaging.toggleReaction(
                                            emoji: emoji,
                                            in: conversationId,
                                            messageId: message.id
                                        )
                                    }
                                }
                            }
                        }

                        if isMine && message.type == .text {
                            Button {
                                editingMessage = message
                                draftText = message.text ?? ""
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                        }

                        if isMine {
                            Button(role: .destructive) {
                                Task {
                                    do {
                                        try await messaging.softDeleteMessage(in: conversationId, messageId: message.id)
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }

                if !message.reactions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(message.reactions.keys.sorted(), id: \.self) { emoji in
                            let count = message.reactions[emoji]?.count ?? 0
                            if count > 0 {
                                Text("\(emoji) \(count)")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppTheme.card, in: Capsule())
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    if message.editedAt != nil {
                        Text("Edited")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    if message.deliveryState == .pending {
                        Text("Sending…")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    } else if message.deliveryState == .failed {
                        Button("Retry") {
                            Task { await messaging.flushPendingOutbox() }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                    }
                }
            }

            if !isMine { Spacer(minLength: 44) }
        }
    }

    @ViewBuilder
    private func attachmentCard(_ attachment: MessageAttachment, type: MessageType) -> some View {
        if let track = attachment.track {
            Button {
                Haptics.impact(.light)
                player.play([track.toSong()], source: .named(String(localized: "Messages"), icon: "bubble.left.and.bubble.right"))
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Artwork(url: track.artworkURL?.absoluteString, size: Art.row)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(AppTheme.textAccent)
                }
                .padding(8)
                .background(AppTheme.background.opacity(0.85), in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
            }
            .buttonStyle(.plain)
        } else if let playlistTitle = attachment.playlistTitle {
            Button {
                if let playlistId = attachment.playlistId {
                    openSocial?(.collaborativePlaylist(id: playlistId))
                }
            } label: {
                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: "music.note.list")
                        .foregroundStyle(AppTheme.textAccent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(playlistTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        Text("Open Playlist")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .padding(8)
                .background(AppTheme.background.opacity(0.85), in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
            }
            .buttonStyle(.plain)
        } else if let inviteId = attachment.invitationId {
            Button {
                Task {
                    do {
                        let result = try await ecosystem.invitationService.redeemInvitation(invitationId: inviteId)
                        switch result.kind {
                        case .listeningSession:
                            openSocial?(.sharedPlaylistSession(id: result.targetId))
                        case .collaborativePlaylist:
                            openSocial?(.collaborativePlaylist(id: result.targetId))
                        case .musicRoom:
                            openSocial?(.musicRoomDetail(id: result.targetId))
                        case .blend:
                            openSocial?(.blendDetail(id: result.targetId))
                        case .groupDiscovery:
                            openSocial?(.groupDiscoverySession(id: result.targetId))
                        }
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Accept Invitation", systemImage: "envelope.open.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(8)
                    .background(AppTheme.background.opacity(0.85), in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
            }
            .buttonStyle(.plain)
        } else if let url = attachment.deepLinkURL {
            Button {
                _ = socialCenter.handle(url: url)
            } label: {
                Label("Open Link", systemImage: "link")
                    .font(.caption.weight(.semibold))
            }
        }
    }

    private var composerBar: some View {
        VStack(spacing: 4) {
            if let reply = replyToMessage {
                HStack {
                    Text("Replying to: \(reply.text ?? "Message")")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                    Spacer()
                    Button { replyToMessage = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .accessibilityLabel("Cancel reply")
                }
                .padding(.horizontal)
            } else if editingMessage != nil {
                HStack {
                    Text("Editing message")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                    Spacer()
                    Button {
                        editingMessage = nil
                        draftText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .accessibilityLabel("Cancel editing")
                }
                .padding(.horizontal)
            }

            HStack(spacing: AppSpacing.xs) {
                if let currentSong = player.current {
                    Button {
                        sendSong(currentSong)
                    } label: {
                        Image(systemName: "music.note.plus")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Share currently playing song")
                }

                TextField("Message", text: $draftText, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                    .onChange(of: draftText) { _, newValue in
                        messaging.setTyping(!newValue.trimmingCharacters(in: .whitespaces).isEmpty, in: conversationId)
                    }

                Button {
                    sendDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppTheme.subtle : AppTheme.accent)
                }
                .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
            }
            .padding(.horizontal)
            .padding(.vertical, AppSpacing.xs)
        }
        .background(.ultraThinMaterial)
    }

    private func sendDraft() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let editing = editingMessage
        let replyId = replyToMessage?.id
        draftText = ""
        editingMessage = nil
        replyToMessage = nil
        messaging.setTyping(false, in: conversationId)

        Task {
            do {
                if let editing {
                    try await messaging.editMessage(in: conversationId, messageId: editing.id, newText: trimmed)
                } else {
                    _ = try await messaging.sendMessage(
                        in: conversationId,
                        draft: OutgoingMessageDraft(kind: .text, text: trimmed, replyToMessageId: replyId)
                    )
                }
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func sendSong(_ song: Song) {
        Task {
            do {
                _ = try await messaging.sendMessage(
                    in: conversationId,
                    draft: OutgoingMessageDraft(
                        kind: .song,
                        text: "\(song.title) — \(song.artist)",
                        track: song.toSocialTrackRef(),
                        replyToMessageId: replyToMessage?.id
                    )
                )
                replyToMessage = nil
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func loadOlder() {
        guard !isLoadingOlder else { return }
        isLoadingOlder = true
        Task {
            defer { isLoadingOlder = false }
            do {
                let page = try await messaging.loadOlderMessages(in: conversationId)
                hasMoreOlder = page.hasMore
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

import OpenAuthKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct SocialAccountView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @EnvironmentObject private var authManager: OpenAuthManager
    @Environment(\.openSocial) private var openSocial

    @State private var editDisplayName = ""
    @State private var editBio = ""
    @State private var editUsername = ""
    @State private var isBusy = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var confirmSignOut = false
    @State private var showAccountBoard = false

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }

    var body: some View {
        Form {
            if let errorMessage = errorMessage ?? authManager.lastErrorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) {
                        self.errorMessage = nil
                        authManager.lastErrorMessage = nil
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            if let user = socialCenter.currentUser {
                signedInSections(user: user)
            } else if let authUser = authManager.currentUser {
                authOnlySignedInSections(user: authUser)
            } else {
                signedOutSections
            }
        }
        .navigationTitle(authManager.isAuthenticated || socialCenter.isSignedIn ? "Account & Profile" : "Listenify Account")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { populateProfileFields() }
        .onChange(of: ecosystem.profileService.currentProfile) { _, _ in populateProfileFields() }
        .confirmationDialog("Sign out of Listenify?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) {
                Task { await authManager.signOut() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showAccountBoard) {
            OpenTuneAccountBoard()
        }
    }

    @ViewBuilder
    private var signedOutSections: some View {
        let isSigningIn = authManager.state == .signingIn

        Section {
            Button {
                Task { await authManager.signIn() }
            } label: {
                HStack {
                    Spacer()
                    if isSigningIn {
                        ProgressView()
                    } else {
                        Text("Sign In")
                            .fontWeight(.semibold)
                    }
                    Spacer()
                }
            }
            .disabled(isSigningIn)

            Button {
                Task { await authManager.createAccount() }
            } label: {
                HStack {
                    Spacer()
                    Text("Create Account")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(isSigningIn)

            Button {
                showAccountBoard = true
            } label: {
                Label("Open Account Board", internalSymbol: .account)
            }
            .disabled(isSigningIn)

            ForEach(authManager.enabledProviders) { provider in
                Button {
                    Task { await authManager.signIn(with: provider) }
                } label: {
                    HStack {
                        if let systemImage = provider.systemImage {
                            Image(systemName: systemImage)
                        } else {
                            Text(provider.badge)
                                .font(.system(.body, design: .rounded).bold())
                        }
                        Text("Continue with \(provider.title)")
                            .fontWeight(.medium)
                    }
                }
                .disabled(isSigningIn)
            }
        } header: {
            Text("Listenify Account")
        } footer: {
            Text("Sign in or create an Listenify account to use Social features. You can keep listening to your local library without an account.")
        }
    }

    @ViewBuilder
    private func authOnlySignedInSections(user: OpenAuthUser) -> some View {
        Section("Account") {
            HStack(spacing: AppSpacing.md) {
                SocialAvatarView(url: user.pictureURL, initials: user.displayName, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.displayName)
                        .font(.headline)
                    if let email = user.email, !email.isEmpty {
                        Text(email)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            }
        }

        Section {
            Button("Sign Out", role: .destructive) {
                confirmSignOut = true
            }
        }
    }

    @ViewBuilder
    private func signedInSections(user: SocialAuthUser) -> some View {
        Section("Account") {
            HStack(spacing: AppSpacing.md) {
                let name = ecosystem.profileService.currentProfile?.displayName ?? user.displayName ?? "Listener"
                SocialAvatarView(url: ecosystem.profileService.currentProfile?.avatarURL ?? user.photoURL, initials: name, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.headline)
                    if let email = user.email {
                        Text(email)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    } else if user.isAnonymous {
                        Text("Guest Session")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            if let profile = ecosystem.profileService.currentProfile,
               let shareURL = ecosystem.profileService.shareProfileURL(for: profile) {
                ShareLink(item: shareURL) {
                    Label("Share Profile Link", systemImage: "square.and.arrow.up")
                }
            }

            NavigationLink(value: SocialDestination.profile(userID: user.uid)) {
                Label("Preview Public Profile", systemImage: "person.text.rectangle")
            }
        }

        Section {
            TextField("Display Name", text: $editDisplayName)
            TextField("Bio", text: $editBio, axis: .vertical)
                .lineLimit(2...4)

            Button("Save Profile") {
                saveProfileEdits()
            }
            .disabled(isBusy || editDisplayName.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Edit Profile")
        }

        Section {
            HStack {
                Text("@")
                    .foregroundStyle(AppTheme.subtle)
                TextField("username", text: $editUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button("Reserve Username") {
                reserveUsername()
            }
            .disabled(isBusy || editUsername.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Username")
        } footer: {
            Text("Usernames are unique and reserved atomically so friends can find you.")
        }

        Section {
            Button("Sign Out", role: .destructive) {
                confirmSignOut = true
            }
        }
    }

    private func populateProfileFields() {
        if let profile = ecosystem.profileService.currentProfile {
            editDisplayName = profile.displayName
            editBio = profile.bio ?? ""
            editUsername = profile.username
        } else if let user = socialCenter.currentUser {
            editDisplayName = user.displayName ?? authManager.currentUser?.displayName ?? ""
        } else if let authUser = authManager.currentUser {
            editDisplayName = authUser.displayName
        }
    }

    private func saveProfileEdits() {
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        let name = editDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let bio = editBio.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isBusy = false }
            do {
                if ecosystem.profileService.currentProfile == nil {
                    let username = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedUsername = username.isEmpty ? "listener_\(Int.random(in: 1000...9999))" : username
                    _ = try await ecosystem.profileService.createProfile(
                        username: resolvedUsername,
                        displayName: name,
                        bio: bio.nilIfEmpty
                    )
                } else {
                    _ = try await ecosystem.profileService.updateProfile(
                        UserProfileUpdate(displayName: name, bio: bio)
                    )
                }
                statusMessage = "Profile updated."
            } catch {
                if ecosystem.profileService.hasPendingLocalEdit {
                    statusMessage = "Saved on this device. We'll sync it when the connection is back."
                } else {
                    errorMessage = SocialErrorMessage.localized(error)
                }
            }
        }
    }

    private func reserveUsername() {
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        let candidate = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isBusy = false }
            do {
                let reserved = try await ecosystem.profileService.reserveUsername(candidate)
                editUsername = reserved
                statusMessage = "Username @\(reserved) reserved."
            } catch {
                if ecosystem.profileService.hasPendingLocalEdit {
                    statusMessage = "Saved on this device. We'll sync it when the connection is back."
                } else {
                    errorMessage = SocialErrorMessage.localized(error)
                }
            }
        }
    }
}

struct SocialProfileView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    let userID: String

    @State private var profile: SocialUserProfile?
    @State private var listeningStatus: ListeningStatusSnapshot?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var showingReportSheet = false
    @State private var confirmBlock = false

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var isSelf: Bool { socialCenter.currentUser?.uid == userID }
    private var isFriend: Bool { ecosystem.friendshipService.isFriend(userID) }
    private var isBlocked: Bool { ecosystem.moderationService.isBlocked(userID) }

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

            Section {
                HStack(spacing: AppSpacing.md) {
                    let display = profile?.displayName ?? userID
                    SocialAvatarView(url: profile?.avatarURL, initials: display, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(display)
                            .font(.title3.weight(.bold))
                        if let username = profile?.username, !username.isEmpty {
                            Text("@\(username)")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textAccent)
                        }
                        if let bio = profile?.bio, !bio.isEmpty {
                            Text(bio)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
                .padding(.vertical, 4)

                if let genres = profile?.favoriteGenres, !genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(genres, id: \.self) { genre in
                                Text(genre)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(AppTheme.accent.opacity(0.15), in: Capsule())
                            }
                        }
                    }
                }
            }

            if let track = listeningStatus?.track {
                Section("Currently Listening") {
                    HStack(spacing: AppSpacing.sm) {
                        Artwork(url: track.artworkURL?.absoluteString, size: Art.row)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.body.weight(.medium))
                            Text(track.artist).font(.caption).foregroundStyle(AppTheme.subtle)
                        }
                        Spacer()
                        if !isSelf {
                            Button("Listen Along") {
                                startListenAlong(status: listeningStatus)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }

            if !isSelf {
                Section("Actions") {
                    if !isFriend {
                        Button {
                            sendFriendRequest()
                        } label: {
                            Label("Add Friend", systemImage: "person.badge.plus")
                        }
                    } else {
                        Label("Friends", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.textAccent)
                    }

                    Button {
                        openDirectMessage()
                    } label: {
                        Label("Message", systemImage: "bubble.left.fill")
                    }

                    Button {
                        startListenAlong(status: listeningStatus)
                    } label: {
                        Label("Listen Along", systemImage: "headphones")
                    }
                }

                Section("Safety") {
                    Button(role: isBlocked ? nil : .destructive) {
                        if isBlocked {
                            Task {
                                do {
                                    try await ecosystem.moderationService.unblockUser(userID)
                                    statusMessage = "User unblocked."
                                } catch {
                                    errorMessage = SocialErrorMessage.localized(error)
                                }
                            }
                        } else {
                            confirmBlock = true
                        }
                    } label: {
                        Label(isBlocked ? "Unblock User" : "Block User", systemImage: "hand.raised.slash")
                    }

                    Button(role: .destructive) {
                        showingReportSheet = true
                    } label: {
                        Label("Report User", systemImage: "flag")
                    }
                }
            }
        }
        .navigationTitle(profile?.displayName ?? "Profile")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading && profile == nil {
                ProgressView()
            }
        }
        .task { await loadProfile() }
        .confirmationDialog("Block this user?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    do {
                        try await ecosystem.moderationService.blockUser(userID)
                        statusMessage = "User blocked."
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Blocked users cannot message you, send friend requests, or join your sessions.")
        }
        .sheet(isPresented: $showingReportSheet) {
            SocialReportSheet(targetType: .user, targetId: userID)
        }
    }

    private func loadProfile() async {
        isLoading = true
        defer { isLoading = false }
        do {
            profile = try await ecosystem.profileService.fetchProfile(userId: userID, isFriend: isFriend)
            listeningStatus = try? await ecosystem.listeningStatusService.fetchListeningStatus(for: userID)
        } catch {
            errorMessage = SocialErrorMessage.localized(error)
        }
    }

    private func sendFriendRequest() {
        Task {
            do {
                _ = try await ecosystem.friendshipService.sendFriendRequest(to: userID)
                statusMessage = "Friend request sent."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func openDirectMessage() {
        Task {
            do {
                let convo = try await ecosystem.messagingService.createOrGetDirectConversation(with: userID)
                openSocial?(.conversation(id: convo.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func startListenAlong(status: ListeningStatusSnapshot?) {
        Task {
            do {
                _ = try await ecosystem.listenAlongService.requestListenAlong(
                    hostUserId: userID,
                    statusSnapshot: status
                )
                statusMessage = "Listen Along requested."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

struct SocialReportSheet: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.dismiss) private var dismiss

    let targetType: ModerationReport.TargetType
    let targetId: String

    @State private var reason: ModerationReport.Reason = .spam
    @State private var details = ""
    @State private var errorMessage: String?
    @State private var isSubmitting = false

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
                Section("Reason") {
                    Picker("Reason", selection: $reason) {
                        Text("Spam").tag(ModerationReport.Reason.spam)
                        Text("Harassment").tag(ModerationReport.Reason.harassment)
                        Text("Inappropriate Content").tag(ModerationReport.Reason.inappropriateContent)
                        Text("Impersonation").tag(ModerationReport.Reason.impersonation)
                        Text("Other").tag(ModerationReport.Reason.other)
                    }
                    TextField("Additional details (optional)", text: $details, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Submit Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Submit") {
                        isSubmitting = true
                        Task {
                            defer { isSubmitting = false }
                            do {
                                _ = try await socialCenter.ecosystem.moderationService.submitReport(
                                    targetType: targetType,
                                    targetId: targetId,
                                    reason: reason,
                                    details: details.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                                )
                                dismiss()
                            } catch {
                                errorMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                    .disabled(isSubmitting)
                }
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

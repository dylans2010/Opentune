import AppKit
import OpenAuthKit
import OpenSocialKit
import SwiftUI
import UniformTypeIdentifiers

struct MacSocialSettingsView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @EnvironmentObject private var socialCenter: MacSocialCenter

    @State private var showAccountBoard = false
    @State private var displayNameDraft = ""
    @State private var bioDraft = ""
    @State private var usernameDraft = ""
    @State private var blockUserIdInput = ""
    @State private var cacheMetrics = SocialCacheMetrics()
    @State private var showDeleteAccountConfirm = false
    @State private var localStatusMessage: String?

    private var auth0: OpenAuthDiagnostics { socialCenter.auth0Diagnostics }

    private var authService: SocialAuthService { socialCenter.ecosystem.authService }
    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }
    private var privacyService: PrivacyService { socialCenter.ecosystem.privacyService }
    private var moderationService: ModerationService { socialCenter.ecosystem.moderationService }
    private var musicDropService: MusicDropService { socialCenter.ecosystem.musicDropService }
    private var notificationService: SocialNotificationService { socialCenter.ecosystem.notificationService }

    var body: some View {
        Form {
            if let localStatusMessage {
                Section {
                    Label(localStatusMessage, systemImage: "info.circle")
                        .foregroundStyle(MacTheme.textAccent)
                }
            }

            // 0. Connection (Firebase + Auth0)
            Section("Connection") {
                LabeledContent("Firebase") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(socialCenter.isFirebaseConfigured ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(socialCenter.firebaseStatusSummary)
                    }
                }
                LabeledContent("Auth0", value: auth0.isConfigured ? "Configured" : "Not configured")
                LabeledContent("Auth0 Tenant", value: auth0.maskedDomain ?? "—")
                LabeledContent("Callback Scheme") {
                    Text(auth0.redirectScheme)
                        .foregroundStyle(auth0.isRedirectSchemeRegistered ? Color.secondary : Color.orange)
                }
                if !auth0.isRedirectSchemeRegistered {
                    Text("The callback scheme is missing from this app's Info.plist, so Universal Login cannot return to the app.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(auth0.callbackURLTemplate)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            // 1. Account
            Section("1. Account") {
                if let authUser = authManager.currentUser {
                    LabeledContent("Status", value: "Signed In")
                    LabeledContent("Name", value: authUser.displayName)
                    if let email = authUser.email, !email.isEmpty {
                        LabeledContent("Email", value: email)
                    }
                    if let socialUser = socialCenter.currentUser {
                        LabeledContent("User ID", value: String(socialUser.uid.prefix(12)))
                    }
                    HStack {
                        Button("Sign Out", role: .destructive) {
                            Task {
                                await authManager.signOut()
                                localStatusMessage = "Signed out."
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Not signed in. Sign in or create an OpenTunes account to use social features. Local listening works without an account.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Sign In or Create Account") {
                            showAccountBoard = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MacTheme.accent)
                    }
                }
            }

            // 2. Profile
            Section("2. Profile") {
                TextField("Display Name", text: $displayNameDraft)
                TextField("Username", text: $usernameDraft)
                TextField("Bio", text: $bioDraft)
                HStack {
                    Button("Reserve Username") {
                        Task {
                            do {
                                let reserved = try await profileService.reserveUsername(usernameDraft)
                                localStatusMessage = "Reserved @\(reserved)"
                            } catch {
                                localStatusMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                    .disabled(usernameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()

                    if let profile = profileService.currentProfile,
                       let url = profileService.shareProfileURL(for: profile) {
                        Button("Copy Profile Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            localStatusMessage = "Profile link copied."
                        }
                    }

                    Button("Save Profile") {
                        Task {
                            do {
                                _ = try await profileService.updateProfile(
                                    UserProfileUpdate(displayName: displayNameDraft, bio: bioDraft)
                                )
                                localStatusMessage = "Profile updated."
                            } catch {
                                localStatusMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                }
            }

            // 3. Friends
            Section("3. Friends") {
                LabeledContent("Friends", value: "\(socialCenter.ecosystem.friendshipService.friendships.count)")
                LabeledContent("Incoming Requests", value: "\(socialCenter.ecosystem.friendshipService.incomingRequests.count)")
                Picker("Allow Friend Requests From", selection: privacyBinding(\.friendshipPreference)) {
                    scopeOptions
                }
            }

            // 4. Listening Status
            Section("4. Listening Status") {
                Toggle("Share Live Listening Status", isOn: $socialCenter.listeningStatusOptedIn)
                    .onChange(of: socialCenter.listeningStatusOptedIn) { _, _ in
                        socialCenter.applyListeningStatusSettings()
                    }
                Picker("Listening Status Visibility", selection: $socialCenter.listeningStatusVisibility) {
                    Text("Everyone").tag(ListeningStatusVisibility.everyone)
                    Text("Friends Only").tag(ListeningStatusVisibility.friendsOnly)
                    Text("Nobody").tag(ListeningStatusVisibility.nobody)
                    Text("Invisible").tag(ListeningStatusVisibility.invisible)
                }
                .onChange(of: socialCenter.listeningStatusVisibility) { _, _ in
                    socialCenter.applyListeningStatusSettings()
                }
                Toggle("Private / Incognito Session", isOn: $socialCenter.listeningStatusIncognito)
                    .onChange(of: socialCenter.listeningStatusIncognito) { _, _ in
                        socialCenter.applyListeningStatusSettings()
                    }
                HStack {
                    Text("Temporary Sharing")
                    Spacer()
                    Button("Share for 1 Hour") {
                        Task {
                            await socialCenter.ecosystem.listeningStatusService.enableTemporarySharing(duration: 3600)
                            socialCenter.listeningStatusOptedIn = true
                            localStatusMessage = "Temporary Listening Status enabled for 1 hour."
                        }
                    }
                    Button("Stop") {
                        Task {
                            await socialCenter.ecosystem.listeningStatusService.disableTemporarySharing()
                            socialCenter.listeningStatusOptedIn = false
                            localStatusMessage = "Temporary sharing stopped."
                        }
                    }
                }
            }

            // 5. Discoverability
            Section("5. Discoverability") {
                Picker("Profile Visibility", selection: privacyBinding(\.profileVisibility)) {
                    scopeOptions
                }
                Picker("Online Presence Visibility", selection: privacyBinding(\.presenceVisibility)) {
                    scopeOptions
                }
                Toggle("Allow Nearby Discovery", isOn: privacyBoolBinding(\.allowNearbyDiscovery))
            }

            // 6. Messaging
            Section("6. Messaging") {
                Picker("Allow Direct Messages From", selection: privacyBinding(\.messagingPreference)) {
                    scopeOptions
                }
                Toggle("Send Read Receipts", isOn: privacyBoolBinding(\.readReceiptsEnabled))
            }

            // 7. Notifications
            Section("7. Notifications") {
                Toggle("Enable Social Notifications", isOn: $socialCenter.enablePushNotificationsPreference)
                    .onChange(of: socialCenter.enablePushNotificationsPreference) { _, _ in
                        Task { await socialCenter.persistLocalPreferences() }
                    }
                LabeledContent("Unread Notifications", value: "\(notificationService.unreadCount)")
                if notificationService.unreadCount > 0 {
                    Button("Mark All Notifications as Read") {
                        Task { try? await notificationService.markAllAsRead() }
                    }
                }
            }

            // 8. Privacy
            Section("8. Privacy") {
                Toggle("Invisible Mode", isOn: privacyBoolBinding(\.invisibleMode))
                Toggle("Allow Friends to Listen Along", isOn: privacyBoolBinding(\.allowListenAlong))
                Toggle("Allow Taste Blending", isOn: privacyBoolBinding(\.allowTasteBlending))
                Picker("Allow Session Invites From", selection: privacyBinding(\.allowSessionInvitesFrom)) {
                    scopeOptions
                }
            }

            // 9. Blocked Users
            Section("9. Blocked Users (\(moderationService.blockedUsers.count))") {
                if moderationService.blockedUsers.isEmpty {
                    Text("No blocked users.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(moderationService.blockedUsers) { record in
                        HStack {
                            Text(profileService.observedProfiles[record.blockedUserId]?.displayName ?? record.blockedUserId)
                            Spacer()
                            Button("Unblock") {
                                Task {
                                    do {
                                        try await moderationService.unblockUser(record.blockedUserId)
                                        localStatusMessage = "Unblocked user."
                                    } catch {
                                        localStatusMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            }
                        }
                    }
                }
                HStack {
                    TextField("Block by User ID…", text: $blockUserIdInput)
                    Button("Block", role: .destructive) {
                        let uid = blockUserIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !uid.isEmpty else { return }
                        Task {
                            do {
                                try await moderationService.blockUser(uid)
                                blockUserIdInput = ""
                                localStatusMessage = "User blocked."
                            } catch {
                                localStatusMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                    .disabled(blockUserIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            // 10. Music Drop
            Section("10. Music Drop") {
                Picker("Music Drop Discoverability", selection: Binding(
                    get: { musicDropService.discoverability },
                    set: { mode in
                        musicDropService.setDiscoverability(mode)
                        Task { await socialCenter.persistLocalPreferences() }
                    }
                )) {
                    Text("Off").tag(MusicDropDiscoverability.off)
                    Text("Friends Only").tag(MusicDropDiscoverability.friendsOnly)
                    Text("Everyone Nearby").tag(MusicDropDiscoverability.everyoneNearby)
                }
                Toggle("Browse Nearby Devices", isOn: Binding(
                    get: { musicDropService.isBrowsing },
                    set: { active in
                        if active { musicDropService.startBrowsing() } else { musicDropService.stopBrowsing() }
                    }
                ))
            }

            // 11. Shared Playlists
            Section("11. Shared Playlists") {
                LabeledContent("Active Session", value: socialCenter.activeSessionTitle ?? "None")
                Toggle("Auto-Sync Collaborative Playlists", isOn: $socialCenter.autoSyncCollaborativePlaylists)
                    .onChange(of: socialCenter.autoSyncCollaborativePlaylists) { _, _ in
                        Task { await socialCenter.persistLocalPreferences() }
                    }
            }

            // 12. Data Management
            Section("12. Data Management") {
                LabeledContent(
                    "Social Cache",
                    value: "\(ByteCountFormatter.string(fromByteCount: cacheMetrics.diskBytes, countStyle: .file)) (\(cacheMetrics.entryCount) entries)"
                )
                HStack {
                    Button("Export Personal Data (JSON)…") {
                        Task { await exportPersonalData() }
                    }
                    Spacer()
                    Button("Clear Social Cache") {
                        Task {
                            await socialCenter.ecosystem.cacheManager.purgeAll()
                            cacheMetrics = await socialCenter.ecosystem.cacheManager.metrics()
                            localStatusMessage = "Social cache cleared."
                        }
                    }
                }
            }

            // 13. Account Deletion
            Section("13. Account Deletion") {
                Text("Permanently deletes your social account, profile, username reservation, and local social data.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Delete Social Account…", role: .destructive) {
                    showDeleteAccountConfirm = true
                }
                .disabled(!socialCenter.isSignedIn)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showAccountBoard) {
            OpenTuneAccountBoard(featureContext: "Social")
        }
        .onAppear {
            if let profile = profileService.currentProfile {
                displayNameDraft = profile.displayName
                bioDraft = profile.bio ?? ""
                usernameDraft = profile.username
            }
            Task {
                cacheMetrics = await socialCenter.ecosystem.cacheManager.metrics()
            }
        }
        .confirmationDialog(
            "Delete Social Account?",
            isPresented: $showDeleteAccountConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) {
                Task {
                    do {
                        try await authService.deleteAccount()
                        await socialCenter.ecosystem.handleLogout(clearLocalData: true)
                        await authManager.signOut()
                        localStatusMessage = "Social account deleted."
                    } catch {
                        localStatusMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone. Your local library, playlists, and downloads on this Mac are not affected.")
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private var scopeOptions: some View {
        Text("Everyone").tag(VisibilityScope.everyone)
        Text("Friends Only").tag(VisibilityScope.friendsOnly)
        Text("Nobody").tag(VisibilityScope.nobody)
    }

    private func privacyBinding(_ keyPath: WritableKeyPath<SocialPrivatePrivacySettings, VisibilityScope>) -> Binding<VisibilityScope> {
        Binding(
            get: { privacyService.settings[keyPath: keyPath] },
            set: { newValue in
                Task {
                    do {
                        _ = try await privacyService.modifySettings { $0[keyPath: keyPath] = newValue }
                    } catch {
                        localStatusMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
        )
    }

    private func privacyBoolBinding(_ keyPath: WritableKeyPath<SocialPrivatePrivacySettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { privacyService.settings[keyPath: keyPath] },
            set: { newValue in
                Task {
                    do {
                        _ = try await privacyService.modifySettings { $0[keyPath: keyPath] = newValue }
                    } catch {
                        localStatusMessage = SocialErrorMessage.localized(error)
                    }
                }
            }
        )
    }

    private func exportPersonalData() async {
        do {
            let data = try await profileService.exportPersonalDataJSON(privacyService: privacyService)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "opentune-social-data.json"
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url, options: .atomic)
                localStatusMessage = "Exported personal data to \(url.lastPathComponent)."
            }
        } catch {
            localStatusMessage = SocialErrorMessage.localized(error)
        }
    }
}

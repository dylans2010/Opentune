import OpenAuthKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct SocialSettingsView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @EnvironmentObject private var authManager: OpenAuthManager
    @Environment(\.openSocial) private var openSocial

    @State private var exportedJSON: String?
    @State private var showingExportSheet = false
    @State private var showingAccountBoard = false
    @State private var confirmDeleteAccount = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var privacy: SocialPrivatePrivacySettings { ecosystem.privacyService.settings }
    private var auth0: OpenAuthDiagnostics { OpenAuthConfiguration.diagnostics() }

    private var firebaseStatus: String {
        switch ecosystem.configurationState {
        case .configured: return "Connected (production)"
        case .emulator: return "Connected (local emulator)"
        case .unconfigured(let reason): return "Not configured: \(reason)"
        case .failed(let message): return "Configuration failed: \(message)"
        }
    }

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

            // Connection (Firebase + Auth0)
            Section("Connection") {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: ecosystem.configurationState.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ecosystem.configurationState.isReady ? AppTheme.textAccent : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Firebase")
                            .font(.subheadline.weight(.semibold))
                        Text(firebaseStatus)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .accessibilityElement(children: .combine)

                LabeledContent("Auth0", value: auth0.isConfigured ? "Configured" : "Not configured")
                LabeledContent("Auth0 Tenant", value: auth0.maskedDomain ?? "—")
                LabeledContent("Callback Scheme") {
                    Text(auth0.redirectScheme)
                        .foregroundStyle(auth0.isRedirectSchemeRegistered ? AppTheme.subtle : .orange)
                }
                if !auth0.isRedirectSchemeRegistered {
                    Text("The callback scheme is missing from Info.plist, so Universal Login cannot return to this app.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(auth0.callbackURLTemplate)
                    .font(.caption2.monospaced())
                    .foregroundStyle(AppTheme.subtle)
                    .textSelection(.enabled)
            }

            // 1. Account
            Section("Account") {
                if let user = authManager.currentUser {
                    NavigationLink(value: SocialDestination.account) {
                        Label("Manage Account", systemImage: "person.crop.circle")
                    }
                    LabeledContent("Account", value: user.displayName)
                    if let email = user.email, !email.isEmpty {
                        LabeledContent("Email", value: email)
                    }
                    Button("Sign Out", role: .destructive) {
                        Task { await authManager.signOut() }
                    }
                } else {
                    Button {
                        showingAccountBoard = true
                    } label: {
                        Label("Sign In or Create Account", systemImage: "person.crop.circle.badge.plus")
                    }
                    LabeledContent("Status", value: "Signed Out")
                }
            }

            // 2. Profile
            Section("Profile") {
                NavigationLink(value: SocialDestination.account) {
                    Label("Edit Display Name, Bio & Username", systemImage: "pencil")
                }
                visibilityPicker("Profile Visibility", selection: privacy.profileVisibility) { newVal in
                    updatePrivacy { $0.profileVisibility = newVal }
                }
            }

            // 3. Friends
            Section("Friends") {
                NavigationLink(value: SocialDestination.friends) {
                    Label("Manage Friends & Requests", systemImage: "person.2")
                }
                visibilityPicker("Who Can Send Friend Requests", selection: privacy.friendshipPreference) { newVal in
                    updatePrivacy { $0.friendshipPreference = newVal }
                }
            }

            // 4. Listening Status
            Section("Listening Status") {
                Toggle("Incognito Listening", isOn: $socialCenter.incognitoListening)
                visibilityPicker("Listening Activity Visibility", selection: privacy.listeningVisibility) { newVal in
                    updatePrivacy { $0.listeningVisibility = newVal }
                }
                Toggle("Allow Friends to Listen Along", isOn: Binding(
                    get: { privacy.allowListenAlong },
                    set: { val in updatePrivacy { $0.allowListenAlong = val } }
                ))
            }

            // 5. Discoverability
            Section("Discoverability") {
                visibilityPicker("Online Presence Visibility", selection: privacy.presenceVisibility) { newVal in
                    updatePrivacy { $0.presenceVisibility = newVal }
                }
                Toggle("Appear Invisible", isOn: Binding(
                    get: { privacy.invisibleMode },
                    set: { val in updatePrivacy { $0.invisibleMode = val } }
                ))
            }

            // 6. Messaging
            Section("Messaging") {
                visibilityPicker("Who Can Message You", selection: privacy.messagingPreference) { newVal in
                    updatePrivacy { $0.messagingPreference = newVal }
                }
                Toggle("Read Receipts", isOn: Binding(
                    get: { privacy.readReceiptsEnabled },
                    set: { val in updatePrivacy { $0.readReceiptsEnabled = val } }
                ))
            }

            // 7. Notifications
            Section("Notifications") {
                NavigationLink(value: SocialDestination.notifications) {
                    Label("Notifications Inbox", systemImage: "bell")
                }
                Button("Refresh Push Token") {
                    Task {
                        do {
                            _ = try await ecosystem.notificationService.refreshAndRegisterFCMToken()
                            statusMessage = "Push notifications token refreshed."
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }
            }

            // 8. Privacy
            Section("Privacy") {
                visibilityPicker("Session & Room Invites From", selection: privacy.allowSessionInvitesFrom) { newVal in
                    updatePrivacy { $0.allowSessionInvitesFrom = newVal }
                }
                Toggle("Allow Taste Blending", isOn: Binding(
                    get: { privacy.allowTasteBlending },
                    set: { val in updatePrivacy { $0.allowTasteBlending = val } }
                ))
            }

            // 9. Blocked Users
            Section("Blocked Users") {
                if ecosystem.moderationService.blockedUsers.isEmpty {
                    Text("No blocked users.")
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(ecosystem.moderationService.blockedUsers) { record in
                        HStack {
                            Text(record.blockedUserId)
                            Spacer()
                            Button("Unblock") {
                                Task {
                                    do {
                                        try await ecosystem.moderationService.unblockUser(record.blockedUserId)
                                        statusMessage = "User unblocked."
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

            // 10. Music Drop
            Section("Music Drop") {
                Toggle("Allow Nearby Discovery", isOn: Binding(
                    get: { privacy.allowNearbyDiscovery },
                    set: { val in updatePrivacy { $0.allowNearbyDiscovery = val } }
                ))
                Picker("Nearby Visibility", selection: Binding(
                    get: { ecosystem.musicDropService.discoverability },
                    set: { ecosystem.musicDropService.setDiscoverability($0) }
                )) {
                    Text("Off").tag(MusicDropDiscoverability.off)
                    Text("Friends Only").tag(MusicDropDiscoverability.friendsOnly)
                    Text("Everyone").tag(MusicDropDiscoverability.everyoneNearby)
                }
                NavigationLink(value: SocialDestination.musicDrop) {
                    Label("Open Music Drop", systemImage: "dot.radiowaves.left.and.right")
                }
            }

            // 11. Shared Playlists
            Section("Shared Playlists") {
                NavigationLink(value: SocialDestination.sharedPlaylists) {
                    Label("Shared Playlists & SharePlay", systemImage: "music.note.list")
                }
                LabeledContent(
                    "Active Session",
                    value: socialCenter.activeSharedSession?.title ?? (ecosystem.sharePlayService.isSharePlayActive ? "SharePlay" : "None")
                )
            }

            // 12. Data Management
            Section("Data Management") {
                Button {
                    exportPersonalData()
                } label: {
                    Label("Export Social Data (JSON)", systemImage: "square.and.arrow.up")
                }

                Button("Clear Disposable Social Cache") {
                    Task {
                        await ecosystem.cacheManager.purgeAll()
                        statusMessage = "Social cache cleared."
                    }
                }
            }

            // 13. Account Deletion
            Section {
                Button("Delete Social Account", role: .destructive) {
                    confirmDeleteAccount = true
                }
                .disabled(!authManager.isAuthenticated && !socialCenter.isSignedIn)
            } header: {
                Text("Account Deletion")
            } footer: {
                Text("Permanently removes your social account and signs you out on this device. Your local OpenTune library is unaffected.")
            }
        }
        .navigationTitle("Social Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete your OpenTune Social account?", isPresented: $confirmDeleteAccount, titleVisibility: .visible) {
            Button("Delete Account Permanently", role: .destructive) {
                deleteAccount()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone. Your local music library and playlists will remain on your device.")
        }
        .sheet(isPresented: $showingAccountBoard) {
            OpenTuneAccountBoard()
        }
        .sheet(isPresented: $showingExportSheet) {
            NavigationStack {
                ScrollView {
                    Text(exportedJSON ?? "")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle("Exported Social Data")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showingExportSheet = false }
                    }
                    if let exportedJSON {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            ShareLink(item: exportedJSON) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
        }
    }

    private func visibilityPicker(
        _ title: String,
        selection: VisibilityScope,
        onChange: @escaping (VisibilityScope) -> Void
    ) -> some View {
        Picker(title, selection: Binding(get: { selection }, set: onChange)) {
            Text("Everyone").tag(VisibilityScope.everyone)
            Text("Friends Only").tag(VisibilityScope.friendsOnly)
            Text("Nobody").tag(VisibilityScope.nobody)
        }
    }

    private func updatePrivacy(_ mutate: @escaping (inout SocialPrivatePrivacySettings) -> Void) {
        errorMessage = nil
        Task {
            do {
                _ = try await ecosystem.privacyService.modifySettings(mutate)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func exportPersonalData() {
        errorMessage = nil
        Task {
            do {
                let data = try await ecosystem.profileService.exportPersonalDataJSON(privacyService: ecosystem.privacyService)
                exportedJSON = String(data: data, encoding: .utf8) ?? "{}"
                showingExportSheet = true
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func deleteAccount() {
        errorMessage = nil
        Task {
            do {
                try await ecosystem.authService.deleteAccount()
                await authManager.signOut()
                statusMessage = "Social account deleted."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

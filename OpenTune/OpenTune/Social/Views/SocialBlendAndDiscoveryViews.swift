import OpenSocialKit
import OpenTuneCore
import SwiftUI

// MARK: - Blend Hub

struct SocialBlendView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var blendTitle = ""
    @State private var selectedFriendIds: Set<String> = []
    @State private var isBusy = false
    @State private var errorMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var blendService: BlendService { ecosystem.blendService }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if !blendService.pendingInvitations.isEmpty {
                Section("Blend Invitations (\(blendService.pendingInvitations.count))") {
                    ForEach(blendService.pendingInvitations) { invite in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(invite.targetTitle).font(.body.weight(.medium))
                                Text("From \(invite.inviterUserId)").font(.caption).foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            Button("Accept") {
                                Task {
                                    do {
                                        let session = try await blendService.acceptInvitation(invite)
                                        openSocial?(.blendDetail(id: session.id))
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("Decline") {
                                Task { try? await blendService.declineInvitation(invite) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Create a Blend") {
                TextField("Blend Title (e.g. Weekend Mix)", text: $blendTitle)
                if !ecosystem.friendshipService.friendships.isEmpty {
                    ForEach(ecosystem.friendshipService.friendships) { friendship in
                        let name = friendship.nickname
                            ?? ecosystem.profileService.observedProfiles[friendship.friendUserId]?.displayName
                            ?? friendship.friendUserId
                        let selected = selectedFriendIds.contains(friendship.friendUserId)
                        Button {
                            if selected { selectedFriendIds.remove(friendship.friendUserId) }
                            else { selectedFriendIds.insert(friendship.friendUserId) }
                        } label: {
                            HStack {
                                Text(name).foregroundStyle(AppTheme.primaryText)
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? AppTheme.textAccent : AppTheme.subtle)
                            }
                        }
                    }
                }
                Button {
                    createBlend()
                } label: {
                    HStack {
                        Spacer()
                        if isBusy { ProgressView() }
                        else { Label("Create Blend", systemImage: "sparkles").fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(isBusy)
            }

            Section("Your Blends (\(blendService.blends.count))") {
                if blendService.blends.isEmpty {
                    ContentUnavailableView {
                        Label("No Blends Yet", systemImage: "circle.lefthalf.filled.righthalf.striped.horizontal")
                    } description: {
                        Text("Create a Blend with friends to compare taste compatibility and build a shared playlist.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(blendService.blends) { blend in
                        NavigationLink(value: SocialDestination.blendDetail(id: blend.id)) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(blend.title).font(.body.weight(.semibold))
                                    Text("\(blend.memberIds.count) members · \(blend.tracks.count) tracks")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                if let score = blend.compatibility?.score {
                                    Text("\(Int((score * 100).rounded()))%")
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(AppTheme.textAccent)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Blend")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func createBlend() {
        let title = blendTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let created = try await blendService.createBlend(
                    title: title.isEmpty ? "OpenTune Blend" : title,
                    invitedUserIds: Array(selectedFriendIds)
                )
                blendTitle = ""
                selectedFriendIds.removeAll()
                openSocial?(.blendDetail(id: created.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

// MARK: - Blend Detail View

struct SocialBlendDetailView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter

    let blendId: String

    @State private var blend: BlendSession?
    @State private var discoveryIntensity = 0.35
    @State private var familiarityBalance = 0.65
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var blendService: BlendService { ecosystem.blendService }
    private var breakdown: BlendCompatibilityBreakdown? { blendService.latestBreakdowns[blendId] }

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

            if let blend {
                compatibilitySection(blend)
                tuningSection
                tracksSection(blend)
            } else {
                Section {
                    ProgressView("Loading Blend…")
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
        }
        .navigationTitle(blend?.title ?? "Blend")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ShareLink(item: blendService.shareBlendLink(blendId: blendId)) {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .task { await loadBlend() }
    }

    @ViewBuilder
    private func compatibilitySection(_ blend: BlendSession) -> some View {
        Section("Taste Compatibility") {
            let score = breakdown?.normalizedScore ?? blend.compatibility?.score
            if let score {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(Int((score * 100).rounded()))%")
                            .font(.largeTitle.bold().monospacedDigit())
                            .foregroundStyle(AppTheme.textAccent)
                        Text("Match")
                            .font(.headline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    if let summary = breakdown?.summaryText ?? blend.compatibility?.summaryText, !summary.isEmpty {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.primaryText)
                    }
                    if let breakdown {
                        HStack(spacing: AppSpacing.md) {
                            metricPill(label: "Artists", value: breakdown.artistOverlapScore)
                            metricPill(label: "Genres", value: breakdown.genreOverlapScore)
                            metricPill(label: "Audio", value: breakdown.audioAffinityScore)
                        }
                        .padding(.top, 4)
                    }
                    if let sharedArtists = blend.compatibility?.sharedArtists, !sharedArtists.isEmpty {
                        Text("Shared Artists: \(sharedArtists.prefix(5).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    if let sharedGenres = blend.compatibility?.sharedGenres, !sharedGenres.isEmpty {
                        Text("Shared Genres: \(sharedGenres.prefix(5).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .padding(.vertical, 4)
            } else {
                Text("Sync your taste profile and refresh to compute compatibility.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            Button {
                exportBlend()
            } label: {
                Label("Export to Local Playlist", systemImage: "square.and.arrow.down")
            }
            .disabled(blend.tracks.isEmpty)
        }
    }

    private func metricPill(label: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(AppTheme.subtle)
            Text("\(Int((value * 100).rounded()))%").font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
    }

    private var tuningSection: some View {
        Section("Blend Balance") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Discovery Intensity")
                    Spacer()
                    Text("\(Int((discoveryIntensity * 100).rounded()))%").monospacedDigit()
                }
                Slider(value: $discoveryIntensity, in: 0...1)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Familiarity")
                    Spacer()
                    Text("\(Int((familiarityBalance * 100).rounded()))%").monospacedDigit()
                }
                Slider(value: $familiarityBalance, in: 0...1)
            }
            Button {
                refreshBlend()
            } label: {
                HStack {
                    Spacer()
                    if isBusy { ProgressView() }
                    else { Label("Sync Taste & Refresh Blend", systemImage: "arrow.clockwise") }
                    Spacer()
                }
            }
            .disabled(isBusy)
        }
    }

    private func tracksSection(_ blend: BlendSession) -> some View {
        Section("Blended Tracks (\(blend.tracks.count))") {
            if blend.tracks.isEmpty {
                Text("No tracks generated yet. Tap Refresh Blend above.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                Button {
                    player.play(blend.tracks.map { $0.track.toSong() }, source: .named(blend.title))
                } label: {
                    Label("Play All", systemImage: "play.fill")
                }

                ForEach(blend.tracks) { rec in
                    Button {
                        player.play(blend.tracks.map { $0.track.toSong() }, from: blend.tracks.firstIndex(of: rec) ?? 0, source: .named(blend.title))
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: rec.track.artworkURL?.absoluteString, size: Art.row)
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.track.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                Text(rec.track.artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                                if let reason = rec.reason, !reason.isEmpty {
                                    Text(reason)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textAccent)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func loadBlend() async {
        if let cached = blendService.blends.first(where: { $0.id == blendId }) {
            blend = cached
            return
        }
        do {
            blend = try await blendService.fetchBlend(id: blendId)
        } catch {
            errorMessage = SocialErrorMessage.localized(error)
        }
    }

    private func refreshBlend() {
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        Task {
            defer { isBusy = false }
            do {
                _ = try? await blendService.syncLocalTasteSummary(forBlendId: blendId)
                let options = BlendCalculator.SelectionOptions(
                    targetCount: 30,
                    discoveryIntensity: discoveryIntensity,
                    familiarityBalance: familiarityBalance
                )
                blend = try await blendService.refreshBlend(blendId: blendId, options: options)
                statusMessage = "Blend refreshed."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func exportBlend() {
        Task {
            do {
                _ = try await blendService.exportBlendToLocalPlaylist(blendId: blendId)
                statusMessage = "Exported Blend to your local Library."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

// MARK: - Group Discovery Hub & Session

struct SocialGroupDiscoveryView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var sessionTitle = ""
    @State private var joinSessionId = ""
    @State private var discoveryIntensity = 0.65
    @State private var familiarityBalance = 0.45
    @State private var isBusy = false
    @State private var errorMessage: String?

    private var discoveryService: GroupDiscoveryService { socialCenter.ecosystem.groupDiscoveryService }

    var body: some View {
        Form {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if let active = discoveryService.activeSession {
                Section("Active Discovery Session") {
                    NavigationLink(value: SocialDestination.groupDiscoverySession(id: active.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(active.title).font(.headline)
                            Text("\(active.participantIds.count) participants · \(active.tracks.count) picks")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textAccent)
                        }
                    }
                }
            }

            Section("Start Group Discovery") {
                TextField("Session Title", text: $sessionTitle)
                VStack(alignment: .leading) {
                    Text("Discovery Intensity: \(Int((discoveryIntensity * 100).rounded()))%")
                        .font(.caption)
                    Slider(value: $discoveryIntensity, in: 0...1)
                }
                VStack(alignment: .leading) {
                    Text("Familiarity: \(Int((familiarityBalance * 100).rounded()))%")
                        .font(.caption)
                    Slider(value: $familiarityBalance, in: 0...1)
                }
                Button {
                    createSession()
                } label: {
                    HStack {
                        Spacer()
                        if isBusy { ProgressView() }
                        else { Label("Start Discovery Session", systemImage: "sparkles.rectangle.stack").fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(isBusy)
            }

            Section("Join Session by ID") {
                HStack {
                    TextField("Session ID", text: $joinSessionId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Join") { join() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isBusy || joinSessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .navigationTitle("Group Discovery")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func createSession() {
        let title = sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefs = GroupDiscoveryPreferences(
            discoveryIntensity: discoveryIntensity,
            familiarityBalance: familiarityBalance
        )
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let session = try await discoveryService.createSession(
                    title: title.isEmpty ? "Group Discovery" : title,
                    preferences: prefs
                )
                _ = try? await discoveryService.generateRecommendations()
                openSocial?(.groupDiscoverySession(id: session.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func join() {
        let id = joinSessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let session = try await discoveryService.joinSession(sessionId: id)
                openSocial?(.groupDiscoverySession(id: session.id))
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }
}

struct SocialGroupDiscoverySessionView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.dismiss) private var dismiss

    let sessionId: String

    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var discoveryService: GroupDiscoveryService { socialCenter.ecosystem.groupDiscoveryService }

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

            Section("Discovery Queue (\(discoveryService.rankedTracks.count))") {
                Button {
                    Task {
                        do {
                            _ = try await discoveryService.generateRecommendations()
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label("Generate Fresh Recommendations", systemImage: "sparkles")
                }

                if discoveryService.rankedTracks.isEmpty {
                    Text("No recommendations yet. Tap Generate above to discover tracks together.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(discoveryService.rankedTracks) { item in
                        VStack(alignment: .leading, spacing: AppSpacing.xs) {
                            Button {
                                player.play([item.recommendation.track.toSong()], source: .named(String(localized: "Group Discovery"), icon: "person.3.fill"))
                            } label: {
                                HStack(spacing: AppSpacing.sm) {
                                    Artwork(url: item.recommendation.track.artworkURL?.absoluteString, size: Art.row)
                                        .frame(width: 46, height: 46)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.recommendation.track.title)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(AppTheme.primaryText)
                                        Text(item.recommendation.track.artist)
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                        if let reason = item.recommendation.reason {
                                            Text(reason)
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textAccent)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: AppSpacing.xs) {
                                voteButton("Like", icon: "hand.thumbsup", vote: .like, item: item)
                                voteButton("Pass", icon: "hand.thumbsdown", vote: .pass, item: item)
                                voteButton("Save", icon: "bookmark", vote: .save, item: item)
                                Button {
                                    Task { try? await discoveryService.skipTrack(trackId: item.recommendation.track.id) }
                                } label: {
                                    Image(systemName: "forward.end")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .accessibilityLabel("Skip track")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if let recap = discoveryService.latestRecap {
                Section("Session Recap") {
                    Text("Explored \(recap.summary.totalTracksExplored) tracks · \(recap.approvedTracks.count) approved · \(recap.summary.totalSaves) saves")
                        .font(.subheadline)
                }
            }

            Section("Export & Finish") {
                Button {
                    Task {
                        do {
                            let saved = try await discoveryService.saveApprovedTracks()
                            statusMessage = "Saved \(saved.count) approved tracks to your Library."
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label("Save Approved Tracks", systemImage: "heart.circle")
                }

                Button {
                    Task {
                        do {
                            _ = try await discoveryService.exportDiscoveryPlaylist()
                            statusMessage = "Exported Group Discovery playlist to Library."
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                } label: {
                    Label("Export as Local Playlist", systemImage: "square.and.arrow.down")
                }

                Button("End Session & Build Recap", role: .destructive) {
                    Task {
                        do {
                            _ = try await discoveryService.endSession()
                            statusMessage = "Session ended and recap generated."
                        } catch {
                            errorMessage = SocialErrorMessage.localized(error)
                        }
                    }
                }

                Button("Leave Session", role: .destructive) {
                    Task {
                        await discoveryService.leaveSession()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(discoveryService.activeSession?.title ?? "Group Discovery")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if discoveryService.activeSession?.id != sessionId {
                _ = try? await discoveryService.joinSession(sessionId: sessionId)
            }
        }
    }

    private func voteButton(_ label: String, icon: String, vote: GroupDiscoveryTrack.Vote, item: GroupDiscoveryTrack) -> some View {
        let uid = socialCenter.currentUser?.uid ?? ""
        let isSelected = item.votes[uid] == vote
        return Button {
            Haptics.selection()
            Task {
                do {
                    try await discoveryService.vote(trackId: item.recommendation.track.id, vote: vote)
                    if vote == .save {
                        try? await discoveryService.saveTrack(item.recommendation.track)
                    }
                } catch {
                    errorMessage = SocialErrorMessage.localized(error)
                }
            }
        } label: {
            Label(label, systemImage: icon)
                .font(.caption.weight(.medium))
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? AppTheme.accent : AppTheme.subtle)
        .controlSize(.mini)
    }
}

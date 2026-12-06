import AppKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialBlendView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer

    @State private var selectedBlendId: String?
    @State private var showCreateSheet = false
    @State private var newBlendTitle = ""
    @State private var selectedInviteFriendIds: Set<String> = []

    @State private var discoveryIntensity: Double = 0.5
    @State private var familiarityBalance: Double = 0.5

    private var blendService: BlendService { socialCenter.ecosystem.blendService }
    private var friendshipService: FriendshipService { socialCenter.ecosystem.friendshipService }
    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }

    private var selectedBlend: BlendSession? {
        blendService.blends.first(where: { $0.id == selectedBlendId })
    }

    var body: some View {
        HSplitView {
            blendSidebar
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)

            blendDetailView
                .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { handlePendingDeepLinkIfNeeded() }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in handlePendingDeepLinkIfNeeded() }
        .sheet(isPresented: $showCreateSheet) { createBlendSheet }
    }

    // MARK: - Sidebar

    private var blendSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Blend")
                    .font(MacType.sectionHeading)
                Spacer()
                Button {
                    newBlendTitle = ""
                    selectedInviteFriendIds.removeAll()
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(MacGlassButtonStyle())
                .help("Create Blend")
            }
            .padding(MacSpacing.md)

            Divider()

            List(selection: $selectedBlendId) {
                if !blendService.pendingInvitations.isEmpty {
                    Section("Pending Invitations") {
                        ForEach(blendService.pendingInvitations) { inv in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(inv.targetTitle)
                                    .font(MacType.songTitle)
                                HStack(spacing: MacSpacing.xs) {
                                    Button("Accept") {
                                        Task {
                                            do {
                                                let session = try await blendService.acceptInvitation(inv)
                                                selectedBlendId = session.id
                                            } catch {
                                                socialCenter.presentError(error)
                                            }
                                        }
                                    }
                                    .buttonStyle(MacGlassButtonStyle(prominent: true))

                                    Button("Decline") {
                                        Task { try? await blendService.declineInvitation(inv) }
                                    }
                                    .buttonStyle(MacGlassButtonStyle())
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Your Blends") {
                    if blendService.blends.isEmpty {
                        Text("Create a Blend to combine your music taste with friends.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    } else {
                        ForEach(blendService.blends) { blend in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(blend.title)
                                    .font(MacType.songTitle)
                                HStack {
                                    Text("\(blend.memberIds.count) members")
                                    if let compat = blend.compatibility {
                                        Text("· \(Int((compat.score * 100).rounded()))% match")
                                            .foregroundStyle(MacTheme.textAccent)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(MacTheme.subtle)
                            }
                            .tag(blend.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var blendDetailView: some View {
        if let blend = selectedBlend {
            let breakdown = blendService.latestBreakdowns[blend.id]
            ScrollView {
                VStack(alignment: .leading, spacing: MacSpacing.lg) {
                    // Header
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(blend.title)
                                .font(MacType.pageTitle)
                            Text("\(blend.memberIds.count) listeners · Refreshed \(blend.refreshedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.subheadline)
                                .foregroundStyle(MacTheme.subtle)
                        }
                        Spacer()
                        HStack(spacing: MacSpacing.xs) {
                            Button {
                                player.playAll(blend.tracks.map(\.track.asSong))
                            } label: {
                                Label("Play", systemImage: "play.fill")
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                            .disabled(blend.tracks.isEmpty)

                            Button {
                                Task { await exportBlend(blend) }
                            } label: {
                                Label("Export Playlist", systemImage: "square.and.arrow.down")
                            }
                            .buttonStyle(MacGlassButtonStyle())
                            .disabled(blend.tracks.isEmpty)

                            Button {
                                let url = blendService.shareBlendLink(blendId: blend.id)
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                socialCenter.showStatusBanner("Blend link copied to clipboard")
                            } label: {
                                Label("Copy Link", systemImage: "link")
                            }
                            .buttonStyle(MacGlassButtonStyle())
                        }
                    }

                    // Compatibility Breakdown Card
                    compatibilityCard(blend: blend, breakdown: breakdown)

                    // Tuning Sliders + Refresh
                    VStack(alignment: .leading, spacing: MacSpacing.sm) {
                        HStack {
                            Text("Blend Tuning")
                                .font(MacType.sectionHeading)
                            Spacer()
                            Button("Sync My Taste") {
                                Task {
                                    do {
                                        _ = try await blendService.syncLocalTasteSummary(forBlendId: blend.id)
                                        socialCenter.showStatusBanner("Synced your taste summary")
                                    } catch {
                                        socialCenter.presentError(error)
                                    }
                                }
                            }
                            .buttonStyle(MacGlassButtonStyle())

                            Button(blendService.isBusy ? "Refreshing…" : "Refresh Blend") {
                                Task { await refreshBlend(blend) }
                            }
                            .buttonStyle(MacGlassButtonStyle(prominent: true))
                            .disabled(blendService.isBusy)
                        }

                        VStack(spacing: MacSpacing.sm) {
                            HStack {
                                Text("Discovery Intensity")
                                    .font(.subheadline)
                                    .frame(width: 150, alignment: .leading)
                                Slider(value: $discoveryIntensity, in: 0...1)
                                    .tint(MacTheme.accent)
                                Text("\(Int((discoveryIntensity * 100).rounded()))%")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 40, alignment: .trailing)
                            }
                            HStack {
                                Text("Familiarity Balance")
                                    .font(.subheadline)
                                    .frame(width: 150, alignment: .leading)
                                Slider(value: $familiarityBalance, in: 0...1)
                                    .tint(MacTheme.accent)
                                Text("\(Int((familiarityBalance * 100).rounded()))%")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                    }
                    .padding(MacSpacing.md)
                    .macGlassCard(cornerRadius: MacRadius.md)

                    // Tracks with Explanations
                    VStack(alignment: .leading, spacing: MacSpacing.sm) {
                        Text("Blended Tracks (\(blend.tracks.count))")
                            .font(MacType.sectionHeading)

                        if blend.tracks.isEmpty {
                            ContentUnavailableView(
                                "No Blended Tracks Yet",
                                systemImage: "sparkles",
                                description: Text("Sync your taste and click Refresh Blend to generate personalized tracks.")
                            )
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .macGlassCard(cornerRadius: MacRadius.md)
                        } else {
                            LazyVStack(spacing: MacSpacing.xs) {
                                ForEach(blend.tracks) { rec in
                                    HStack(spacing: MacSpacing.sm) {
                                        MacArtworkImage(url: rec.track.artworkURL?.absoluteString, size: 42, cornerRadius: MacRadius.xs)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(rec.track.title)
                                                    .font(MacType.songTitle)
                                                    .lineLimit(1)
                                                if rec.isDiscovery {
                                                    Text("Discovery")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(MacTheme.textAccent)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1)
                                                        .background(MacTheme.accent.opacity(0.14), in: Capsule())
                                                }
                                            }
                                            Text(rec.track.artist)
                                                .font(.caption)
                                                .foregroundStyle(MacTheme.subtle)
                                            if let reason = rec.reason, !reason.isEmpty {
                                                Text(reason)
                                                    .font(.caption2)
                                                    .foregroundStyle(MacTheme.textAccent)
                                            }
                                        }
                                        Spacer()
                                        Button {
                                            player.play(rec.track.asSong)
                                        } label: {
                                            Image(systemName: "play.fill")
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(MacSpacing.sm)
                                    .macGlassCard(cornerRadius: MacRadius.sm)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, MacSpacing.lg)
                .padding(.top, MacSpacing.lg)
                .padding(.bottom, 100)
            }
        } else {
            ContentUnavailableView(
                "Select a Blend",
                systemImage: "circle.lefthalf.filled.righthalf.striped.horizontal",
                description: Text("Choose a Blend on the left or create a new Blend with friends.")
            )
        }
    }

    private func compatibilityCard(blend: BlendSession, breakdown: BlendCompatibilityBreakdown?) -> some View {
        let score = breakdown?.normalizedScore ?? blend.compatibility?.score ?? 0
        let sharedArtists = breakdown?.sharedArtists ?? blend.compatibility?.sharedArtists ?? []
        let sharedGenres = breakdown?.sharedGenres ?? blend.compatibility?.sharedGenres ?? []
        let summary = breakdown?.summaryText ?? blend.compatibility?.summaryText ?? "Sync taste profiles and refresh to calculate compatibility."

        return VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack(spacing: MacSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Musical Compatibility")
                        .font(MacType.sectionHeading)
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                }
                Spacer()
                Text("\(Int((score * 100).rounded()))%")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(MacTheme.accent)
            }

            if let breakdown {
                HStack(spacing: MacSpacing.lg) {
                    metricPill(title: "Artist Overlap", value: "\(Int((breakdown.artistOverlapScore * 100).rounded()))%")
                    metricPill(title: "Genre Overlap", value: "\(Int((breakdown.genreOverlapScore * 100).rounded()))%")
                    metricPill(title: "Audio Affinity", value: "\(Int((breakdown.audioAffinityScore * 100).rounded()))%")
                }
            }

            if !sharedArtists.isEmpty {
                Text("Shared Artists: \(sharedArtists.prefix(6).joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(MacTheme.primaryText)
            }
            if !sharedGenres.isEmpty {
                Text("Shared Genres: \(sharedGenres.prefix(6).joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
            }
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md, tint: MacTheme.accent.opacity(0.10))
    }

    private func metricPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(MacTheme.subtle)
            Text(value)
                .font(.headline.monospacedDigit())
        }
        .padding(.horizontal, MacSpacing.sm)
        .padding(.vertical, MacSpacing.xs)
        .background(MacTheme.elevatedSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: MacRadius.sm))
    }

    // MARK: - Create Sheet

    private var createBlendSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Create a Blend")
                .font(MacType.sectionHeading)

            TextField("Blend Title (e.g. Weekend Mix)", text: $newBlendTitle)
                .textFieldStyle(.roundedBorder)

            if !friendshipService.friendships.isEmpty {
                Text("Invite Friends (optional)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.subtle)

                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(friendshipService.friendships) { friend in
                            let name = friend.nickname ?? profileService.observedProfiles[friend.friendUserId]?.displayName ?? friend.friendUserId
                            let isSelected = selectedInviteFriendIds.contains(friend.friendUserId)
                            Button {
                                if isSelected {
                                    selectedInviteFriendIds.remove(friend.friendUserId)
                                } else {
                                    selectedInviteFriendIds.insert(friend.friendUserId)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSelected ? MacTheme.accent : MacTheme.subtle)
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
                .frame(maxHeight: 160)
            }

            HStack {
                Spacer()
                Button("Cancel") { showCreateSheet = false }
                Button("Create Blend") {
                    Task {
                        do {
                            let title = newBlendTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            let blend = try await blendService.createBlend(
                                title: title.isEmpty ? "New Blend" : title,
                                invitedUserIds: Array(selectedInviteFriendIds)
                            )
                            selectedBlendId = blend.id
                            showCreateSheet = false
                            socialCenter.showStatusBanner("Created Blend \"\(blend.title)\"")
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 420)
    }

    // MARK: - Actions

    private func handlePendingDeepLinkIfNeeded() {
        if case .blend(let blendId) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            selectedBlendId = blendId
            Task {
                _ = try? await blendService.fetchBlend(id: blendId)
            }
        }
    }

    private func refreshBlend(_ blend: BlendSession) async {
        do {
            let options = BlendCalculator.SelectionOptions(
                discoveryIntensity: discoveryIntensity,
                familiarityBalance: familiarityBalance
            )
            _ = try await blendService.refreshBlend(blendId: blend.id, options: options)
            socialCenter.showStatusBanner("Blend refreshed")
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func exportBlend(_ blend: BlendSession) async {
        do {
            _ = try await blendService.exportBlendToLocalPlaylist(blendId: blend.id)
            socialCenter.showStatusBanner("Exported \"\(blend.title)\" to your local library")
        } catch {
            socialCenter.presentError(error)
        }
    }
}

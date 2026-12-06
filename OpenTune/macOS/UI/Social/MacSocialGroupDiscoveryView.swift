import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialGroupDiscoveryView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer

    @State private var sessionTitle = ""
    @State private var seedGenresText = ""
    @State private var discoveryIntensity: Double = 0.6
    @State private var familiarityBalance: Double = 0.4
    @State private var joinSessionIdInput = ""

    private var discoveryService: GroupDiscoveryService { socialCenter.ecosystem.groupDiscoveryService }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                MacSocialHeader(
                    title: "Group Discovery",
                    subtitle: "Explore fresh recommendations together, vote on tracks in real time, and export your favorites."
                )

                if let session = discoveryService.activeSession {
                    activeSessionView(session)
                } else {
                    createAndJoinView
                }

                if let recap = discoveryService.latestRecap {
                    recapCard(recap)
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .onAppear { handlePendingDeepLinkIfNeeded() }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in handlePendingDeepLinkIfNeeded() }
    }

    // MARK: - Create & Join

    private var createAndJoinView: some View {
        HStack(alignment: .top, spacing: MacSpacing.lg) {
            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                Text("Start Group Discovery")
                    .font(MacType.sectionHeading)

                TextField("Session Title (e.g. Late Night Finds)", text: $sessionTitle)
                    .textFieldStyle(.roundedBorder)

                TextField("Seed Genres (comma-separated, optional)", text: $seedGenresText)
                    .textFieldStyle(.roundedBorder)

                VStack(spacing: MacSpacing.xs) {
                    HStack {
                        Text("Discovery Intensity")
                            .font(.caption)
                            .frame(width: 130, alignment: .leading)
                        Slider(value: $discoveryIntensity, in: 0...1)
                            .tint(MacTheme.accent)
                        Text("\(Int((discoveryIntensity * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 36, alignment: .trailing)
                    }
                    HStack {
                        Text("Familiarity Balance")
                            .font(.caption)
                            .frame(width: 130, alignment: .leading)
                        Slider(value: $familiarityBalance, in: 0...1)
                            .tint(MacTheme.accent)
                        Text("\(Int((familiarityBalance * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 36, alignment: .trailing)
                    }
                }

                Button(discoveryService.isBusy ? "Starting…" : "Create Session") {
                    Task { await createSession() }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(discoveryService.isBusy)
                .padding(.top, MacSpacing.xs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.md)

            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                Text("Join Existing Session")
                    .font(MacType.sectionHeading)
                TextField("Session ID", text: $joinSessionIdInput)
                    .textFieldStyle(.roundedBorder)
                Button("Join Session") {
                    Task { await joinSession(id: joinSessionIdInput.trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(joinSessionIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || discoveryService.isBusy)
            }
            .frame(width: 300, alignment: .leading)
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.md)
        }
    }

    // MARK: - Active Session

    private func activeSessionView(_ session: GroupDiscoverySession) -> some View {
        VStack(alignment: .leading, spacing: MacSpacing.lg) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(MacType.sectionHeading)
                    Text("\(session.participantIds.count) participants · \(discoveryService.rankedTracks.count) tracks in queue")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
                Spacer()
                HStack(spacing: MacSpacing.xs) {
                    Button(discoveryService.isBusy ? "Generating…" : "Generate Tracks") {
                        Task {
                            do {
                                _ = try await discoveryService.generateRecommendations()
                            } catch {
                                socialCenter.presentError(error)
                            }
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))
                    .disabled(discoveryService.isBusy)

                    Button("Export Playlist") {
                        Task {
                            do {
                                _ = try await discoveryService.exportDiscoveryPlaylist()
                                socialCenter.showStatusBanner("Exported Group Discovery playlist")
                            } catch {
                                socialCenter.presentError(error)
                            }
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle())

                    Button("Continue Solo") {
                        Task {
                            do {
                                _ = try await discoveryService.continueIndividually(queueOnPlaybackBridge: true)
                                socialCenter.showStatusBanner("Queued remaining discovery tracks locally")
                            } catch {
                                socialCenter.presentError(error)
                            }
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle())

                    Button("End Session", role: .destructive) {
                        Task {
                            do {
                                _ = try await discoveryService.endSession()
                            } catch {
                                socialCenter.presentError(error)
                            }
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }
            }
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.md, tint: MacTheme.accent.opacity(0.10))

            // Ranked Queue
            if discoveryService.rankedTracks.isEmpty {
                ContentUnavailableView(
                    "No Recommendations Yet",
                    systemImage: "sparkles",
                    description: Text("Click Generate Tracks to build a live recommendation queue for this group.")
                )
                .frame(maxWidth: .infinity, minHeight: 180)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                LazyVStack(spacing: MacSpacing.xs) {
                    ForEach(discoveryService.rankedTracks) { item in
                        let track = item.recommendation.track
                        let likes = item.votes.values.filter { $0 == .like || $0 == .save }.count
                        let passes = item.votes.values.filter { $0 == .pass }.count
                        HStack(spacing: MacSpacing.sm) {
                            MacArtworkImage(url: track.artworkURL?.absoluteString, size: 42, cornerRadius: MacRadius.xs)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(MacType.songTitle)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                                if let reason = item.recommendation.reason {
                                    Text(reason)
                                        .font(.caption2)
                                        .foregroundStyle(MacTheme.textAccent)
                                }
                            }
                            Spacer()

                            HStack(spacing: MacSpacing.xs) {
                                Button {
                                    player.play(track.asSong)
                                } label: {
                                    Image(systemName: "play.fill")
                                }
                                .buttonStyle(MacGlassButtonStyle())

                                Button {
                                    Task { try? await discoveryService.vote(trackId: track.id, vote: .like) }
                                } label: {
                                    Label("\(likes)", systemImage: "hand.thumbsup")
                                }
                                .buttonStyle(MacGlassButtonStyle())

                                Button {
                                    Task { try? await discoveryService.vote(trackId: track.id, vote: .pass) }
                                } label: {
                                    Label("\(passes)", systemImage: "hand.thumbsdown")
                                }
                                .buttonStyle(MacGlassButtonStyle())

                                Button {
                                    Task {
                                        try? await discoveryService.vote(trackId: track.id, vote: .save)
                                        try? await discoveryService.saveTrack(track)
                                        socialCenter.showStatusBanner("Saved \"\(track.title)\"")
                                    }
                                } label: {
                                    Image(systemName: "heart.fill")
                                }
                                .buttonStyle(MacGlassButtonStyle())
                                .help("Save Track")

                                Button {
                                    Task { try? await discoveryService.skipTrack(trackId: track.id) }
                                } label: {
                                    Image(systemName: "forward.end")
                                }
                                .buttonStyle(MacGlassButtonStyle())
                                .help("Skip")
                            }
                        }
                        .padding(MacSpacing.sm)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                    }
                }
            }
        }
    }

    // MARK: - Recap

    private func recapCard(_ recap: GroupDiscoveryRecapDetails) -> some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text("Session Recap")
                    .font(MacType.sectionHeading)
                Spacer()
                Text("\(recap.summary.totalTracksExplored) tracks explored · \(recap.summary.totalSaves) saved")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
            }

            if !recap.genresExplored.isEmpty {
                Text("Genres Explored: \(recap.genresExplored.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
            }

            if !recap.approvedTracks.isEmpty {
                ForEach(recap.approvedTracks.prefix(8)) { track in
                    HStack {
                        MacArtworkImage(url: track.artworkURL?.absoluteString, size: 32, cornerRadius: MacRadius.xs)
                        VStack(alignment: .leading) {
                            Text(track.title).font(MacType.songTitle)
                            Text(track.artist).font(.caption).foregroundStyle(MacTheme.subtle)
                        }
                        Spacer()
                        Button {
                            player.play(track.asSong)
                        } label: {
                            Image(systemName: "play.fill")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    // MARK: - Actions

    private func handlePendingDeepLinkIfNeeded() {
        if case .groupDiscovery(let sid) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            Task { await joinSession(id: sid) }
        }
    }

    private func createSession() async {
        let genres = seedGenresText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let prefs = GroupDiscoveryPreferences(
            seedGenres: genres,
            discoveryIntensity: discoveryIntensity,
            familiarityBalance: familiarityBalance
        )
        let title = sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await discoveryService.createSession(
                title: title.isEmpty ? "Group Discovery" : title,
                preferences: prefs
            )
            _ = try? await discoveryService.generateRecommendations()
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func joinSession(id: String) async {
        guard !id.isEmpty else { return }
        do {
            _ = try await discoveryService.joinSession(sessionId: id)
            joinSessionIdInput = ""
        } catch {
            socialCenter.presentError(error)
        }
    }
}

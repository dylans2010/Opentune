import OpenTuneCore
import SwiftUI

struct UpcomingReleasesView: View {
    @EnvironmentObject private var library: Library
    @State private var releases: [MusicBrainzReleaseGroup] = []
    @State private var loading = true
    @State private var failed = false

    private var candidateArtistNames: [String] {
        var counts: [String: Int] = [:]
        for song in library.allLibrarySongs {
            let name = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            counts[name, default: 0] += 1
        }
        for artist in library.savedArtists {
            counts[artist.name, default: 0] += 20
        }
        return counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
        }.map(\.key)
    }

    var body: some View {
        List {
            if loading && releases.isEmpty {
                LoadingState(message: "Finding upcoming releases…")
                    .listRowBackground(Color.clear)
            } else if failed && releases.isEmpty {
                ErrorState(message: "Upcoming releases couldn't be loaded.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            } else if releases.isEmpty {
                ContentUnavailableView(
                    "No Upcoming Releases",
                    systemImage: "calendar",
                    description: Text("The music catalog doesn't currently include precise upcoming releases for your frequently played and saved artists.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(releases) { group in
                        NavigationLink(value: MusicBrainzDestination.upcomingReleaseDetail(releaseGroupID: group.id, title: group.title)) {
                            UpcomingReleaseRow(group: group)
                        }
                    }
                } header: {
                    Text("From your artists")
                } footer: {
                    Text("Release information comes from music metadata catalogs. A cataloged release does not mean it is playable yet.")
                }
            }
        }
        .navigationTitle("Upcoming Releases")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await load(force: true) }
        .task { await load() }
    }

    private func load(force: Bool = false) async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            failed = true
            return
        }
        if force {
            await engine.cache.removeMatching("release-group")
            await engine.cache.removeMatching("artist")
        }
        loading = true
        failed = false
        let result = await engine.releases.upcomingReleases(artistNames: candidateArtistNames)
        guard !Task.isCancelled else { return }
        releases = result
        loading = false
    }
}

struct UpcomingReleaseRow: View {
    let group: MusicBrainzReleaseGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(group.title)
                .font(.headline)
                .lineLimit(2)
            Text(group.artistNames)
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .lineLimit(1)
            HStack(spacing: 8) {
                if let date = group.firstReleaseDate, !date.isEmpty {
                    Label(date.displayText, systemImage: "calendar")
                }
                if !group.classification.isEmpty {
                    Text(group.classification)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(AppTheme.subtle)
        }
        .padding(.vertical, 3)
    }
}

struct AlbumCountdownView: View {
    @EnvironmentObject private var library: Library
    @PlayerHandle private var player
    let releaseGroupID: String
    let initialTitle: String

    @State private var group: MusicBrainzReleaseGroup?
    @State private var editions: [MusicBrainzRelease] = []
    @State private var artworkURL: URL?
    @State private var savedRelease: SavedMusicBrainzRelease?
    @State private var playableCatalogSong: Song?
    @State private var loading = true
    @State private var failed = false

    private var daysRemaining: Int? {
        guard let date = group?.firstReleaseDate?.date,
              group?.firstReleaseDate?.precision == .day else { return nil }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.startOfDay(for: date)
        return Calendar.current.dateComponents([.day], from: start, to: end).day
    }

    private var playableSong: Song? {
        guard let group else { return nil }
        return library.allLibrarySongs.first { song in
            MusicBrainzNormalization.normalized(song.albumName ?? "") == MusicBrainzNormalization.normalized(group.title)
                && MusicBrainzNormalization.tokenOverlap(song.artist, group.artistNames) > 0.55
        } ?? library.allLibrarySongs.first { song in
            MusicBrainzNormalization.normalized(song.title) == MusicBrainzNormalization.normalized(group.title)
                && MusicBrainzNormalization.tokenOverlap(song.artist, group.artistNames) > 0.55
        }
    }

    var body: some View {
        List {
            if let group {
                Section {
                    HStack(alignment: .center, spacing: AppSpacing.md) {
                        Artwork(url: artworkURL?.absoluteString, size: Art.card, corner: AppRadius.md)
                            .frame(width: 92, height: 92)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title)
                                .font(.title2.weight(.bold))
                                .fixedSize(horizontal: false, vertical: true)
                            if !group.artistNames.isEmpty {
                                Text(group.artistNames)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            if let date = group.firstReleaseDate, !date.isEmpty {
                                Label(date.displayText, systemImage: "calendar")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textAccent)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                if let daysRemaining {
                    Section {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(daysRemaining == 0 ? "Release day" : daysRemaining == 1 ? "1 day remaining" : daysRemaining > 1 ? "\(daysRemaining) days remaining" : "Released \(abs(daysRemaining)) days ago")
                                .font(.title3.weight(.bold))
                            if group.firstReleaseDate?.precision != .day {
                                Text("The catalog has only partial date precision, so no exact countdown is shown.")
                                    .font(.footnote)
                                    .foregroundStyle(AppTheme.subtle)
                            } else {
                                Text("Countdowns are shown by calendar day because the music catalog does not provide a trustworthy release timestamp.")
                                    .font(.footnote)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                } else if let date = group.firstReleaseDate, !date.isEmpty {
                    Section {
                        Label("The music catalog supplies this as a \(date.precision == .year ? "year" : date.precision == .month ? "month" : "partial") date, so Listenify does not invent an exact release time.", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.subtle)
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    Button {
                        Task { await toggleSaved() }
                    } label: {
                        Label(savedRelease == nil ? "Save Release" : "Saved — Remove", systemImage: savedRelease == nil ? "bookmark" : "bookmark.fill")
                    }
                    NavigationLink(value: MusicBrainzDestination.releaseGroup(id: group.id, title: group.title)) {
                        Label("Release Details", systemImage: "music.note.list")
                    }
                    NavigationLink(value: MusicBrainzDestination.albumEditions(releaseGroupID: group.id, title: group.title)) {
                        Label("Compare Editions", systemImage: "square.stack")
                    }
                    if let song = playableSong ?? playableCatalogSong {
                        Button {
                            player.play([song], source: .named(group.title, icon: "calendar"))
                        } label: {
                            Label(playableSong != nil ? "Play Library Match" : "Play Catalog Match", systemImage: "play.fill")
                        }
                    }
                }

                if !editions.isEmpty {
                    Section("Editions") {
                        ForEach(editions.prefix(5)) { release in
                            NavigationLink(value: MusicBrainzDestination.albumEditionDetail(releaseID: release.id, title: release.title)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(release.title).font(.headline)
                                    Text([release.date?.displayText, release.country, release.status].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading release…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "This release couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(initialTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            failed = true
            return
        }
        loading = true
        failed = false
        do {
            let loaded = try await engine.catalog.releaseGroup(id: releaseGroupID)
            group = loaded
            editions = (try? await engine.catalog.editions(releaseGroupID: releaseGroupID)) ?? []
            if let first = editions.first {
                artworkURL = await engine.artwork.preferredFrontURL(releaseID: first.id, priority: .visibleContent)
            }
            if artworkURL == nil {
                artworkURL = await engine.artwork.preferredFrontURL(releaseGroupID: releaseGroupID, priority: .visibleContent)
            }
            if let direct = await engine.store.savedRelease(id: releaseGroupID) {
                savedRelease = direct
            } else {
                savedRelease = await engine.releases.savedReleases().first(where: { $0.releaseGroupID == releaseGroupID })
            }
            if let releaseDate = loaded.firstReleaseDate, musicBrainzReleasePeriodEnded(releaseDate) {
                let query = "\(loaded.title) \(loaded.artistNames)"
                let candidates = (try? await MusicCatalogSearch.shared.songs(query)) ?? []
                playableCatalogSong = candidates.first { song in
                    MusicBrainzNormalization.tokenOverlap(song.albumName ?? loaded.title, loaded.title) > 0.55
                        && MusicBrainzNormalization.tokenOverlap(song.artist, loaded.artistNames) > 0.45
                }
            }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }

    private func toggleSaved() async {
        guard let engine = MusicBrainzRuntime.shared.engine, let group else { return }
        if let savedRelease {
            await MusicBrainzNotificationService.shared.cancelReminder(id: savedRelease.reminderNotificationID)
            await engine.releases.removeSaved(releaseGroupID: group.id)
            self.savedRelease = nil
        } else {
            var saved = await engine.releases.save(releaseGroup: group, artworkURL: artworkURL?.absoluteString, reminder: true)
            if let notificationID = await MusicBrainzNotificationService.shared.scheduleReminder(for: saved) {
                saved.reminderNotificationID = notificationID
                await engine.releases.updateSavedRelease(saved)
            }
            savedRelease = saved
        }
    }
}

private func musicBrainzReleasePeriodEnded(_ date: MusicBrainzPartialDate, now: Date = Date()) -> Bool {
    guard let start = date.date else { return false }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    switch date.precision {
    case .day:
        return calendar.startOfDay(for: start) < calendar.startOfDay(for: now)
    case .month:
        guard let end = calendar.date(byAdding: .month, value: 1, to: start) else { return false }
        return end <= now
    case .year:
        guard let end = calendar.date(byAdding: .year, value: 1, to: start) else { return false }
        return end <= now
    case .unknown:
        return false
    }
}

struct ReleaseCalendarView: View {
    @State private var releases: [SavedMusicBrainzRelease] = []
    @State private var loading = true

    private var grouped: [(String, [SavedMusicBrainzRelease])] {
        var buckets: [String: [SavedMusicBrainzRelease]] = [:]
        for release in releases {
            guard let date = release.releaseDate.date else { continue }
            let key: String
            switch release.releaseDate.precision {
            case .year:
                key = date.formatted(.dateTime.year())
            case .month, .day:
                key = date.formatted(.dateTime.month(.wide).year())
            case .unknown:
                key = String(localized: "Date precision unknown")
            }
            buckets[key, default: []].append(release)
        }
        return buckets.map { ($0.key, $0.value) }.sorted { lhs, rhs in
            let l = lhs.1.first?.releaseDate.date ?? .distantFuture
            let r = rhs.1.first?.releaseDate.date ?? .distantFuture
            return l < r
        }
    }

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Loading release calendar…")
                    .listRowBackground(Color.clear)
            } else if grouped.isEmpty {
                ContentUnavailableView(
                    "No Releases in Your Calendar",
                    systemImage: "calendar.badge.plus",
                    description: Text("Save upcoming releases to build your personal release calendar.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(grouped, id: \.0) { month, monthReleases in
                    Section(month) {
                        ForEach(monthReleases) { release in
                            NavigationLink(value: MusicBrainzDestination.albumCountdown(releaseGroupID: release.releaseGroupID, title: release.title)) {
                                SavedReleaseRow(release: release)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Release Calendar")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            return
        }
        loading = true
        releases = await engine.releases.savedReleases()
        loading = false
    }

}

struct SavedReleasesView: View {
    @State private var releases: [SavedMusicBrainzRelease] = []
    @State private var loading = true

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Loading saved releases…")
                    .listRowBackground(Color.clear)
            } else if releases.isEmpty {
                ContentUnavailableView(
                    "No Saved Releases",
                    systemImage: "bookmark",
                    description: Text("Save an upcoming release and Listenify will keep it here.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(releases) { release in
                    NavigationLink(value: MusicBrainzDestination.albumCountdown(releaseGroupID: release.releaseGroupID, title: release.title)) {
                        SavedReleaseRow(release: release)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            Task { await toggleReminder(for: release) }
                        } label: {
                            Label(release.reminderEnabled ? "Disable Reminder" : "Enable Reminder", systemImage: release.reminderEnabled ? "bell.slash" : "bell")
                        }
                        .tint(release.reminderEnabled ? .orange : .blue)
                    }
                }
                .onDelete { indexes in
                    Task {
                        guard let engine = MusicBrainzRuntime.shared.engine else { return }
                        for index in indexes {
                            let release = releases[index]
                            await MusicBrainzNotificationService.shared.cancelReminder(id: release.reminderNotificationID)
                            await engine.store.removeSavedRelease(id: release.id)
                        }
                        await load()
                    }
                }
            }
        }
        .navigationTitle("Saved Releases")
        .toolbar { EditButton() }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            return
        }
        loading = true
        releases = await engine.releases.savedReleases()
        loading = false
    }
    private func toggleReminder(for release: SavedMusicBrainzRelease) async {
        guard let engine = MusicBrainzRuntime.shared.engine else { return }
        var updated = release
        if release.reminderEnabled {
            await MusicBrainzNotificationService.shared.cancelReminder(id: release.reminderNotificationID)
            updated.reminderEnabled = false
            updated.reminderNotificationID = nil
        } else {
            updated.reminderEnabled = true
            if let identifier = await MusicBrainzNotificationService.shared.scheduleReminder(for: updated) {
                updated.reminderNotificationID = identifier
            }
        }
        await engine.releases.updateSavedRelease(updated)
        await load()
    }

}

struct SavedReleaseRow: View {
    let release: SavedMusicBrainzRelease

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Artwork(url: release.artworkURL, size: Art.row)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(release.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(release.artistName)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(release.releaseDate.displayText)
                    if release.reminderEnabled {
                        Label("Reminder", systemImage: "bell")
                    }
                    if release.playableSongID != nil {
                        Label("Catalog match", systemImage: "checkmark.circle")
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct MusicBrainzCatalogTrackButton: View {
    @PlayerHandle private var player
    let title: String
    let artist: String
    let durationMs: Int?

    @State private var checking = false
    @State private var unavailable = false

    var body: some View {
        Button {
            Task { await findAndPlay() }
        } label: {
            if checking {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: unavailable ? "play.slash" : "play.circle")
                    .foregroundStyle(unavailable ? AppTheme.subtle : AppTheme.textAccent)
            }
        }
        .buttonStyle(.plain)
        .disabled(checking)
        .accessibilityLabel(unavailable ? Text("No confident catalog match") : Text("Find and play catalog match"))
    }

    private func findAndPlay() async {
        checking = true
        unavailable = false
        let query = "\(title) \(artist)"
        let candidates = (try? await MusicCatalogSearch.shared.songs(query)) ?? []
        let match = candidates.first { song in
            let titleScore = MusicBrainzNormalization.tokenOverlap(song.title, title)
            let artistScore = MusicBrainzNormalization.tokenOverlap(song.artist, artist)
            guard titleScore > 0.62, artistScore > 0.45 else { return false }
            if let durationMs, song.durationMs > 0 {
                return abs(song.durationMs - Int64(durationMs)) <= 8_000
            }
            return true
        }
        checking = false
        if let match {
            player.play([match], source: .named(String(localized: "Catalog Release"), icon: "music.note.list"))
        } else {
            unavailable = true
        }
    }
}

struct UpcomingReleaseDetailView: View {
    let releaseGroupID: String
    let initialTitle: String

    @State private var group: MusicBrainzReleaseGroup?
    @State private var editions: [MusicBrainzRelease] = []
    @State private var artworkURL: URL?
    @State private var savedRelease: SavedMusicBrainzRelease?
    @State private var calendarAdded = false
    @State private var loading = true
    @State private var failed = false

    private var primaryEdition: MusicBrainzRelease? {
        editions.first { $0.status?.lowercased() == "official" } ?? editions.first
    }

    var body: some View {
        List {
            if let group {
                Section {
                    HStack(spacing: AppSpacing.md) {
                        Artwork(url: artworkURL?.absoluteString, size: Art.card, corner: AppRadius.md)
                            .frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title)
                                .font(.title2.weight(.bold))
                                .fixedSize(horizontal: false, vertical: true)
                            if !group.artistNames.isEmpty {
                                Text(group.artistNames)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            if let date = group.firstReleaseDate, !date.isEmpty {
                                Label(date.displayText, systemImage: "calendar")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textAccent)
                            }
                            if !group.classification.isEmpty {
                                Text(group.classification)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            if let disambiguation = group.disambiguation, !disambiguation.isEmpty {
                                Text(disambiguation)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("The music catalog includes this release, but cataloging does not mean playback is available.")
                }

                Section {
                    Button {
                        Task { await toggleSaved(group) }
                    } label: {
                        Label(savedRelease == nil ? "Save Release" : "Saved — Remove", systemImage: savedRelease == nil ? "bookmark" : "bookmark.fill")
                    }
                    if group.firstReleaseDate?.precision == .day {
                        Button {
                            Task { await addToCalendar(group) }
                        } label: {
                            Label(calendarAdded ? "Added to Calendar" : "Add Release Day to Calendar", systemImage: calendarAdded ? "checkmark" : "calendar.badge.plus")
                        }
                        .disabled(calendarAdded)
                    }
                    NavigationLink(value: MusicBrainzDestination.albumCountdown(releaseGroupID: group.id, title: group.title)) {
                        Label("Countdown", systemImage: "calendar")
                    }
                    NavigationLink(value: MusicBrainzDestination.albumEditions(releaseGroupID: group.id, title: group.title)) {
                        Label("Compare Editions", systemImage: "square.stack")
                    }
                    if let edition = primaryEdition {
                        NavigationLink(value: MusicBrainzDestination.additionalArtwork(releaseID: edition.id, title: group.title)) {
                            Label("Additional Artwork", systemImage: "photo.stack")
                        }
                        NavigationLink(value: MusicBrainzDestination.releaseCredits(id: edition.id, title: group.title)) {
                            Label("Credits", systemImage: "person.2")
                        }
                    }
                }

                if let edition = primaryEdition {
                    Section("Cataloged Edition") {
                        if let date = edition.date, !date.isEmpty { MusicFactRow(label: "Date", value: date.displayText) }
                        if let country = edition.country { MusicFactRow(label: "Country", value: country) }
                        if let status = edition.status { MusicFactRow(label: "Status", value: status) }
                        if edition.trackCount > 0 { MusicFactRow(label: "Tracks", value: String(edition.trackCount)) }
                        if let barcode = edition.barcode, !barcode.isEmpty { MusicFactRow(label: "Barcode", value: barcode) }
                        if let labels = edition.labelInfo?.compactMap({ info -> String? in
                            [info.label?.name, info.catalogNumber].compactMap { $0 }.joined(separator: " ")
                        }).filter({ !$0.isEmpty }), !labels.isEmpty {
                            MusicFactRow(label: "Labels", value: Array(Set(labels)).sorted().joined(separator: ", "))
                        }
                    }

                    if let media = edition.media, !media.isEmpty {
                        ForEach(media.indices, id: \.self) { mediumIndex in
                            let medium = media[mediumIndex]
                            if let tracks = medium.tracks, !tracks.isEmpty {
                                Section(medium.title ?? (media.count > 1 ? "Disc \(medium.position ?? mediumIndex + 1)" : "Tracklist")) {
                                    ForEach(tracks) { track in
                                        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
                                            Text(track.number ?? track.position.map(String.init) ?? "•")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(AppTheme.subtle)
                                                .frame(width: 28, alignment: .trailing)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(track.title)
                                                    .font(.subheadline)
                                                if let credit = track.artistCredit, !MusicBrainzArtistCredit.display(credit).isEmpty {
                                                    Text(MusicBrainzArtistCredit.display(credit))
                                                        .font(.caption)
                                                        .foregroundStyle(AppTheme.subtle)
                                                }
                                            }
                                            Spacer(minLength: 8)
                                            if let length = track.length {
                                                Text(formatTime(Double(length) / 1000))
                                                    .font(.caption.monospacedDigit())
                                                    .foregroundStyle(AppTheme.subtle)
                                            }
                                            MusicBrainzCatalogTrackButton(
                                                title: track.title,
                                                artist: track.artistCredit.map { MusicBrainzArtistCredit.display($0) } ?? group.artistNames,
                                                durationMs: track.length
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if editions.count > 1 {
                    Section("Other Cataloged Editions") {
                        ForEach(editions.dropFirst().prefix(8)) { release in
                            NavigationLink(value: MusicBrainzDestination.albumEditionDetail(releaseID: release.id, title: release.title)) {
                                MusicReleaseRow(release: release)
                            }
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading upcoming release…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "The upcoming release couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(group?.title ?? initialTitle)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            failed = true
            return
        }
        loading = true
        failed = false
        do {
            let loaded = try await engine.catalog.releaseGroup(id: releaseGroupID, priority: .visibleContent)
            group = loaded
            savedRelease = await engine.store.savedRelease(id: releaseGroupID)
            editions = (try? await engine.catalog.editions(releaseGroupID: releaseGroupID, priority: .visibleContent)) ?? []
            if let first = editions.first {
                artworkURL = await engine.artwork.preferredFrontURL(releaseID: first.id)
            }
            if artworkURL == nil {
                artworkURL = await engine.artwork.preferredFrontURL(releaseGroupID: releaseGroupID)
            }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }

    private func addToCalendar(_ group: MusicBrainzReleaseGroup) async {
        let release = savedRelease ?? SavedMusicBrainzRelease(releaseGroup: group, release: primaryEdition, artworkURL: artworkURL?.absoluteString, reminderEnabled: false)
        calendarAdded = (try? await MusicBrainzReleaseCalendarService.shared.addToCalendar(release)) != nil
    }

    private func toggleSaved(_ group: MusicBrainzReleaseGroup) async {
        guard let engine = MusicBrainzRuntime.shared.engine else { return }
        if let savedRelease {
            await MusicBrainzNotificationService.shared.cancelReminder(id: savedRelease.reminderNotificationID)
            await engine.releases.removeSaved(releaseGroupID: savedRelease.releaseGroupID)
            self.savedRelease = nil
        } else {
            var saved = await engine.releases.save(releaseGroup: group, artworkURL: artworkURL?.absoluteString, reminder: true)
            if let notificationID = await MusicBrainzNotificationService.shared.scheduleReminder(for: saved) {
                saved.reminderNotificationID = notificationID
                await engine.releases.updateSavedRelease(saved)
            }
            savedRelease = saved
        }
    }
}

struct HomeMusicBrainzReleasesSection: View {
    @EnvironmentObject private var library: Library
    @ObservedObject private var runtime = MusicBrainzRuntime.shared
    @State private var releases: [MusicBrainzReleaseGroup] = []

    private var artistNames: [String] {
        var counts: [String: Int] = [:]
        for song in library.allLibrarySongs.prefix(500) {
            counts[song.artist, default: 0] += 1
        }
        for artist in library.savedArtists {
            counts[artist.name, default: 0] += 20
        }
        return counts.sorted { $0.value > $1.value }.map(\.key)
    }

    var body: some View {
        Group {
            if runtime.isEnabled, !releases.isEmpty {
                sectionContent
            }
        }
        .task(id: library.revision) {
            guard runtime.isEnabled, releases.isEmpty, let engine = MusicBrainzRuntime.shared.engine else { return }
            let loaded = await engine.releases.upcomingReleases(artistNames: artistNames, limit: 8, priority: .prefetch)
            guard !Task.isCancelled else { return }
            releases = loaded
        }
    }

    private var sectionContent: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack {
                    SectionTitle(title: "Upcoming Releases", strapline: "From music metadata")
                    Spacer()
                    NavigationLink(value: MusicBrainzDestination.upcomingReleases) {
                        Text("See All")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                    }
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(releases.prefix(8)) { group in
                            NavigationLink(value: MusicBrainzDestination.upcomingReleaseDetail(releaseGroupID: group.id, title: group.title)) {
                                VStack(alignment: .leading, spacing: 7) {
                                    Image(systemName: "calendar")
                                        .font(.title3)
                                        .foregroundStyle(AppTheme.textAccent)
                                    Text(group.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(2)
                                    Text(group.artistNames)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(1)
                                    Text(group.firstReleaseDate?.displayText ?? "")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.textAccent)
                                }
                                .frame(width: 150, alignment: .leading)
                                .padding(12)
                                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
}

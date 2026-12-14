import OpenTuneCore
import SwiftUI

struct MusicArtistInformationView: View {
    let artistID: String
    let initialName: String
    @State private var artist: MusicBrainzArtist?
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            if let artist {
                Section("Identity") {
                    if let type = artist.type { MusicFactRow(label: "Type", value: type) }
                    if let disambiguation = artist.disambiguation, !disambiguation.isEmpty {
                        MusicFactRow(label: "Disambiguation", value: disambiguation)
                    }
                    if let sortName = artist.sortName, sortName != artist.name {
                        MusicFactRow(label: "Sort name", value: sortName)
                    }
                    if let country = artist.country { MusicFactRow(label: "Country", value: country) }
                    if let area = artist.area { musicAreaRow(label: "Area", area: area) }
                    if let beginArea = artist.beginArea { musicAreaRow(label: "Origin", area: beginArea) }
                    if let begin = artist.lifeSpan?.begin, !begin.isEmpty {
                        MusicFactRow(label: artist.type == "Group" ? "Formed" : "Begin", value: begin.displayText)
                    }
                    if let end = artist.lifeSpan?.end, !end.isEmpty {
                        MusicFactRow(label: "End", value: end.displayText)
                    }
                }

                if let aliases = artist.aliases?.filter({ ($0.name ?? "").isEmpty == false }), !aliases.isEmpty {
                    Section("Aliases") {
                        ForEach(Array(aliases.prefix(20)), id: \.self) { alias in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(alias.name ?? "")
                                Text([alias.type, alias.locale].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }

                if let tags = artist.tags?.sorted(by: { ($0.count ?? 0) > ($1.count ?? 0) }).prefix(12), !tags.isEmpty {
                    Section("Genres and Tags") {
                        ForEach(Array(tags), id: \.self) { tag in
                            NavigationLink(value: MusicBrainzDestination.genreExplorer(name: tag.name)) {
                                Text(tag.name)
                            }
                        }
                    }
                }

                if let relations = artist.relations, !relations.isEmpty {
                    MusicRelationshipsSection(relations: relations, title: "Relationships")
                }

                MusicExternalLinksSection(relations: artist.relations)

                Section {
                    NavigationLink(value: MusicBrainzDestination.artistDiscography(artistID: artist.id, name: artist.name)) {
                        Label("Complete Cataloged Discography", systemImage: "music.note.list")
                    }
                    NavigationLink(value: MusicBrainzDestination.artistTimeline(artistID: artist.id, name: artist.name)) {
                        Label("Release Timeline", systemImage: "timeline.selection")
                    }
                    NavigationLink(value: MusicBrainzDestination.history(artistID: artist.id, name: artist.name)) {
                        Label("Music History", systemImage: "clock.arrow.circlepath")
                    }
                    if artist.relations?.contains(where: { $0.recording != nil && ($0.type?.lowercased().contains("producer") == true) }) == true {
                        NavigationLink(value: MusicBrainzDestination.professionalCatalog(artistID: artist.id, name: artist.name, role: "producer")) {
                            Label("Cataloged Production Credits", systemImage: "slider.horizontal.3")
                        }
                    }
                    if artist.relations?.contains(where: { $0.work != nil && (($0.type?.lowercased().contains("writer") == true) || ($0.type?.lowercased().contains("composer") == true) || ($0.type?.lowercased().contains("lyricist") == true)) }) == true {
                        NavigationLink(value: MusicBrainzDestination.professionalCatalog(artistID: artist.id, name: artist.name, role: "composer")) {
                            Label("Cataloged Writing Credits", systemImage: "pencil.and.list.clipboard")
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading artist information…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "Artist information couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(artist?.name ?? initialName)
        .task { await load() }
    }

    @ViewBuilder
    private func musicAreaRow(label: String, area: MusicBrainzArea) -> some View {
        if let id = area.id, let name = area.name {
            NavigationLink(value: MusicBrainzDestination.entity(type: .area, id: id, title: name)) {
                MusicFactRow(label: label, value: name)
            }
        } else if let name = area.name {
            MusicFactRow(label: label, value: name)
        }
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
            artist = try await engine.catalog.artist(id: artistID)
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicFactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(AppTheme.subtle)
            Spacer(minLength: 16)
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

struct MusicRelationshipsSection: View {
    let relations: [MusicBrainzRelation]
    let title: String

    private var displayRelations: [MusicBrainzRelation] {
        relations.filter { $0.url == nil }
    }

    var body: some View {
        if !displayRelations.isEmpty {
            Section(title) {
                ForEach(Array(displayRelations.prefix(30)), id: \.self) { relation in
                    MusicRelationshipRow(relation: relation)
                }
            }
        }
    }
}

struct MusicRelationshipRow: View {
    let relation: MusicBrainzRelation

    private var destination: MusicBrainzDestination? {
        if let artist = relation.artist {
            return .artistInformation(artistID: artist.id, name: artist.name)
        }
        if let label = relation.label, let id = label.id {
            return .label(id: id, name: label.name ?? relation.targetCredit ?? "Label")
        }
        if let recording = relation.recording {
            return .recording(id: recording.id, title: recording.title)
        }
        if let work = relation.work {
            return .musicalWork(id: work.id, title: work.title)
        }
        if let group = relation.releaseGroup {
            return .releaseGroup(id: group.id, title: group.title)
        }
        if let release = relation.release {
            return .albumEditionDetail(releaseID: release.id, title: release.title)
        }
        if let area = relation.area {
            return .entity(type: .area, id: area.id, title: area.displayName)
        }
        if let place = relation.place {
            return .entity(type: .place, id: place.id, title: place.displayName)
        }
        if let event = relation.event {
            return .entity(type: .event, id: event.id, title: event.displayName)
        }
        if let instrument = relation.instrument {
            return .entity(type: .instrument, id: instrument.id, title: instrument.displayName)
        }
        if let series = relation.series {
            return .entity(type: .series, id: series.id, title: series.displayName)
        }
        return nil
    }

    private var targetName: String {
        relation.displayTargetName
    }

    var body: some View {
        Group {
            if let destination {
                NavigationLink(value: destination) {
                    rowContent
                }
            } else {
                rowContent
            }
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(targetName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.primaryText)
            Text(relation.type ?? "Related")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
            if let begin = relation.begin, !begin.isEmpty {
                Text([begin.displayText, relation.end?.displayText].compactMap { $0 }.joined(separator: " – "))
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }
}

struct MusicArtistDiscographyView: View {
    let artistID: String
    let artistName: String

    @State private var groups: [MusicBrainzReleaseGroup] = []
    @State private var loading = true
    @State private var failed = false
    @State private var selectedType = "All"
    @State private var ascending = true

    private var types: [String] {
        var result = Set<String>()
        for group in groups {
            if let primary = group.primaryType { result.insert(primary) }
            result.formUnion(group.secondaryTypes ?? [])
        }
        return ["All"] + result.sorted()
    }

    private var upcomingGroups: [MusicBrainzReleaseGroup] {
        let today = Calendar.current.startOfDay(for: Date())
        return groups.filter { group in
            guard let date = group.firstReleaseDate?.date else { return false }
            return date >= today
        }
    }

    private var visibleGroups: [MusicBrainzReleaseGroup] {
        let filtered = selectedType == "All" ? groups : groups.filter {
            $0.primaryType == selectedType || ($0.secondaryTypes ?? []).contains(selectedType)
        }
        return ascending ? filtered : filtered.reversed()
    }

    var body: some View {
        List {
            if loading && groups.isEmpty {
                LoadingState(message: "Loading discography…")
                    .listRowBackground(Color.clear)
            } else if failed && groups.isEmpty {
                ErrorState(message: "The discography couldn't be loaded.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    Picker("Type", selection: $selectedType) {
                        ForEach(types, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Oldest first", isOn: $ascending)
                }

                if !upcomingGroups.isEmpty {
                    Section("Upcoming") {
                        ForEach(upcomingGroups) { group in
                            NavigationLink(value: MusicBrainzDestination.upcomingReleaseDetail(releaseGroupID: group.id, title: group.title)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(group.title).font(.headline)
                                    Text([group.firstReleaseDate?.displayText, group.classification].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }

                ForEach(visibleGroups) { group in
                    NavigationLink(value: MusicBrainzDestination.releaseGroup(id: group.id, title: group.title)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.title)
                                .font(.headline)
                            HStack(spacing: 8) {
                                if let date = group.firstReleaseDate, !date.isEmpty { Text(date.displayText) }
                                if !group.classification.isEmpty { Text(group.classification) }
                            }
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("Discography")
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
            groups = try await engine.catalog.discography(artistID: artistID, maximumPages: 4)
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct ReleaseGroupDetailView: View {
    let releaseGroupID: String
    let initialTitle: String
    @State private var group: MusicBrainzReleaseGroup?
    @State private var editions: [MusicBrainzRelease] = []
    @State private var artworkURL: URL?
    @State private var loading = true
    @State private var failed = false
    @State private var savedRelease: SavedMusicBrainzRelease?

    var body: some View {
        List {
            if let group {
                Section {
                    HStack(spacing: AppSpacing.md) {
                        Artwork(url: artworkURL?.absoluteString, size: Art.card, corner: AppRadius.md)
                            .frame(width: 86, height: 86)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.title).font(.title3.weight(.bold))
                            Text(group.artistNames).foregroundStyle(AppTheme.subtle)
                            Text([group.classification, group.firstReleaseDate?.displayText].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    NavigationLink(value: MusicBrainzDestination.albumEditions(releaseGroupID: group.id, title: group.title)) {
                        Label("Editions", systemImage: "square.stack")
                    }
                    NavigationLink(value: MusicBrainzDestination.albumCountdown(releaseGroupID: group.id, title: group.title)) {
                        Label("Release Countdown", systemImage: "calendar")
                    }
                    Button {
                        Task { await toggleSaved(group) }
                    } label: {
                        Label(savedRelease == nil ? "Save Release" : "Saved — Remove", systemImage: savedRelease == nil ? "bookmark" : "bookmark.fill")
                    }
                    if let first = editions.first {
                        NavigationLink(value: MusicBrainzDestination.additionalArtwork(releaseID: first.id, title: group.title)) {
                            Label("Additional Artwork", systemImage: "photo.stack")
                        }
                        NavigationLink(value: MusicBrainzDestination.releaseCredits(id: first.id, title: group.title)) {
                            Label("Credits", systemImage: "person.2")
                        }
                    }
                }

                if let tags = group.tags?.sorted(by: { ($0.count ?? 0) > ($1.count ?? 0) }).prefix(10), !tags.isEmpty {
                    Section("Genres and Tags") {
                        Text(tags.map(\.name).joined(separator: " · "))
                    }
                }

                if !editions.isEmpty {
                    Section("Editions") {
                        ForEach(editions.prefix(8)) { release in
                            NavigationLink(value: MusicBrainzDestination.albumEditionDetail(releaseID: release.id, title: release.title)) {
                                MusicReleaseRow(release: release)
                            }
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading release…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "The release couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(group?.title ?? initialTitle)
        .task { await load() }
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

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            failed = true
            return
        }
        loading = true
        failed = false
        do {
            group = try await engine.catalog.releaseGroup(id: releaseGroupID)
            savedRelease = await engine.store.savedRelease(id: releaseGroupID)
            editions = (try? await engine.catalog.editions(releaseGroupID: releaseGroupID)) ?? []
            if let first = editions.first {
                artworkURL = await engine.artwork.preferredFrontURL(releaseID: first.id)
            }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicReleaseRow: View {
    let release: MusicBrainzRelease

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(release.title).font(.headline)
            let formats = Array(Set(release.media?.compactMap(\.format) ?? [])).sorted()
            Text([release.date?.displayText, release.country, formats.isEmpty ? nil : formats.joined(separator: "/"), (release.media?.count ?? 0) > 1 ? "\(release.media?.count ?? 0) discs" : nil, release.trackCount > 0 ? "\(release.trackCount) tracks" : nil, release.status].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
        }
        .padding(.vertical, 2)
    }
}

struct AlbumEditionsView: View {
    let releaseGroupID: String
    let title: String
    @State private var releases: [MusicBrainzRelease] = []
    @State private var loading = true
    @State private var failed = false
    @State private var countryFilter = "All"

    private var countries: [String] {
        ["All"] + Array(Set(releases.compactMap(\.country))).sorted()
    }

    private var visibleReleases: [MusicBrainzRelease] {
        countryFilter == "All" ? releases : releases.filter { $0.country == countryFilter }
    }

    var body: some View {
        List {
            if loading && releases.isEmpty {
                LoadingState(message: "Loading editions…")
                    .listRowBackground(Color.clear)
            } else if failed && releases.isEmpty {
                ErrorState(message: "Editions couldn't be loaded.") { Task { await load() } }
                    .listRowBackground(Color.clear)
            } else {
                if releases.count > 1 {
                    Section("Edition Comparison") {
                        MusicFactRow(label: "Editions", value: String(releases.count))
                        MusicFactRow(label: "Countries", value: countries.filter { $0 != "All" }.joined(separator: ", "))
                        let trackCounts = Array(Set(releases.map(\.trackCount).filter { $0 > 0 })).sorted()
                        if !trackCounts.isEmpty { MusicFactRow(label: "Track counts", value: trackCounts.map(String.init).joined(separator: ", ")) }
                        let discCounts = Array(Set(releases.compactMap { $0.media?.count }.filter { $0 > 0 })).sorted()
                        if !discCounts.isEmpty { MusicFactRow(label: "Disc counts", value: discCounts.map(String.init).joined(separator: ", ")) }
                        let formats = Array(Set(releases.flatMap { $0.media?.compactMap(\.format) ?? [] })).sorted()
                        if !formats.isEmpty { MusicFactRow(label: "Formats", value: formats.joined(separator: ", ")) }
                    }
                }
                if countries.count > 2 {
                    Section {
                        Picker("Country", selection: $countryFilter) {
                            ForEach(countries, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                Section {
                    ForEach(visibleReleases) { release in
                        NavigationLink(value: MusicBrainzDestination.albumEditionDetail(releaseID: release.id, title: release.title)) {
                            MusicReleaseRow(release: release)
                        }
                    }
                } header: {
                    Text("\(visibleReleases.count) editions")
                } footer: {
                    Text("These are individual catalog releases in one release group, not separate studio albums.")
                }
            }
        }
        .navigationTitle("Editions")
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
            releases = try await engine.catalog.editions(releaseGroupID: releaseGroupID)
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct AlbumEditionDetailView: View {
    let releaseID: String
    let initialTitle: String
    @State private var release: MusicBrainzRelease?
    @State private var artworkURL: URL?
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            if let release {
                Section {
                    HStack(spacing: AppSpacing.md) {
                        Artwork(url: artworkURL?.absoluteString, size: Art.card, corner: AppRadius.md)
                            .frame(width: 86, height: 86)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(release.title).font(.title3.weight(.bold))
                            Text(release.artistNames).foregroundStyle(AppTheme.subtle)
                            Text([release.date?.displayText, release.country, release.status].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Edition") {
                    if let barcode = release.barcode, !barcode.isEmpty { MusicFactRow(label: "Barcode", value: barcode) }
                    if let asin = release.asin, !asin.isEmpty { MusicFactRow(label: "ASIN", value: asin) }
                    if let quality = release.quality { MusicFactRow(label: "Quality", value: quality) }
                    if let packaging = release.packaging { MusicFactRow(label: "Packaging", value: packaging) }
                    if let disambiguation = release.disambiguation { MusicFactRow(label: "Edition note", value: disambiguation) }
                    MusicFactRow(label: "Tracks", value: String(release.trackCount))
                    if let formats = release.media?.compactMap(\.format), !formats.isEmpty {
                        MusicFactRow(label: "Formats", value: Array(Set(formats)).sorted().joined(separator: ", "))
                    }
                    if let labels = release.labelInfo?.compactMap({ info -> String? in
                        [info.label?.name, info.catalogNumber].compactMap { $0 }.joined(separator: " ")
                    }).filter({ !$0.isEmpty }), !labels.isEmpty {
                        ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                            MusicFactRow(label: "Label", value: label)
                        }
                    }
                }

                if let labels = release.labelInfo?.compactMap(\.label), !labels.isEmpty {
                    Section("Record Labels") {
                        ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                            if let id = label.id {
                                NavigationLink(value: MusicBrainzDestination.label(id: id, name: label.name ?? "Label")) {
                                    Text(label.name ?? "Label")
                                }
                            } else if let name = label.name {
                                Text(name)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink(value: MusicBrainzDestination.additionalArtwork(releaseID: release.id, title: release.title)) {
                        Label("Additional Artwork", systemImage: "photo.stack")
                    }
                    NavigationLink(value: MusicBrainzDestination.releaseCredits(id: release.id, title: release.title)) {
                        Label("Credits", systemImage: "person.2")
                    }
                }

                if let media = release.media, !media.isEmpty {
                    ForEach(Array(media.enumerated()), id: \.offset) { mediumIndex, medium in
                        Section(medium.title?.isEmpty == false ? medium.title! : "Disc \(medium.position ?? mediumIndex + 1)") {
                            ForEach(medium.tracks ?? []) { track in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(track.number ?? track.position.map(String.init) ?? "–")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .frame(width: 28, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.title)
                                        if let artists = track.artistCredit, MusicBrainzArtistCredit.display(artists) != release.artistNames {
                                            Text(MusicBrainzArtistCredit.display(artists))
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.subtle)
                                        }
                                    }
                                    Spacer()
                                    if let length = track.length {
                                        Text(formatTime(Double(length) / 1000))
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading edition…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "This edition couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(release?.title ?? initialTitle)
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
            release = try await engine.catalog.release(id: releaseID)
            artworkURL = await engine.artwork.preferredFrontURL(releaseID: releaseID)
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct ArtistTimelineView: View {
    let artistID: String
    let artistName: String
    @State private var timeline: [(year: Int, groups: [MusicBrainzReleaseGroup])] = []
    @State private var loading = true

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Building timeline…")
                    .listRowBackground(Color.clear)
            } else if timeline.isEmpty {
                ContentUnavailableView("No Timeline", systemImage: "timeline.selection", description: Text("The music catalog doesn't include dated releases for this artist."))
                    .listRowBackground(Color.clear)
            } else {
                ForEach(timeline, id: \.year) { year, groups in
                    Section(String(year)) {
                        ForEach(groups) { group in
                            NavigationLink(value: MusicBrainzDestination.releaseGroup(id: group.id, title: group.title)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.title)
                                    Text(group.classification)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Timeline")
        .task { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            return
        }
        loading = true
        let groups = (try? await engine.catalog.discography(artistID: artistID, maximumPages: 4)) ?? []
        timeline = engine.history.timeline(for: groups)
        loading = false
    }
}

struct ResolvedMusicArtistView: View {
    enum Mode {
        case information
        case discography
    }

    let artistName: String
    let mode: Mode
    @State private var resolution: MusicBrainzArtistResolution?
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        Group {
            if let resolution {
                switch mode {
                case .information:
                    MusicArtistInformationView(artistID: resolution.artist.id, initialName: resolution.artist.name)
                case .discography:
                    MusicArtistDiscographyView(artistID: resolution.artist.id, artistName: resolution.artist.name)
                }
            } else {
                List {
                    if loading {
                        LoadingState(message: "Resolving artist metadata…")
                            .listRowBackground(Color.clear)
                    } else {
                        ContentUnavailableView(
                            "No Verified Artist Match",
                            systemImage: "music.mic",
                            description: Text(failed ? "Music metadata couldn't be reached." : "Listenify couldn't confidently match this artist to a cataloged identity, so unrelated artists were not merged.")
                        )
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .navigationTitle(artistName)
        .task { await resolve() }
    }

    private func resolve() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            failed = true
            return
        }
        loading = true
        failed = false
        do {
            resolution = try await engine.resolver.resolveArtist(name: artistName)
            if resolution == nil { failed = false }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicExternalLinksSection: View {
    let relations: [MusicBrainzRelation]?

    private var links: [MusicBrainzRelation] {
        relations?.filter { $0.url?.resource != nil } ?? []
    }

    var body: some View {
        if !links.isEmpty {
            Section("Official and External Links") {
                ForEach(Array(links.prefix(20)), id: \.self) { relation in
                    if let raw = relation.url?.resource, let url = URL(string: raw) {
                        Link(destination: url) {
                            Label(relation.type ?? url.host ?? raw, systemImage: "link")
                        }
                    }
                }
            }
        }
    }
}

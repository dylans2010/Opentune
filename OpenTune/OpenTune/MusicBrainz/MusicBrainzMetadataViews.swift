import OpenTuneCore
import SwiftUI

struct MusicCreditsView: View {
    let recordingID: String?
    let releaseID: String?
    let title: String

    @State private var recording: MusicBrainzRecording?
    @State private var release: MusicBrainzRelease?
    @State private var loading = true
    @State private var failed = false

    private var relations: [MusicBrainzRelation] {
        (recording?.relations ?? []) + (release?.relations ?? [])
    }

    private var creditRelations: [MusicBrainzRelation] {
        relations.filter { relation in
            guard let type = relation.type?.lowercased() else { return false }
            return type.contains("producer") || type.contains("writer") || type.contains("composer")
                || type.contains("lyric") || type.contains("arranger") || type.contains("engineer")
                || type.contains("mixer") || type.contains("mastering") || type.contains("performer")
                || type.contains("instrument") || type.contains("vocal") || type.contains("conductor")
                || type.contains("orchestra") || type.contains("choir") || type.contains("remix")
                || type.contains("publisher") || type.contains("recorded at") || type.contains("studio")
        }
    }

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Loading credits…")
                    .listRowBackground(Color.clear)
            } else if failed {
                ErrorState(message: "Credits couldn't be loaded.") { Task { await load() } }
                    .listRowBackground(Color.clear)
            } else {
                if let recording {
                    Section("Recording") {
                        MusicFactRow(label: "Title", value: recording.title)
                        if !recording.artistNames.isEmpty { MusicFactRow(label: "Artist", value: recording.artistNames) }
                        if let length = recording.length { MusicFactRow(label: "Duration", value: formatTime(Double(length) / 1000)) }
                        if let isrcs = recording.isrcs, !isrcs.isEmpty { MusicFactRow(label: "ISRC", value: isrcs.joined(separator: ", ")) }
                    }
                }
                if let release {
                    Section("Release") {
                        MusicFactRow(label: "Title", value: release.title)
                        if !release.artistNames.isEmpty { MusicFactRow(label: "Artist", value: release.artistNames) }
                        if let labels = release.labelInfo?.compactMap(\.label?.name), !labels.isEmpty {
                            MusicFactRow(label: "Labels", value: Array(Set(labels)).sorted().joined(separator: ", "))
                        }
                    }
                }

                if creditRelations.isEmpty {
                    ContentUnavailableView(
                        "No Cataloged Credits",
                        systemImage: "person.2.slash",
                        description: Text("MusicBrainz doesn't catalog production or performance credits for this entity. Listenify doesn't manufacture missing credits.")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section("Credits") {
                        ForEach(Array(Set(creditRelations)).sorted(by: { ($0.type ?? "") < ($1.type ?? "") }), id: \.self) { relation in
                            MusicRelationshipRow(relation: relation)
                        }
                    }
                }
            }
        }
        .navigationTitle("Credits")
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
            if let recordingID {
                recording = try await engine.catalog.recording(id: recordingID)
            }
            if let releaseID {
                release = try await engine.catalog.release(id: releaseID)
            }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct SongInformationView: View {
    let recordingID: String
    let initialTitle: String
    @State private var recording: MusicBrainzRecording?
    @State private var loading = true
    @State private var failed = false

    private var workRelations: [MusicBrainzRelation] {
        recording?.relations?.filter { $0.work != nil } ?? []
    }

    var body: some View {
        List {
            if let recording {
                Section("Recording") {
                    MusicFactRow(label: "Title", value: recording.title)
                    if !recording.artistNames.isEmpty { MusicFactRow(label: "Artist", value: recording.artistNames) }
                    if let length = recording.length { MusicFactRow(label: "Duration", value: formatTime(Double(length) / 1000)) }
                    if let first = recording.firstReleaseDate, !first.isEmpty { MusicFactRow(label: "First release", value: first.displayText) }
                    MusicFactRow(label: "MBID", value: recording.id)
                    if let isrcs = recording.isrcs, !isrcs.isEmpty { MusicFactRow(label: "ISRC", value: isrcs.joined(separator: ", ")) }
                }

                Section {
                    NavigationLink(value: MusicBrainzDestination.recordingCredits(id: recording.id, title: recording.title)) {
                        Label("Credits", systemImage: "person.2")
                    }
                }

                if let tags = recording.tags?.sorted(by: { ($0.count ?? 0) > ($1.count ?? 0) }).prefix(10), !tags.isEmpty {
                    Section("Genres and Tags") {
                        ForEach(Array(tags), id: \.self) { tag in
                            NavigationLink(value: MusicBrainzDestination.genreExplorer(name: tag.name)) {
                                Text(tag.name)
                            }
                        }
                    }
                }

                if let releases = recording.releases, !releases.isEmpty {
                    Section("Associated Releases") {
                        ForEach(Array(releases.prefix(20)), id: \.id) { release in
                            NavigationLink(value: MusicBrainzDestination.albumEditionDetail(releaseID: release.id, title: release.title)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(release.title)
                                    Text([release.date?.displayText, release.country, release.status].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }

                MusicExternalLinksSection(relations: recording.relations)

                if !workRelations.isEmpty {
                    Section("Musical Works and Other Versions") {
                        ForEach(workRelations, id: \.self) { relation in
                            if let work = relation.work {
                                NavigationLink(value: MusicBrainzDestination.musicalWork(id: work.id, title: work.title)) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(work.title)
                                        Text(relation.type ?? "Work")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                    }
                }

                if let relations = recording.relations?.filter({ $0.work == nil }), !relations.isEmpty {
                    MusicRelationshipsSection(relations: relations, title: "Recording Relationships")
                }
            } else if loading {
                LoadingState(message: "Loading recording…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "Recording information couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(recording?.title ?? initialTitle)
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
            recording = try await engine.catalog.recording(id: recordingID)
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicalWorkView: View {
    let workID: String
    let initialTitle: String
    @State private var work: MusicBrainzWork?
    @State private var recordings: [MusicBrainzRecording] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            if let work {
                Section("Work") {
                    MusicFactRow(label: "Title", value: work.title)
                    if let type = work.type { MusicFactRow(label: "Type", value: type) }
                    if let language = work.language { MusicFactRow(label: "Language", value: language) }
                    if let languages = work.languages, !languages.isEmpty { MusicFactRow(label: "Languages", value: languages.joined(separator: ", ")) }
                    if let iswcs = work.iswcs, !iswcs.isEmpty { MusicFactRow(label: "ISWC", value: iswcs.joined(separator: ", ")) }
                }

                if let aliases = work.aliases?.filter({ ($0.name ?? "").isEmpty == false }), !aliases.isEmpty {
                    Section("Alternate Titles") {
                        ForEach(Array(aliases.prefix(12)), id: \.self) { alias in
                            Text(alias.name ?? "")
                        }
                    }
                }

                if let relations = work.relations, !relations.isEmpty {
                    MusicRelationshipsSection(relations: relations, title: "Composition Credits and Relationships")
                }

                MusicExternalLinksSection(relations: work.relations)

                if !recordings.isEmpty {
                    Section("Recordings") {
                        ForEach(recordings) { recording in
                            NavigationLink(value: MusicBrainzDestination.recording(id: recording.id, title: recording.title)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(recording.title)
                                    Text([recording.artistNames, recordingVersionAnnotation(recording)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading musical work…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "The musical work couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(work?.title ?? initialTitle)
        .task { await load() }
    }

    private func recordingVersionAnnotation(_ recording: MusicBrainzRecording) -> String? {
        let relation = recording.relations?.first { $0.work?.id == workID }
        var labels: [String] = []
        let attributes = (relation?.attributes ?? []).map { $0.lowercased() }
        let type = relation?.type?.lowercased() ?? ""
        if type.contains("cover") || attributes.contains("cover") { labels.append(String(localized: "Cover")) }
        if attributes.contains("live") { labels.append(String(localized: "Live")) }
        if attributes.contains("instrumental") { labels.append(String(localized: "Instrumental")) }
        if labels.isEmpty,
           let earliest = recordings.compactMap({ recording -> (String, MusicBrainzPartialDate)? in
               guard let date = recording.firstReleaseDate, !date.isEmpty else { return nil }
               return (recording.id, date)
           }).min(by: { $0.1 < $1.1 })?.0,
           earliest == recording.id {
            labels.append(String(localized: "Earliest cataloged recording"))
        }
        return labels.isEmpty ? nil : labels.joined(separator: " · ")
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
            work = try await engine.catalog.work(id: workID)
            recordings = (try? await engine.catalog.recordings(forWorkID: workID)) ?? []
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct RecordLabelView: View {
    let labelID: String
    let initialName: String
    @State private var label: MusicBrainzLabel?
    @State private var releases: [MusicBrainzRelease] = []
    @State private var loading = true
    @State private var failed = false

    private var associatedArtists: [MusicBrainzArtistCredit] {
        var seen = Set<String>()
        return releases.flatMap { $0.artistCredit ?? [] }.filter { credit in
            guard let id = credit.artist?.id, seen.insert(id).inserted else { return false }
            return credit.artist?.name.isEmpty == false
        }
    }

    var body: some View {
        List {
            if let label {
                Section("Label") {
                    if let type = label.type { MusicFactRow(label: "Type", value: type) }
                    if let code = label.labelCode { MusicFactRow(label: "Label code", value: String(code)) }
                    if let country = label.country { MusicFactRow(label: "Country", value: country) }
                    if let area = label.area?.name { MusicFactRow(label: "Area", value: area) }
                    if let begin = label.lifeSpan?.begin, !begin.isEmpty { MusicFactRow(label: "Begin", value: begin.displayText) }
                    if let end = label.lifeSpan?.end, !end.isEmpty { MusicFactRow(label: "End", value: end.displayText) }
                    if let disambiguation = label.disambiguation { MusicFactRow(label: "Disambiguation", value: disambiguation) }
                }

                if let aliases = label.aliases?.filter({ ($0.name ?? "").isEmpty == false }), !aliases.isEmpty {
                    Section("Aliases") {
                        ForEach(Array(aliases.prefix(12)), id: \.self) { alias in
                            Text(alias.name ?? "")
                        }
                    }
                }

                if let links = label.relations?.filter({ $0.url?.resource != nil }), !links.isEmpty {
                    Section("Links") {
                        ForEach(Array(links.prefix(12)), id: \.self) { relation in
                            if let raw = relation.url?.resource, let url = URL(string: raw) {
                                Link(destination: url) { Label(relation.type ?? url.host ?? raw, systemImage: "link") }
                            }
                        }
                    }
                }

                if let relations = label.relations?.filter({ $0.url == nil }), !relations.isEmpty {
                    MusicRelationshipsSection(relations: relations, title: "Label Relationships")
                }

                if !associatedArtists.isEmpty {
                    Section("Artists on Cataloged Releases") {
                        ForEach(Array(associatedArtists.prefix(25)), id: \.self) { credit in
                            if let artist = credit.artist {
                                NavigationLink(value: MusicBrainzDestination.artistInformation(artistID: artist.id, name: artist.name)) {
                                    Text(artist.name)
                                }
                            }
                        }
                    }
                }

                if !releases.isEmpty {
                    Section("Cataloged Releases") {
                        ForEach(releases.prefix(50)) { release in
                            NavigationLink(value: MusicBrainzDestination.albumEditionDetail(releaseID: release.id, title: release.title)) {
                                MusicReleaseRow(release: release)
                            }
                        }
                    }
                }
            } else if loading {
                LoadingState(message: "Loading label…")
                    .listRowBackground(Color.clear)
            } else {
                ErrorState(message: failed ? "The record label couldn't be loaded." : "Music metadata is unavailable.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(label?.name ?? initialName)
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
            label = try await engine.catalog.label(id: labelID)
            releases = (try? await engine.catalog.labelReleases(labelID: labelID)) ?? []
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicHistoryView: View {
    let artistID: String?
    let artistName: String?
    @State private var groups: [MusicBrainzReleaseGroup] = []
    @State private var artist: MusicBrainzArtist?
    @State private var loading = true
    @State private var selectedYear = "All"

    private var years: [String] {
        let values = Set(groups.compactMap { group -> String? in
            guard let date = group.firstReleaseDate, date.precision != .unknown else { return nil }
            return String(date.rawValue.prefix(4))
        })
        return ["All"] + values.sorted(by: >)
    }

    private var visibleGroups: [MusicBrainzReleaseGroup] {
        guard selectedYear != "All" else { return groups }
        return groups.filter { $0.firstReleaseDate?.rawValue.hasPrefix(selectedYear) == true }
    }

    private var anniversaries: [MusicBrainzReleaseGroup] {
        guard let engine = MusicBrainzRuntime.shared.engine else { return [] }
        return engine.history.anniversaries(in: visibleGroups)
    }

    private var formationAnniversary: MusicBrainzPartialDate? {
        guard let begin = artist?.lifeSpan?.begin, begin.precision == .day else { return nil }
        let parts = begin.rawValue.split(separator: "-")
        let today = Calendar.current.dateComponents([.month, .day], from: Date())
        return parts.count == 3 && Int(parts[1]) == today.month && Int(parts[2]) == today.day ? begin : nil
    }

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Loading music history…")
                    .listRowBackground(Color.clear)
            } else if groups.isEmpty {
                ContentUnavailableView(
                    "No History Available",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Open this page from an artist with a cataloged MusicBrainz discography.")
                )
                .listRowBackground(Color.clear)
            } else {
                if years.count > 2 {
                    Section {
                        Picker("Year", selection: $selectedYear) {
                            ForEach(years, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                if let formationAnniversary {
                    Section("Artist Anniversary") {
                        Label("Formed on this day: \(formationAnniversary.displayText)", systemImage: "calendar.badge.clock")
                    }
                }
                if !anniversaries.isEmpty {
                    Section("Released on This Day") {
                        ForEach(anniversaries) { group in
                            NavigationLink(value: MusicBrainzDestination.releaseGroup(id: group.id, title: group.title)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.title)
                                    Text(group.firstReleaseDate?.displayText ?? "")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }

                Section("Release Chronology") {
                    ForEach(visibleGroups) { group in
                        NavigationLink(value: MusicBrainzDestination.releaseGroup(id: group.id, title: group.title)) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.title)
                                    Text(group.classification)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                Text(group.firstReleaseDate?.displayText ?? "")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Music History")
        .task { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine, let artistID else {
            loading = false
            return
        }
        loading = true
        async let loadedGroups = engine.catalog.discography(artistID: artistID, maximumPages: 4)
        async let loadedArtist = engine.catalog.artist(id: artistID)
        groups = (try? await loadedGroups) ?? []
        artist = try? await loadedArtist
        loading = false
    }
}

struct AdditionalArtworkView: View {
    let releaseID: String
    let title: String
    @State private var images: [MusicBrainzCoverArtImage] = []
    @State private var loading = true
    @State private var failed = false

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        ScrollView {
            if loading {
                LoadingState(message: "Loading artwork…")
                    .padding(.top, 80)
            } else if failed {
                ErrorState(message: "Artwork couldn't be loaded.") { Task { await load() } }
                    .padding(.top, 80)
            } else if images.isEmpty {
                ContentUnavailableView(
                    "No Additional Artwork",
                    systemImage: "photo",
                    description: Text("The Cover Art Archive doesn't catalog additional artwork for this release.")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(images, id: \.identity) { image in
                        VStack(alignment: .leading, spacing: 7) {
                            Artwork(url: image.preferredThumbnailURLString, size: Art.card, corner: AppRadius.md)
                                .aspectRatio(1, contentMode: .fit)
                            Text((image.types ?? []).joined(separator: ", "))
                                .font(.caption.weight(.medium))
                            if let comment = image.comment, !comment.isEmpty {
                                Text(comment)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }
                .padding()
                Text("Artwork is supplied by the Cover Art Archive and remains subject to its cataloged availability and rights.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .padding([.horizontal, .bottom])
            }
        }
        .navigationTitle("Artwork")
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
            images = try await engine.artwork.artwork(releaseID: releaseID)
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicBrainzEntityDetailView: View {
    let type: MusicBrainzEntityType
    let id: String
    var initialTitle: String

    @State private var title: String
    @State private var facts: [(String, String)] = []
    @State private var aliases: [MusicBrainzAlias] = []
    @State private var relations: [MusicBrainzRelation] = []
    @State private var loading = true
    @State private var failed = false

    init(type: MusicBrainzEntityType, id: String, initialTitle: String) {
        self.type = type
        self.id = id
        self.initialTitle = initialTitle
        _title = State(initialValue: initialTitle)
    }

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Loading metadata…")
                    .listRowBackground(Color.clear)
            } else if failed {
                ErrorState(message: "This MusicBrainz entity couldn't be loaded.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            } else {
                if !facts.isEmpty {
                    Section("Details") {
                        ForEach(facts, id: \.0) { key, value in
                            LabeledContent(key, value: value)
                        }
                    }
                }
                if !aliases.isEmpty {
                    Section("Aliases") {
                        ForEach(Array(aliases.prefix(12).enumerated()), id: \.offset) { _, alias in
                            Text(alias.name ?? "")
                        }
                    }
                }
                if !relations.isEmpty {
                    Section("Relationships") {
                        ForEach(Array(relations.prefix(40).enumerated()), id: \.offset) { _, relation in
                            MusicRelationshipRow(relation: relation)
                        }
                    }
                }
                if facts.isEmpty && aliases.isEmpty && relations.isEmpty {
                    ContentUnavailableView(
                        "Limited Metadata",
                        systemImage: "info.circle",
                        description: Text("MusicBrainz does not publish additional details for this entity.")
                    )
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle(title)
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
            switch type {
            case .area:
                let entity = try await engine.catalog.area(id: id)
                title = entity.name
                facts = [("Type", entity.type)].compactMap { key, value in value.map { (key, $0) } }
                aliases = entity.aliases ?? []
                relations = entity.relations ?? []
            case .place:
                let entity = try await engine.catalog.place(id: id)
                title = entity.name
                facts = [
                    entity.type.map { ("Type", $0) },
                    entity.address.map { ("Address", $0) },
                    entity.area?.name.map { ("Area", $0) },
                    entity.lifeSpan?.begin.map { ("Opened", $0.displayText) },
                    entity.lifeSpan?.end.map { ("Closed", $0.displayText) },
                ].compactMap { $0 }
                aliases = entity.aliases ?? []
                relations = entity.relations ?? []
            case .event:
                let entity = try await engine.catalog.event(id: id)
                title = entity.name
                facts = [
                    entity.type.map { ("Type", $0) },
                    entity.lifeSpan?.begin.map { ("Begins", $0.displayText) },
                    entity.lifeSpan?.end.map { ("Ends", $0.displayText) },
                    entity.time.map { ("Time", $0) },
                    entity.cancelled == true ? ("Status", "Cancelled") : nil,
                ].compactMap { $0 }
                aliases = []
                relations = entity.relations ?? []
            case .instrument:
                let entity = try await engine.catalog.instrument(id: id)
                title = entity.name
                facts = [
                    entity.type.map { ("Type", $0) },
                    entity.description.map { ("Description", $0) },
                ].compactMap { $0 }
                aliases = entity.aliases ?? []
                relations = entity.relations ?? []
            case .series:
                let entity = try await engine.catalog.series(id: id)
                title = entity.name
                facts = [
                    entity.type.map { ("Type", $0) },
                    entity.disambiguation.map { ("Disambiguation", $0) },
                ].compactMap { $0 }
                aliases = entity.aliases ?? []
                relations = entity.relations ?? []
            case .url:
                let entity = try await engine.catalog.urlEntity(id: id)
                title = entity.resource ?? entity.id
                facts = entity.resource.map { [("Resource", $0)] } ?? []
                relations = entity.relations ?? []
            default:
                failed = true
            }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

struct MusicProfessionalCatalogView: View {
    let artistID: String
    let artistName: String
    let role: String

    @State private var recordingRelations: [MusicBrainzRelation] = []
    @State private var workRelations: [MusicBrainzRelation] = []
    @State private var loading = true
    @State private var failed = false

    private var rolePredicate: (String?) -> Bool {
        let wanted = role.lowercased()
        return { type in
            guard let type = type?.lowercased() else { return false }
            switch wanted {
            case "producer": return type.contains("producer")
            case "writer", "songwriter": return type.contains("writer") || type.contains("lyricist") || type.contains("composer")
            case "composer": return type.contains("composer")
            default: return type.contains(wanted)
            }
        }
    }

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Loading credits…")
                    .listRowBackground(Color.clear)
            } else if failed {
                ErrorState(message: "Cataloged credits couldn't be loaded.") {
                    Task { await load() }
                }
                .listRowBackground(Color.clear)
            } else if recordingRelations.isEmpty && workRelations.isEmpty {
                ContentUnavailableView(
                    "No Cataloged \(role.capitalized) Credits",
                    systemImage: "person.crop.rectangle.stack",
                    description: Text("MusicBrainz does not publish \(role) relationships for \(artistName). Missing credits are not inferred.")
                )
                .listRowBackground(Color.clear)
            } else {
                if !recordingRelations.isEmpty {
                    Section("Recordings") {
                        ForEach(Array(recordingRelations.enumerated()), id: \.offset) { _, relation in
                            if let recording = relation.recording {
                                NavigationLink(value: MusicBrainzDestination.recording(id: recording.id, title: recording.title)) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(recording.title).font(.headline)
                                        Text(relation.type ?? role)
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                    }
                }
                if !workRelations.isEmpty {
                    Section("Musical Works") {
                        ForEach(Array(workRelations.enumerated()), id: \.offset) { _, relation in
                            if let work = relation.work {
                                NavigationLink(value: MusicBrainzDestination.musicalWork(id: work.id, title: work.title)) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(work.title).font(.headline)
                                        Text(relation.type ?? role)
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("\(artistName): \(role.capitalized)")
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
            let artist = try await engine.catalog.artist(id: artistID, priority: .userInitiated)
            let relations = artist.relations ?? []
            recordingRelations = relations.filter { $0.recording != nil && rolePredicate($0.type) }
            workRelations = relations.filter { $0.work != nil && rolePredicate($0.type) }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

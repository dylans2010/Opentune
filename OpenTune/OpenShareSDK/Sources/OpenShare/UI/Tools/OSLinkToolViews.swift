#if canImport(SwiftUI)
import CoreImage
import CoreImage.CIFilterBuiltins
import OpenShareCore
import SwiftUI

// MARK: - Paste a track list

struct OSTracklistImportView: View {
    @State private var text = ""
    @State private var title = "Pasted Tracklist"
    @State private var parsed: (playlist: OpenSharePlaylist, warnings: [String])?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OSMetrics.spacingL) {
                Text("Paste a list of songs from anywhere — a message, a website, liner notes. Numbering, bullets and durations are understood.")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField("Playlist name", text: $title).textFieldStyle(.roundedBorder)
                TextEditor(text: $text)
                    .font(.callout.monospaced())
                    .frame(minHeight: 200)
                    .scrollContentBackground(.hidden)
                    .padding(OSMetrics.spacingS)
                    .osCardBackground()
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("1. Fleetwood Mac – Dreams (4:17)\n2. Prince – Kiss\n• Björk – Hyperballad")
                                .font(.callout.monospaced()).foregroundStyle(.tertiary).padding(OSMetrics.spacingM).allowsHitTesting(false)
                        }
                    }
                if let parsed {
                    ForEach(parsed.warnings, id: \.self) { Label($0, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
                    OSTrackListSection(title: "Songs Found", tracks: parsed.playlist.tracks, limit: 100)
                        .transition(.opacity)
                    OSPlaylistOutputActions(playlist: parsed.playlist)
                } else if let error, !text.isEmpty {
                    Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(OSMetrics.spacingL)
            .osReadableWidth()
            .animation(OSMotion.content, value: parsed?.playlist.tracks.count)
        }
        .background(OSColor.groupedBackground.ignoresSafeArea())
        .navigationTitle("Paste Tracklist")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: "\(text)|\(title)") {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            do {
                parsed = try OpenShareTracklist.read(text, title: title.isEmpty ? "Pasted Tracklist" : title)
                error = nil
            } catch {
                parsed = nil
                self.error = OpenShareError.wrap(error).userMessage
            }
        }
    }
}

// MARK: - Link inspector

struct OSLinkInspectorView: View {
    @Environment(\.osHubContext) private var context
    @State private var link = ""
    @State private var copied = 0
    @State private var saved = false
    @State private var request: OSTransferRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OSMetrics.spacingL) {
                Text("See what Open Share reads in a link, and get a clean copy without tracking parameters.")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    TextField("Any link", text: $link)
                        .textFieldStyle(.plain).autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        #endif
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in link = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
                    }
                    .labelStyle(.iconOnly)
                }
                .padding(OSMetrics.spacingM)
                .osCardBackground()
                if let context, !link.trimmingCharacters(in: .whitespaces).isEmpty {
                    report(OpenShareLinkInspection(input: link, detection: context.client.detect(link)), context: context)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(OSMetrics.spacingL)
            .osReadableWidth()
            .animation(OSMotion.content, value: link)
        }
        .background(OSColor.groupedBackground.ignoresSafeArea())
        .navigationTitle("Link Inspector")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $request) { request in
            if let context { OpenShareTransferView(configuration: context.configuration, source: request.source) }
        }
    }

    @ViewBuilder
    private func report(_ inspection: OpenShareLinkInspection, context: OSHubContext) -> some View {
        let (status, symbol, tint, provider, kind): (String, String, Color, OpenShareProviderID?, String?) = {
            switch inspection.detection {
            case let .playlist(reference):
                return ("Open Share can read this \(reference.kind == .album ? "album" : "playlist")", "checkmark.seal.fill", OSColor.done, reference.provider, reference.kind.rawValue)
            case let .shortLink(provider, _):
                return ("A short link — Open Share follows it to the playlist", "arrow.turn.down.right", OSColor.inProgress, provider, nil)
            case let .invalid(error):
                return (error.userMessage, "xmark.octagon.fill", OSColor.error, nil, nil)
            case .empty:
                return ("Paste a link", "link", .secondary, nil, nil)
            }
        }()
        VStack(alignment: .leading, spacing: OSMetrics.spacingM) {
            HStack(spacing: OSMetrics.spacingM) {
                if let provider { OSServiceBadge(provider: provider, size: 40) } else {
                    Image(systemName: symbol).font(.title2).foregroundStyle(tint).frame(width: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.map { context.client.provider(for: $0)?.displayName ?? $0.displayName } ?? inspection.service?.name ?? "Link")
                        .font(.headline)
                    Label(status, systemImage: symbol).font(.caption).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let kind { LabeledContent("Kind", value: kind.capitalized) }
            if let service = inspection.service, let region = service.region { LabeledContent("Region", value: region) }
            if !inspection.removedParameters.isEmpty {
                LabeledContent("Tracking removed", value: inspection.removedParameters.joined(separator: ", "))
            }
            if let cleaned = inspection.cleanedURL {
                Text(cleaned.absoluteString).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                HStack {
                    Button {
                        OSPasteboard.copy(cleaned.absoluteString)
                        copied += 1
                    } label: {
                        Label(copied > 0 ? "Copied" : "Copy Clean Link", systemImage: copied > 0 ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .osGlassButton()
                    .sensoryFeedback(.success, trigger: copied)
                    Button {
                        Task {
                            _ = try? await context.savedLinkStore.save(OpenShareSavedLink(url: cleaned, provider: provider))
                            saved = true
                        }
                    } label: {
                        Label(saved ? "Saved" : "Save Link", systemImage: saved ? "bookmark.fill" : "bookmark").frame(maxWidth: .infinity)
                    }
                    .osGlassButton()
                    .disabled(provider == nil)
                }
                if provider != nil {
                    Button {
                        request = OSTransferRequest(source: .link(cleaned.absoluteString))
                    } label: {
                        Label("Transfer This Playlist", systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity)
                    }
                    .osGlassButton(prominent: true)
                }
            }
        }
        .padding(OSMetrics.spacingL)
        .osCardBackground()
        .onChange(of: link) { saved = false }
    }
}

extension OSHubContext {
    var savedLinkStore: OpenShareSavedLinkStore { OSSavedLinkStores.store(for: configuration.storage) }
}

/// One store per storage root, so every screen reads and writes the same saved links.
enum OSSavedLinkStores {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stores: [URL: OpenShareSavedLinkStore] = [:]
    static func store(for storage: OpenShareStorage) -> OpenShareSavedLinkStore {
        lock.withLock {
            if let store = stores[storage.rootDirectory] { return store }
            let store = OpenShareSavedLinkStore(storage: storage)
            stores[storage.rootDirectory] = store
            return store
        }
    }
}

// MARK: - Share & QR

enum OSQRCode {
    static func image(for text: String, scale: CGFloat = 10) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

struct OSShareView: View {
    @Environment(\.osHubContext) private var context
    @Environment(\.osBrandAccent) private var accent
    @Environment(\.displayScale) private var displayScale
    @State private var playlist: OpenSharePlaylist?
    @State private var style: OpenShareTracklist.Style = .numbered
    @State private var copied = 0

    var body: some View {
        OSToolPage(title: "Share", prompt: "Share a playlist as a QR code, a card image, a file or a plain track list anyone can read.", playlist: $playlist) { playlist in
            VStack(alignment: .leading, spacing: OSMetrics.spacingXL) {
                let card = OSShareCard(playlist: playlist, accent: accent)
                card.osAppear()
                if let image = renderedCard(card) {
                    ShareLink(item: Image(decorative: image, scale: displayScale), preview: SharePreview(playlist.title, image: Image(decorative: image, scale: displayScale))) {
                        Label("Share Card Image", systemImage: "photo").frame(maxWidth: .infinity)
                    }
                    .osGlassButton(prominent: true)
                    .controlSize(.large)
                }
                if let url = playlist.source.url {
                    ShareLink(item: url) { Label("Share Original Link", systemImage: "link").frame(maxWidth: .infinity) }
                        .osGlassButton()
                }
                VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                    OSSectionHeader(title: "Track List")
                    Picker("Style", selection: $style) { ForEach(OpenShareTracklist.Style.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.menu)
                    let text = OpenShareTracklist.write(playlist, style: style)
                    Text(text).font(.caption.monospaced()).lineLimit(12).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(OSMetrics.spacingM).osCardBackground().textSelection(.enabled)
                    HStack {
                        ShareLink(item: text) { Label("Share Text", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                            .osGlassButton()
                        Button {
                            OSPasteboard.copy(text)
                            copied += 1
                        } label: {
                            Label(copied > 0 ? "Copied" : "Copy", systemImage: copied > 0 ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity)
                        }
                        .osGlassButton()
                        .sensoryFeedback(.success, trigger: copied)
                    }
                }
                OSPlaylistOutputActions(playlist: playlist)
            }
        }
    }

    @MainActor
    private func renderedCard(_ card: OSShareCard) -> CGImage? {
        let renderer = ImageRenderer(content: card.frame(width: 360))
        renderer.scale = displayScale
        return renderer.cgImage
    }
}

struct OSShareCard: View {
    let playlist: OpenSharePlaylist
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                OSServiceBadge(provider: playlist.source.provider, size: 28)
                Text(playlist.source.provider.displayName).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Label("Open Share", systemImage: "arrow.left.arrow.right").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.7))
            }
            Text(playlist.title).font(.title2.weight(.bold)).foregroundStyle(.white).lineLimit(2)
            Text("\(playlist.tracks.count) songs").font(.subheadline).foregroundStyle(.white.opacity(0.75))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(playlist.tracks.prefix(5).enumerated()), id: \.offset) { index, track in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.5)).frame(width: 14)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(track.title).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(track.artistText).font(.caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                    }
                }
                if playlist.tracks.count > 5 {
                    Text("+ \(playlist.tracks.count - 5) more").font(.caption2).foregroundStyle(.white.opacity(0.6))
                }
            }
            if let url = playlist.source.url, let qr = OSQRCode.image(for: url.absoluteString) {
                HStack {
                    Spacer()
                    Image(decorative: qr, scale: 1).interpolation(.none).resizable().frame(width: 96, height: 96)
                        .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(20)
        .background(
            LinearGradient(colors: [accent, accent.opacity(0.55), .black.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Saved links

struct OSSavedLinksView: View {
    @Environment(\.osHubContext) private var context
    @State private var links: [OpenShareSavedLink]?
    @State private var newLink = ""
    @State private var error: String?
    @State private var request: OSTransferRequest?

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Save a playlist link for later", text: $newLink)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(add)
                    Button("Save", action: add).disabled(newLink.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error { Text(error).font(.caption).foregroundStyle(OSColor.error) }
            }
            if let links {
                if links.isEmpty {
                    Section {
                        Text("Links you save here wait until you're ready to transfer them.").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Section("Saved") {
                        ForEach(links) { link in
                            Button {
                                request = OSTransferRequest(source: .link(link.url.absoluteString))
                            } label: {
                                HStack(spacing: OSMetrics.spacingM) {
                                    OSServiceBadge(provider: link.provider ?? .web, size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(link.title ?? (link.provider ?? .web).displayName).foregroundStyle(.primary).lineLimit(1)
                                        Text(link.url.absoluteString).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                        if let date = link.lastTransferredAt {
                                            Label("Transferred \(date.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle")
                                                .font(.caption2).foregroundStyle(OSColor.done)
                                        }
                                    }
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { remove([link.id]) } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Saved Links")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .animation(OSMotion.content, value: links?.map(\.id))
        .task { links = await context?.savedLinkStore.all() ?? [] }
        .sheet(item: $request, onDismiss: { Task { links = await context?.savedLinkStore.all() } }) { request in
            if let context { OpenShareTransferView(configuration: context.configuration, source: request.source) }
        }
    }

    private func add() {
        guard let context else { return }
        let text = newLink.trimmingCharacters(in: .whitespacesAndNewlines)
        switch context.client.detect(text) {
        case let .playlist(reference):
            save(OpenShareSavedLink(url: reference.canonicalURL ?? URL(string: text)!, provider: reference.provider), context: context)
        case let .shortLink(provider, url):
            save(OpenShareSavedLink(url: url, provider: provider), context: context)
        case let .invalid(problem):
            error = problem.userMessage
        case .empty:
            break
        }
    }

    private func save(_ link: OpenShareSavedLink, context: OSHubContext) {
        Task {
            do {
                links = try await context.savedLinkStore.save(link)
                newLink = ""
                error = nil
                if let summary = try? await context.client.summary(for: context.client.resolve(link.url.absoluteString)) {
                    var titled = link
                    titled.title = summary.title
                    links = try? await context.savedLinkStore.save(titled)
                }
            } catch {
                self.error = OpenShareError.wrap(error).userMessage
            }
        }
    }

    private func remove(_ ids: Set<String>) {
        Task { links = try? await context?.savedLinkStore.remove(ids: ids) }
    }
}

// MARK: - Statistics

struct OSStatisticsView: View {
    @Environment(\.osHubContext) private var context
    @Environment(\.osBrandAccent) private var accent
    @State private var statistics: OpenShareTransferStatistics?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OSMetrics.spacingXL) {
                if let statistics {
                    if statistics.transfers == 0 {
                        OSUnavailableView(title: "No Transfers Yet", systemImage: "chart.bar", message: "Statistics appear after your first transfer.")
                            .frame(minHeight: 300)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: OSMetrics.spacingS)], spacing: OSMetrics.spacingS) {
                            OSStatTile(value: "\(statistics.transfers)", label: "Transfers", symbol: "arrow.left.arrow.right").osAppear(0)
                            OSStatTile(value: "\(statistics.songsTransferred)", label: "Songs transferred", symbol: "music.note").osAppear(1)
                            OSStatTile(value: statistics.matchRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", label: "Songs found", symbol: "scope").osAppear(2)
                            OSStatTile(value: "\(statistics.providers.count)", label: "Services used", symbol: "square.grid.2x2").osAppear(3)
                        }
                        if !statistics.providers.isEmpty {
                            VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                                OSSectionHeader(title: "By Service")
                                OSBarList(items: statistics.providers.map { ($0.provider.displayName, $0.songs) }, tint: accent)
                            }
                            .osAppear(4)
                        }
                        if statistics.months.count > 1 {
                            VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                                OSSectionHeader(title: "Songs per Month")
                                OSBarList(items: statistics.months.suffix(12).map { ($0.start.formatted(.dateTime.month(.abbreviated).year()), $0.songs) }, tint: .teal)
                            }
                            .osAppear(5)
                        }
                        if let largest = statistics.largest {
                            LabeledContent("Largest transfer", value: "\(largest.playlistName ?? "Playlist") · \(largest.transferredTracks) songs")
                                .padding(OSMetrics.spacingM).osCardBackground()
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(OSMetrics.spacingL)
            .osReadableWidth()
        }
        .background(OSColor.groupedBackground.ignoresSafeArea())
        .navigationTitle("Statistics")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            guard let context else { return }
            let identity = context.configuration.destination.identity
            let sessions = Set(await context.client.transfers().filter { $0.destination == identity }.map(\.id))
            let history = await context.client.history().filter { sessions.isEmpty || sessions.contains($0.id) }
            withAnimation(OSMotion.content) { statistics = OpenShareTransferStatistics(history: history) }
        }
    }
}

// MARK: - Batch transfer

struct OSBatchTransferView: View {
    struct Item: Identifiable, Equatable {
        enum State: Equatable { case waiting, done, notFinished, invalid(String) }
        let id = UUID()
        let input: String
        var provider: OpenShareProviderID?
        var state: State
    }

    @Environment(\.osHubContext) private var context
    @State private var text = ""
    @State private var items: [Item] = []
    @State private var current: Item.ID?
    @State private var request: OSTransferRequest?
    @State private var continues = true

    var body: some View {
        List {
            Section {
                TextEditor(text: $text)
                    .font(.callout.monospaced())
                    .frame(minHeight: 110)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Paste several playlist links — from any services, one per line or mixed into text.")
                                .font(.callout).foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 4).allowsHitTesting(false)
                        }
                    }
                Button("Add Links", action: addLinks).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Toggle("Open the next one automatically", isOn: $continues)
            } footer: {
                Text("Each playlist goes through the full Open Share transfer, one after another.")
            }
            if !items.isEmpty {
                Section("Queue") {
                    ForEach(items) { item in
                        HStack(spacing: OSMetrics.spacingM) {
                            OSServiceBadge(provider: item.provider ?? .web, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((item.provider ?? .web).displayName).font(.subheadline.weight(.semibold))
                                Text(item.input).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                if case let .invalid(message) = item.state { Text(message).font(.caption2).foregroundStyle(OSColor.error) }
                            }
                            Spacer()
                            stateIcon(item.state)
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    .onDelete { items.remove(atOffsets: $0) }
                }
                Section {
                    Button {
                        openNext()
                    } label: {
                        Label(items.contains { $0.state == .done } ? "Continue" : "Start Transfers", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .disabled(!items.contains { $0.state == .waiting || $0.state == .notFinished })
                }
            }
        }
        .navigationTitle("Batch Transfer")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .animation(OSMotion.content, value: items)
        .sensoryFeedback(.success, trigger: items.filter { $0.state == .done }.count)
        .sheet(item: $request, onDismiss: finishedCurrent) { request in
            if let context { OpenShareTransferView(configuration: context.configuration, source: request.source) }
        }
    }

    @ViewBuilder
    private func stateIcon(_ state: Item.State) -> some View {
        switch state {
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(OSColor.done).transition(.scale)
        case .notFinished: Image(systemName: "arrow.clockwise.circle").foregroundStyle(.orange)
        case .invalid: Image(systemName: "xmark.circle").foregroundStyle(OSColor.error)
        }
    }

    private func addLinks() {
        guard let context else { return }
        let found = OpenShareLinkExtractor.links(in: text).map(\.absoluteString)
        let inputs = found.isEmpty ? text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : found
        for input in inputs where !items.contains(where: { $0.input == input }) {
            switch context.client.detect(input) {
            case let .playlist(reference): items.append(Item(input: input, provider: reference.provider, state: .waiting))
            case let .shortLink(provider, _): items.append(Item(input: input, provider: provider, state: .waiting))
            case let .invalid(error): items.append(Item(input: input, state: .invalid(error.userMessage)))
            case .empty: break
            }
        }
        text = ""
    }

    private func openNext() {
        guard let next = items.first(where: { $0.state == .waiting || $0.state == .notFinished }) else { return }
        current = next.id
        request = OSTransferRequest(source: .link(next.input))
    }

    private func finishedCurrent() {
        guard let id = current, let context, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let input = items[index].input
        current = nil
        Task {
            let resolved = try? await context.client.resolve(input)
            let candidates = Set(([URL(string: input).map(OpenSharePlaylistResolver.strippingTracking), resolved?.canonicalURL].compactMap { $0 }).map(\.absoluteString) + [input])
            let recent = await context.client.history().filter { Date().timeIntervalSince($0.completedAt) < 6 * 3600 }
            let finished = recent.contains { entry in
                guard let url = entry.sourceURL else { return false }
                return candidates.contains(url.absoluteString) || candidates.contains(OpenSharePlaylistResolver.strippingTracking(url).absoluteString)
            }
            items[index].state = finished ? .done : .notFinished
            if finished, continues {
                try? await Task.sleep(nanoseconds: 600_000_000)
                openNext()
            }
        }
    }
}

// MARK: - Services directory

struct OSServicesDirectoryView: View {
    @State private var query = ""

    var body: some View {
        List {
            Section {
                Label {
                    Text("Any other service works too: paste its share link and Open Share reads whatever its public page publishes.")
                        .font(.subheadline)
                } icon: {
                    Image(systemName: "globe").foregroundStyle(.tint)
                }
            }
            Section("\(OpenShareServiceCatalog.services.count) Services by Name") {
                ForEach(Array(OpenShareServiceCatalog.search(query).enumerated()), id: \.element.id) { index, service in
                    HStack(spacing: OSMetrics.spacingM) {
                        OSServiceBadge(provider: service.id, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(service.name).font(.body.weight(.semibold))
                                if let region = service.region {
                                    Text(region).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(.quaternary, in: Capsule())
                                }
                            }
                            Text(service.example).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .osAppear(index)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .searchable(text: $query, prompt: "Search services or regions")
        .navigationTitle("Supported Services")
        .animation(OSMotion.content, value: query)
    }
}
#endif

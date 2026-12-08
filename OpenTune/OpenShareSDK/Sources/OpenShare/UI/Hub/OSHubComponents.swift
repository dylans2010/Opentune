#if canImport(SwiftUI)
import OpenShareCore
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// What every hub screen needs: the configuration, its client, and the destination's library
/// when it shares one.
struct OSHubContext {
    let configuration: OpenShareConfiguration
    var client: OpenShareClient { configuration.client }
    var destinationName: String { configuration.destination.identity.displayName }
    var library: (any OpenSharePlaylistLibrary)? { configuration.destination.playlistLibrary }
    var accent: Color { configuration.accent ?? OSColor.brand }

    /// Writes `playlist` as an Open Share document in temporary storage, so the official
    /// transfer screen can open it like any playlist file.
    func documentFile(for playlist: OpenSharePlaylist) throws -> URL {
        try configuration.storage.prepare()
        let document = OpenShareDocument(playlist: playlist.renumbered())
        let encoded = try OpenShareSerialization.encode(document, format: .openShare)
        let safe = playlist.title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let name = String((safe.isEmpty ? "Playlist" : safe).prefix(80))
        let directory = configuration.storage.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(name).\(OpenShareDocument.fileExtension)")
        try encoded.data.write(to: url, options: .atomic)
        return url
    }
}

private struct OSHubContextKey: EnvironmentKey {
    static let defaultValue: OSHubContext? = nil
}

extension EnvironmentValues {
    var osHubContext: OSHubContext? {
        get { self[OSHubContextKey.self] }
        set { self[OSHubContextKey.self] = newValue }
    }
}

struct OSTransferRequest: Identifiable {
    let id = UUID()
    let source: OpenShareTransferSource
}

enum OSPasteboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    /// Whether the pasteboard holds a link, without reading it (no paste prompt).
    static var hasLink: Bool {
        #if canImport(UIKit)
        UIPasteboard.general.hasURLs || UIPasteboard.general.hasStrings
        #else
        NSPasteboard.general.string(forType: .string) != nil
        #endif
    }
}

/// Where a tool's playlist comes from: a link from any service, a playlist in the app's
/// library, a playlist file, or a pasted track list.
struct OSPlaylistSourceView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case link = "Link", library = "Library", file = "File", text = "Text"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .link: return "link"
            case .library: return "music.note.house"
            case .file: return "doc"
            case .text: return "text.alignleft"
            }
        }
    }

    let title: String
    let onLoad: (OpenSharePlaylist) -> Void
    @Environment(\.osHubContext) private var context
    @State private var mode: Mode = .link
    @State private var link = ""
    @State private var text = ""
    @State private var loading = false
    @State private var error: String?
    @State private var libraryPlaylists: [OpenShareLibraryPlaylist]?
    @State private var showsImporter = false
    @State private var progress: OpenShareRetrievalProgress?

    private var modes: [Mode] { Mode.allCases.filter { $0 != .library || context?.library != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingL) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Picker("Source", selection: $mode) {
                ForEach(modes) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch mode {
                case .link: linkInput
                case .library: libraryList
                case .file: fileInput
                case .text: textInput
                }
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))

            if loading {
                HStack(spacing: OSMetrics.spacingS) {
                    ProgressView().controlSize(.small)
                    Text(progress.map { p in p.totalTracks.map { "Reading \(p.loadedTracks) of \($0) songs…" } ?? "Reading \(p.loadedTracks) songs…" } ?? "Reading the playlist…")
                        .font(.footnote).foregroundStyle(.secondary).contentTransition(.numericText())
                }
                .transition(.opacity)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(OSColor.error).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .osAnimation(OSMotion.content, value: mode)
        .osAnimation(OSMotion.content, value: loading)
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: Self.fileTypes) { result in
            if case let .success(url) = result { load { try await context.read(url) } }
        }
    }

    private var linkInput: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            HStack(spacing: OSMetrics.spacingS) {
                if let provider = context.flatMap({ detectedProvider($0) }) {
                    OSServiceBadge(provider: provider, size: 26).transition(.scale.combined(with: .opacity))
                }
                TextField("Playlist link from any service", text: $link)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit(loadLink)
                PasteButton(payloadType: String.self) { strings in
                    guard let first = strings.first else { return }
                    Task { @MainActor in
                        link = first.trimmingCharacters(in: .whitespacesAndNewlines)
                        loadLink()
                    }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
            }
            .padding(OSMetrics.spacingM)
            .osCardBackground()
            .osAnimation(value: context.flatMap { detectedProvider($0) })
            Button(action: loadLink) {
                Text("Read Playlist").frame(maxWidth: .infinity)
            }
            .osGlassButton(prominent: true)
            .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || loading)
        }
    }

    private func detectedProvider(_ context: OSHubContext) -> OpenShareProviderID? {
        switch context.client.detect(link) {
        case let .playlist(reference): return reference.provider
        case let .shortLink(provider, _): return provider
        default: return nil
        }
    }

    @ViewBuilder
    private var libraryList: some View {
        if let libraryPlaylists {
            if libraryPlaylists.isEmpty {
                Text("There are no playlists in \(context?.destinationName ?? "the library") yet.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(libraryPlaylists.prefix(200).enumerated()), id: \.element.id) { index, playlist in
                        Button {
                            load { try await context?.library?.libraryPlaylist(id: playlist.id).playlist }
                        } label: {
                            HStack(spacing: OSMetrics.spacingM) {
                                OSArtworkView(url: playlist.artwork?.url, size: 40, symbol: "music.note.list")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).font(.body).foregroundStyle(.primary).lineLimit(1)
                                    Text(playlist.trackCount == 1 ? "1 song" : "\(playlist.trackCount) songs").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(OSPressableStyle())
                        .osAppear(index)
                        if index < min(libraryPlaylists.count, 200) - 1 { Divider() }
                    }
                }
                .padding(.horizontal, OSMetrics.spacingM)
                .osCardBackground()
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 80)
                .task {
                    libraryPlaylists = (try? await context?.library?.libraryPlaylists()) ?? []
                }
        }
    }

    private var fileInput: some View {
        Button {
            showsImporter = true
        } label: {
            Label("Choose a Playlist File", systemImage: "folder").frame(maxWidth: .infinity)
        }
        .osGlassButton()
        .controlSize(.large)
    }

    private var textInput: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            TextEditor(text: $text)
                .font(.callout.monospaced())
                .frame(minHeight: 140)
                .scrollContentBackground(.hidden)
                .padding(OSMetrics.spacingS)
                .osCardBackground()
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("One song per line, e.g.\nDaft Punk – One More Time\nRobyn – Dancing On My Own")
                            .font(.callout.monospaced()).foregroundStyle(.tertiary)
                            .padding(OSMetrics.spacingM).allowsHitTesting(false)
                    }
                }
            Button {
                load { try OpenShareTracklist.read(text).playlist }
            } label: {
                Text("Use These Songs").frame(maxWidth: .infinity)
            }
            .osGlassButton(prominent: true)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func loadLink() {
        let input = link
        let client = context?.client
        load {
            try await client?.playlist(from: input, progress: { update in
                Task { @MainActor in progress = update }
            })
        }
    }

    private func load(_ work: @escaping @MainActor () async throws -> OpenSharePlaylist?) {
        error = nil
        loading = true
        progress = nil
        Task {
            defer { loading = false }
            do {
                guard let playlist = try await work(), !playlist.tracks.isEmpty else {
                    error = "That playlist has no songs."
                    return
                }
                onLoad(playlist.renumbered())
            } catch {
                let mapped = OpenShareError.wrap(error)
                if mapped != .cancelled { self.error = mapped.userMessage }
            }
        }
    }

    static var fileTypes: [UTType] {
        let types = OSPlaylistFile.extensions.compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.data] : types
    }
}

private extension Optional where Wrapped == OSHubContext {
    func read(_ url: URL) async throws -> OpenSharePlaylist? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try await self?.client.read(url).playlist
    }
}

/// The header for a loaded playlist, with a way to pick another.
struct OSLoadedPlaylistHeader: View {
    let playlist: OpenSharePlaylist
    let onChange: () -> Void

    var body: some View {
        HStack(spacing: OSMetrics.spacingM) {
            OSArtworkView(url: playlist.artwork?.url, size: 56, symbol: "music.note.list")
            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.title).font(.headline).lineLimit(2)
                HStack(spacing: 6) {
                    OSServiceBadge(provider: playlist.source.provider, size: 18)
                    Text("\(playlist.source.provider.displayName) · \(playlist.tracks.count) \(playlist.tracks.count == 1 ? "song" : "songs")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("Change", action: onChange).font(.subheadline.weight(.semibold))
        }
        .padding(OSMetrics.spacingM)
        .osCardBackground()
        .osAppear()
    }
}

/// What can be done with a playlist a tool produced: rebuild it in the destination through the
/// official transfer screen, share it as a file, or copy it as text.
struct OSPlaylistOutputActions: View {
    let playlist: OpenSharePlaylist
    var primaryTitle: String?
    @Environment(\.osHubContext) private var context
    @State private var request: OSTransferRequest?
    @State private var fileURL: URL?
    @State private var error: String?
    @State private var copied = 0

    var body: some View {
        VStack(spacing: OSMetrics.spacingS) {
            Button {
                transfer()
            } label: {
                Label(primaryTitle ?? "Create in \(context?.destinationName ?? "Library")", systemImage: "arrow.left.arrow.right")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .osGlassButton(prominent: true)
            .controlSize(.large)
            .disabled(playlist.tracks.isEmpty)
            HStack(spacing: OSMetrics.spacingS) {
                if let fileURL {
                    ShareLink(item: fileURL) {
                        Label("Share File", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .osGlassButton()
                }
                Button {
                    OSPasteboard.copy(OpenShareTracklist.write(playlist, style: .numbered))
                    copied += 1
                } label: {
                    Label(copied > 0 ? "Copied" : "Copy as Text", systemImage: copied > 0 ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                        .contentTransition(.symbolEffect(.replace))
                }
                .osGlassButton()
                .sensoryFeedback(.success, trigger: copied)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(OSColor.error)
            }
        }
        .task(id: playlist) { fileURL = try? context?.documentFile(for: playlist) }
        .sheet(item: $request) { request in
            if let context {
                OpenShareTransferView(configuration: context.configuration, source: request.source)
            }
        }
    }

    private func transfer() {
        do {
            guard let url = try fileURL ?? context?.documentFile(for: playlist) else { return }
            request = OSTransferRequest(source: .file(url))
        } catch {
            self.error = OpenShareError.wrap(error).userMessage
        }
    }
}

/// A compact, lazily drawn list of songs.
struct OSTrackListSection: View {
    let title: String
    let tracks: [OpenShareTrack]
    var limit = 300
    var symbol: String?
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            OSSectionHeader(title: title, count: tracks.count)
            LazyVStack(spacing: 0) {
                ForEach(Array(tracks.prefix(limit).enumerated()), id: \.offset) { index, track in
                    OSTrackLine(
                        title: track.title,
                        subtitle: [track.artistText, track.durationMs.map(OpenShareTracklist.formatDuration)].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "),
                        symbol: symbol, tint: tint, artworkURL: symbol == nil ? track.artwork?.url : nil
                    )
                    .padding(.vertical, 6)
                    if index < min(tracks.count, limit) - 1 { Divider() }
                }
            }
            .padding(.horizontal, OSMetrics.spacingM)
            .osCardBackground()
            if tracks.count > limit {
                Text("And \(tracks.count - limit) more.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The standard frame of a tool: a scrolling page that first asks for a playlist.
struct OSToolPage<Content: View>: View {
    let title: String
    let prompt: String
    @Binding var playlist: OpenSharePlaylist?
    @ViewBuilder var content: (OpenSharePlaylist) -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OSMetrics.spacingXL) {
                if let playlist {
                    OSLoadedPlaylistHeader(playlist: playlist) { self.playlist = nil }
                    content(playlist)
                } else {
                    OSPlaylistSourceView(title: prompt) { loaded in playlist = loaded }
                        .osAppear()
                }
            }
            .padding(OSMetrics.spacingL)
            .osReadableWidth()
            .osAnimation(OSMotion.content, value: playlist?.id)
        }
        .background(OSColor.groupedBackground.ignoresSafeArea())
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
#endif

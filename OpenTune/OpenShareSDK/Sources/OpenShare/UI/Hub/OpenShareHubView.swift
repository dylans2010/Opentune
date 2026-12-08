#if canImport(SwiftUI)
import OpenShareCore
import SwiftUI
import UniformTypeIdentifiers

/// Open Share's home: bring playlists in from any music service, work on them with the
/// playlist tools, and keep track of past transfers. Every action opens Open Share's own screens.
///
/// `OpenShareHubView` has no navigation stack of its own, so it can be pushed onto an app's stack;
/// `OpenShareHubSheet` wraps it for modal presentation, and `OpenShareManager` presents the sheet.
public struct OpenShareHubView: View {
    private let context: OSHubContext
    @State private var sheet: Sheet?
    @State private var link = ""
    @State private var showsFileImporter = false
    @State private var clipboardHasLink = false
    @State private var recent: [OpenShareHistoryEntry] = []
    @State private var resumableCount = 0
    @FocusState private var linkFocused: Bool

    public init(configuration: OpenShareConfiguration) {
        context = OSHubContext(configuration: configuration)
    }

    enum Sheet: Identifiable {
        case transfer(OpenShareTransferSource)
        case tool(Tool)
        case history, sync, merge, export

        var id: String {
            switch self {
            case let .transfer(source): return "transfer-\(source)"
            case let .tool(tool): return "tool-\(tool.rawValue)"
            case .history: return "history"
            case .sync: return "sync"
            case .merge: return "merge"
            case .export: return "export"
            }
        }
    }

    enum Tool: String, CaseIterable, Identifiable {
        case batch, tracklist, insights, duplicates, filters, sort, split, compare, share, inspector, saved, statistics, services
        var id: String { rawValue }

        var title: String {
            switch self {
            case .batch: return "Batch Transfer"
            case .tracklist: return "Paste Tracklist"
            case .insights: return "Insights"
            case .duplicates: return "Find Duplicates"
            case .filters: return "Smart Filters"
            case .sort: return "Sort & Shuffle"
            case .split: return "Split"
            case .compare: return "Compare"
            case .share: return "Share & QR"
            case .inspector: return "Link Inspector"
            case .saved: return "Saved Links"
            case .statistics: return "Statistics"
            case .services: return "Services"
            }
        }

        var caption: String {
            switch self {
            case .batch: return "Several links, one after another"
            case .tracklist: return "Turn a list of songs into a playlist"
            case .insights: return "Length, artists, decades, versions"
            case .duplicates: return "Songs that appear more than once"
            case .filters: return "Clean only, no live versions, length"
            case .sort: return "By artist, title, year — or shuffle"
            case .split: return "Into parts by size, time or artist"
            case .compare: return "What two playlists share"
            case .share: return "Card image, QR code, text list"
            case .inspector: return "Check and clean any link"
            case .saved: return "Links kept for later"
            case .statistics: return "Everything you've transferred"
            case .services: return "\(OpenShareServiceCatalog.services.count) services, and any other"
            }
        }

        var symbol: String {
            switch self {
            case .batch: return "square.stack.3d.up"
            case .tracklist: return "text.badge.plus"
            case .insights: return "chart.bar.xaxis"
            case .duplicates: return "square.on.square.dashed"
            case .filters: return "line.3.horizontal.decrease.circle"
            case .sort: return "arrow.up.arrow.down.circle"
            case .split: return "scissors"
            case .compare: return "circle.lefthalf.filled"
            case .share: return "qrcode"
            case .inspector: return "magnifyingglass.circle"
            case .saved: return "bookmark"
            case .statistics: return "chart.pie"
            case .services: return "square.grid.3x3"
            }
        }

        var tint: Color {
            switch self {
            case .batch, .tracklist: return .blue
            case .insights, .statistics: return .purple
            case .duplicates, .filters: return .orange
            case .sort, .split: return .teal
            case .compare: return .pink
            case .share, .inspector: return .indigo
            case .saved, .services: return .green
            }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: OSMetrics.spacingS)]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OSMetrics.spacingXL) {
                header
                if clipboardHasLink { clipboardCard.transition(.move(edge: .top).combined(with: .opacity)) }
                linkCard
                servicesStrip
                section("Bring Songs In", tools: [.batch, .tracklist], offset: 0) {
                    Button { showsFileImporter = true } label: {
                        OSFeatureTile(title: "Import File", caption: "Open Share, CSV, M3U, XSPF and more", symbol: "doc.badge.arrow.up", tint: .blue)
                    }
                    .buttonStyle(OSPressableStyle())
                }
                section("Playlist Tools", tools: [.insights, .duplicates, .filters, .sort, .split, .compare, .share, .inspector], offset: 3) { EmptyView() }
                if context.library != nil {
                    librarySection
                }
                section("Your Open Share", tools: [.saved, .statistics, .services], offset: 14) {
                    Button { sheet = .history } label: {
                        OSFeatureTile(title: "History", caption: resumableCount > 0 ? "\(resumableCount) interrupted transfer\(resumableCount == 1 ? "" : "s")" : "Past transfers and results", symbol: "clock.arrow.circlepath", tint: .green)
                    }
                    .buttonStyle(OSPressableStyle())
                }
                if !recent.isEmpty { recentSection }
                footer
            }
            .padding(.horizontal, OSMetrics.spacingL)
            .padding(.bottom, OSMetrics.spacingXL)
            .osReadableWidth()
            .animation(OSMotion.content, value: clipboardHasLink)
        }
        .background(OSColor.groupedBackground.ignoresSafeArea())
        .navigationTitle("Open Share")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .tint(context.accent)
        .environment(\.osBrandAccent, context.accent)
        .environment(\.osHubContext, context)
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: OSPlaylistSourceView.fileTypes) { result in
            if case let .success(url) = result { sheet = .transfer(.file(url)) }
        }
        .sheet(item: $sheet, onDismiss: refresh) { sheet in
            sheetContent(sheet)
                .tint(context.accent)
                .environment(\.osBrandAccent, context.accent)
                .environment(\.osHubContext, context)
        }
        .task { refresh() }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in clipboardHasLink = OSPasteboard.hasLink }
        #endif
    }

    // MARK: Sections

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            OSAuroraBackground()
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: OSMetrics.radiusL, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                OSIdentityMark()
                Text("Bring playlists from any music service")
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Open Share reads the playlist, finds every song in \(context.destinationName) and builds it for you.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(OSMetrics.spacingL)
        }
        .padding(.top, OSMetrics.spacingS)
        .osAppear()
    }

    private var clipboardCard: some View {
        HStack(spacing: OSMetrics.spacingM) {
            Image(systemName: "doc.on.clipboard")
                .font(.title3.weight(.semibold))
                .foregroundStyle(context.accent)
                .symbolEffect(.bounce, value: clipboardHasLink)
            VStack(alignment: .leading, spacing: 2) {
                Text("Copied a playlist link?").font(.subheadline.weight(.semibold))
                Text("Paste it to transfer straight away.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            PasteButton(payloadType: String.self) { strings in
                guard let text = strings.first else { return }
                Task { @MainActor in
                    let candidate = OpenShareLinkExtractor.links(in: text).first?.absoluteString ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
                    switch context.client.detect(candidate) {
                    case .playlist, .shortLink: sheet = .transfer(.link(candidate))
                    default: link = candidate
                    }
                    clipboardHasLink = false
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
        }
        .padding(OSMetrics.spacingM)
        .modifier(OSGlassSurface(shape: RoundedRectangle(cornerRadius: OSMetrics.radiusM, style: .continuous), tint: context.accent.opacity(0.12)))
    }

    private var detection: OpenShareLinkDetection { context.client.detect(link) }

    private var detectedProvider: OpenShareProviderID? {
        switch detection {
        case let .playlist(reference): return reference.provider
        case let .shortLink(provider, _): return provider
        default: return nil
        }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            HStack(spacing: OSMetrics.spacingS) {
                Group {
                    if let detectedProvider {
                        OSServiceBadge(provider: detectedProvider, size: 30)
                    } else {
                        Image(systemName: "link").font(.headline).foregroundStyle(.secondary).frame(width: 30, height: 30)
                    }
                }
                .transition(.scale.combined(with: .opacity))
                TextField("Paste a playlist link from any service", text: $link)
                    .textFieldStyle(.plain)
                    .focused($linkFocused)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .submitLabel(.go)
                    .onSubmit(startLink)
                if !link.isEmpty {
                    Button(action: startLink) {
                        Image(systemName: "arrow.right.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(detectedProvider == nil ? Color.secondary : context.accent)
                    .disabled(detectedProvider == nil)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("Transfer this playlist")
                }
            }
            .padding(OSMetrics.spacingM)
            .osCardBackground()
            Group {
                if let detectedProvider {
                    Text("\(context.client.provider(for: detectedProvider)?.displayName ?? detectedProvider.displayName) link — ready to transfer")
                        .foregroundStyle(OSColor.done)
                } else if case let .invalid(error) = detection {
                    Text(error.userMessage).foregroundStyle(OSColor.error)
                } else {
                    Text("Spotify, Apple Music, YouTube Music, Deezer, TIDAL, SoundCloud and every other service with a share link.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .contentTransition(.opacity)
        }
        .osAnimation(OSMotion.content, value: detectedProvider)
        .osAnimation(OSMotion.content, value: link.isEmpty)
        .osAppear(1)
    }

    private var servicesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OSMetrics.spacingS) {
                ForEach(Array(OpenShareServiceCatalog.services.prefix(18).enumerated()), id: \.element.id) { index, service in
                    Button { sheet = .tool(.services) } label: {
                        VStack(spacing: 4) {
                            OSServiceBadge(provider: service.id, size: 44)
                            Text(service.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1).frame(width: 64)
                        }
                    }
                    .buttonStyle(OSPressableStyle())
                    .osAppear(index + 2)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .accessibilityLabel("Supported services")
    }

    private func section<Extra: View>(_ title: String, tools: [Tool], offset: Int, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            OSSectionHeader(title: title)
            LazyVGrid(columns: columns, spacing: OSMetrics.spacingS) {
                ForEach(Array(tools.enumerated()), id: \.element.id) { index, tool in
                    Button { sheet = .tool(tool) } label: {
                        OSFeatureTile(title: tool.title, caption: tool.caption, symbol: tool.symbol, tint: tool.tint)
                    }
                    .buttonStyle(OSPressableStyle())
                    .osAppear(offset + index)
                }
                extra().osAppear(offset + tools.count)
            }
        }
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            OSSectionHeader(title: "\(context.destinationName) Playlists")
            LazyVGrid(columns: columns, spacing: OSMetrics.spacingS) {
                Button { sheet = .sync } label: {
                    OSFeatureTile(title: "Sync", caption: "Keep transferred playlists up to date", symbol: "arrow.triangle.2.circlepath", tint: .mint)
                }
                .buttonStyle(OSPressableStyle())
                Button { sheet = .merge } label: {
                    OSFeatureTile(title: "Merge", caption: "Combine playlists without repeats", symbol: "arrow.triangle.merge", tint: .mint)
                }
                .buttonStyle(OSPressableStyle())
                Button { sheet = .export } label: {
                    OSFeatureTile(title: "Export", caption: "Save as Open Share, CSV, XML…", symbol: "square.and.arrow.up", tint: .mint)
                }
                .buttonStyle(OSPressableStyle())
            }
        }
        .osAppear(12)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            OSSectionHeader(title: "Recent")
            VStack(spacing: 0) {
                ForEach(Array(recent.prefix(4).enumerated()), id: \.element.id) { index, entry in
                    Button {
                        sheet = .transfer(.transfer(id: entry.id))
                    } label: {
                        HStack(spacing: OSMetrics.spacingM) {
                            OSServiceBadge(provider: entry.sourceProvider, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.playlistName ?? "Playlist").font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                Text("\(entry.transferredTracks) of \(entry.totalTracks) songs · \(entry.completedAt.formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: entry.outcome.symbolName).foregroundStyle(entry.failedTracks == 0 ? OSColor.done : .orange)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(OSPressableStyle())
                    if index < min(recent.count, 4) - 1 { Divider() }
                }
            }
            .padding(.horizontal, OSMetrics.spacingM)
            .osCardBackground()
        }
        .osAppear(18)
    }

    private var footer: some View {
        Text("Open Share reads only what a playlist's public page or your file contains, never changes the source service, and stores transfer details on this device.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case let .transfer(source):
            OpenShareTransferView(configuration: context.configuration, source: source)
        case .history:
            NavigationStack { OpenShareHistoryView(configuration: context.configuration).toolbar { OSDoneToolbar() } }
        case .sync:
            OpenShareSyncSheet(configuration: context.configuration)
        case .merge:
            OpenShareMergeSheet(configuration: context.configuration)
        case .export:
            OpenShareExportSheet(configuration: context.configuration)
        case let .tool(tool):
            NavigationStack {
                toolView(tool).toolbar { OSDoneToolbar() }
            }
        }
    }

    @ViewBuilder
    private func toolView(_ tool: Tool) -> some View {
        switch tool {
        case .batch: OSBatchTransferView()
        case .tracklist: OSTracklistImportView()
        case .insights: OSInsightsView()
        case .duplicates: OSDuplicatesView()
        case .filters: OSFilterView()
        case .sort: OSSortView()
        case .split: OSSplitView()
        case .compare: OSCompareView()
        case .share: OSShareView()
        case .inspector: OSLinkInspectorView()
        case .saved: OSSavedLinksView()
        case .statistics: OSStatisticsView()
        case .services: OSServicesDirectoryView()
        }
    }

    private func startLink() {
        guard detectedProvider != nil else { return }
        linkFocused = false
        sheet = .transfer(.link(link.trimmingCharacters(in: .whitespacesAndNewlines)))
        link = ""
    }

    private func refresh() {
        clipboardHasLink = OSPasteboard.hasLink
        let context = context
        Task {
            let identity = context.configuration.destination.identity
            let sessions = await context.client.transfers().filter { $0.destination == identity }
            let ids = Set(sessions.map(\.id))
            let history = await context.client.history().filter { ids.contains($0.id) }
            recent = history.sorted { $0.completedAt > $1.completedAt }
            resumableCount = await context.client.resumableTransfers().filter { $0.destination == identity }.count
        }
    }
}

/// `OpenShareHubView` in its own navigation stack with a Done button, for modal presentation.
public struct OpenShareHubSheet: View {
    private let configuration: OpenShareConfiguration

    public init(configuration: OpenShareConfiguration) {
        self.configuration = configuration
    }

    public var body: some View {
        NavigationStack {
            OpenShareHubView(configuration: configuration).toolbar { OSDoneToolbar() }
        }
    }
}

extension OpenShareHubView {
    init(manager: OpenShareManager) {
        self.init(configuration: manager.configuration)
    }
}
#endif

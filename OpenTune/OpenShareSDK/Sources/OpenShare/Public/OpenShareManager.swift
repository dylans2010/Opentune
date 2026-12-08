#if canImport(SwiftUI)
import Foundation
import OpenShareCore
import SwiftUI

/// The one object an app creates to use Open Share.
///
/// ```swift
/// @StateObject private var openShare = OpenShareManager(destination: MyLibraryAdapter())
///
/// var body: some Scene {
///     WindowGroup {
///         ContentView()
///             .openShare(openShare)          // connects the manager to the app
///     }
/// }
///
/// // Anywhere inside: the official entry point…
/// OpenShareButton()
/// // …or an action from the environment.
/// @Environment(\.openShare) private var openShare
/// openShare?.presentTransfer(.link(url))
/// ```
///
/// The manager only decides *that* an Open Share screen is shown; every screen is Open Share's
/// own (`OpenShareHubView`, `OpenShareTransferView`, …) and is presented by the host that
/// `.openShare(_:)` installs. There is no way to substitute another interface: the screens are the
/// only public views, their contents are internal, and transfers can't be started without them
/// (`OpenShareIntegrationGuard`).
@MainActor
public final class OpenShareManager: ObservableObject {
    public enum Screen: Hashable, Sendable {
        case hub
        case transfer(OpenShareTransferSource)
        case history
        case services
    }

    struct Presentation: Identifiable {
        let id = UUID()
        let screen: Screen
    }

    public let configuration: OpenShareConfiguration
    public let savedLinks: OpenShareSavedLinkStore
    @Published var presentation: Presentation?
    @Published public private(set) var lastResult: OpenShareTransferResult?
    var hostCount = 0

    public init(configuration: OpenShareConfiguration) {
        var configuration = configuration
        let completion = configuration.onCompletion
        let savedLinks = OSSavedLinkStores.store(for: configuration.storage)
        self.savedLinks = savedLinks
        let relay = OSManagerRelay()
        configuration.onCompletion = { result in
            relay.manager?.lastResult = result
            if let url = result.sourceURL { Task { try? await savedLinks.markTransferred(url: url) } }
            OSCompletionNotifier.transferFinished(result)
            completion?(result)
        }
        self.configuration = configuration
        relay.manager = self
    }

    /// Builds a manager for `destination` reading links from every service Open Share knows
    /// (`OpenShareProviders.all()`), unless `providers` narrows it.
    public convenience init(
        destination: any OpenShareDestination,
        providers: [any OpenShareProvider] = OpenShareProviders.all(),
        options: OpenShareTransferOptions = .automatic,
        capabilities: OpenShareTransferCapabilities = .all,
        accent: Color? = nil,
        storage: OpenShareStorage = .applicationSupport,
        onCompletion: (@MainActor @Sendable (OpenShareTransferResult) -> Void)? = nil,
        onOpenPlaylist: (@MainActor @Sendable (_ playlistID: String) -> Void)? = nil
    ) {
        self.init(configuration: OpenShareConfiguration(
            destination: destination, providers: providers, options: options, capabilities: capabilities, accent: accent,
            storage: storage, onCompletion: onCompletion, onOpenPlaylist: onOpenPlaylist
        ))
    }

    public var client: OpenShareClient { configuration.client }
    public var isPresenting: Bool { presentation != nil }

    public func present(_ screen: Screen = .hub) {
        #if DEBUG
        if hostCount == 0 {
            print("OpenShare: present(\(screen)) was called but no view has .openShare(manager) applied, so nothing can be shown.")
        }
        #endif
        presentation = Presentation(screen: screen)
    }

    public func presentHub() { present(.hub) }
    public func presentTransfer(_ source: OpenShareTransferSource = .none) { present(.transfer(source)) }
    public func dismiss() { presentation = nil }

    /// Whether `url` is something Open Share opens: an `.openshare` file, any playlist file it
    /// reads, or a link one of the configured providers recognises.
    public func canHandle(_ url: URL) -> Bool {
        if url.isFileURL { return OSPlaylistFile.isSupported(url) }
        switch client.detect(url.absoluteString) {
        case .playlist, .shortLink: return true
        case .empty, .invalid: return false
        }
    }

    /// Opens the transfer screen for a link or a playlist file. Returns `false` (and shows
    /// nothing) for anything Open Share can't open.
    @discardableResult
    public func handle(_ url: URL) -> Bool {
        guard canHandle(url) else { return false }
        presentTransfer(url.isFileURL ? .file(url) : .link(url.absoluteString))
        return true
    }

    /// Finds the first playlist link in shared text (a message, a note) and opens it.
    @discardableResult
    public func handle(text: String) -> Bool {
        for url in OpenShareLinkExtractor.links(in: text) where handle(url) { return true }
        return false
    }
}

private final class OSManagerRelay: @unchecked Sendable {
    weak var manager: OpenShareManager?
}

enum OSPlaylistFile {
    static let extensions: Set<String> = ["openshare", "json", "plist", "bplist", "xml", "csv", "tsv", "txt", "m3u", "m3u8", "pls", "xspf"]
    static func isSupported(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
}

private struct OpenShareManagerKey: EnvironmentKey {
    static let defaultValue: OpenShareManager? = nil
}

public extension EnvironmentValues {
    /// The manager connected with `.openShare(_:)`, if any.
    var openShare: OpenShareManager? {
        get { self[OpenShareManagerKey.self] }
        set { self[OpenShareManagerKey.self] = newValue }
    }
}

private struct OpenShareHost: ViewModifier {
    @ObservedObject var manager: OpenShareManager
    let handlesOpenURL: Bool

    func body(content: Content) -> some View {
        content
            .environment(\.openShare, manager)
            .onAppear { manager.hostCount += 1 }
            .onDisappear { manager.hostCount -= 1 }
            .onOpenURL { url in
                guard handlesOpenURL else { return }
                manager.handle(url)
            }
            .sheet(item: $manager.presentation) { presentation in
                switch presentation.screen {
                case .hub:
                    OpenShareHubSheet(configuration: manager.configuration)
                case let .transfer(source):
                    OpenShareTransferView(configuration: manager.configuration, source: source)
                case .history:
                    NavigationStack { OpenShareHistoryView(configuration: manager.configuration).toolbar { OSDoneToolbar() } }
                case .services:
                    NavigationStack { OSServicesDirectoryView().toolbar { OSDoneToolbar() } }
                        .environment(\.osBrandAccent, manager.configuration.accent ?? OSColor.brand)
                }
            }
    }
}

struct OSDoneToolbar: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
    }
}

public extension View {
    /// Connects an `OpenShareManager` to this view hierarchy: Open Share's screens are presented
    /// from here, `\.openShare` is available below, and (by default) playlist links and files
    /// opened with the app are routed to the transfer screen.
    func openShare(_ manager: OpenShareManager, handlesOpenURL: Bool = true) -> some View {
        modifier(OpenShareHost(manager: manager, handlesOpenURL: handlesOpenURL))
    }
}

/// Open Share's official entry point. Its look is fixed so every app presents Open Share the same
/// recognisable way; the app chooses only where it goes and, optionally, which screen it opens.
public struct OpenShareButton: View {
    private let screen: OpenShareManager.Screen
    @Environment(\.openShare) private var manager
    @Environment(\.osBrandAccent) private var accent

    public init(opens screen: OpenShareManager.Screen = .hub) {
        self.screen = screen
    }

    public var body: some View {
        Button {
            manager?.present(screen)
        } label: {
            Label {
                Text("Open Share").font(.headline)
            } icon: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.headline.weight(.bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .osGlassButton(prominent: true)
        .controlSize(.large)
        .tint(manager?.configuration.accent ?? OSColor.brand)
        .disabled(manager == nil)
        .accessibilityHint("Transfer playlists from any music service with Open Share")
    }
}
#endif

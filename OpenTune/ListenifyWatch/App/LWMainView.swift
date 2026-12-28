import SwiftUI

/// Pages reachable from the main watch app. Value-based, registered once here.
enum LWPage: String, Hashable, CaseIterable, Identifiable {
    case search
    case queue
    case lyrics
    case dj
    case radio
    case downloads
    case devices
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Search"
        case .queue: return "Queue"
        case .lyrics: return "Lyrics"
        case .dj: return "DJ"
        case .radio: return "Radio"
        case .downloads: return "Downloads"
        case .devices: return "Devices"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .queue: return "list.bullet"
        case .lyrics: return "quote.bubble"
        case .dj: return "waveform"
        case .radio: return "dot.radiowaves.left.and.right"
        case .downloads: return "arrow.down.circle"
        case .devices: return "iphone"
        case .settings: return "gear"
        }
    }
}

/// The main watch experience: a native vertical page tab view with Home, Now
/// Playing, Library and a menu. One NavigationStack sits at the root so every
/// pushed page is value based.
struct LWMainView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            pagedTabs
                .navigationDestination(for: LWPage.self) { page in
                    LWPageView(page: page)
                }
        }
    }

    @ViewBuilder
    private var pagedTabs: some View {
        let tabs = TabView {
            LWHomeView()
            LWNowPlayingView()
            LWLibraryView()
            LWMenuView()
        }
        if #available(watchOS 10.0, *) {
            tabs.tabViewStyle(.verticalPage)
        } else {
            tabs.tabViewStyle(.page)
        }
    }
}

/// Builds the zero-argument feature views. Kept in one place so the root has a
/// single destination registry.
struct LWPageView: View {
    let page: LWPage

    var body: some View {
        switch page {
        case .search: LWSearchView()
        case .queue: LWQueueView()
        case .lyrics: LWLyricsView()
        case .dj: LWDJView()
        case .radio: LWRadioView()
        case .downloads: LWDownloadsView()
        case .devices: LWDevicesView()
        case .settings: LWSettingsView()
        }
    }
}

/// A short menu for the pages that do not get their own tab.
struct LWMenuView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @EnvironmentObject private var connection: LWConnectionStateStore

    var body: some View {
        List {
            Section {
                ForEach(LWPage.allCases) { page in
                    NavigationLink(value: page) {
                        Label(page.title, systemImage: page.symbol)
                    }
                }
            } header: {
                Text("More")
            }

            Section {
                HStack(spacing: 6) {
                    Image(systemName: connection.statusSymbol)
                        .foregroundStyle(app.isReachable ? .green : .secondary)
                    Text(connection.statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let device = app.deviceInfo {
                    Text(device.displayDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(app.isPaired ? "Paired with your iPhone." : "Not set up yet.")
                    .font(.footnote)
            }

            #if DEBUG
            Section {
                NavigationLink("Diagnostics") {
                    LWDiagnosticsView()
                }
            }
            #endif
        }
        .navigationTitle("Listenify")
    }
}

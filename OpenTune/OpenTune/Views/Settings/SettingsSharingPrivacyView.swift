import OpenShare
import OpenTuneCore
import SwiftUI

struct OpenShareSettingsView: View {
    @EnvironmentObject private var openShare: OpenShareCenter

    var body: some View {
        Form {
            Section {
                Button {
                    openShare.present()
                } label: {
                    Label(OpenShareEntry.title, systemImage: OpenShareEntry.symbol)
                }

                NavigationLink(value: SettingsDestination.openShareHistory) {
                    Label("Open Share History", systemImage: "clock.arrow.circlepath")
                        .badge(openShare.interruptedCount)
                }

                NavigationLink(value: SettingsDestination.openShareHub) {
                    Label("Open Share Hub", systemImage: "square.grid.2x2")
                }

                LabeledContent("Playlist services") {
                    Text("\(OpenShareServiceCatalog.services.count) by name, and any other")
                        .foregroundStyle(AppTheme.subtle)
                }
            } footer: {
                Text("Open Share rebuilds a playlist from its link — from Spotify, Apple Music, YouTube Music, Deezer, TIDAL, SoundCloud or any other music service with a share link: it reads the playlist, finds each song in Listenify's catalog and creates the playlist for you. The Hub adds batch transfers, pasted track lists, insights, duplicate finding, filters, sorting, splitting, comparing and sharing.")
            }

            Section {
                NavigationLink(value: SettingsDestination.openShareSync) {
                    Label("Open Share Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                NavigationLink(value: SettingsDestination.openShareMerge) {
                    Label("Open Share Merge", systemImage: "arrow.triangle.merge")
                }
                NavigationLink(value: SettingsDestination.openShareExport) {
                    Label("Open Share Export", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("Sync keeps transferred playlists up to date with their source. Merge combines playlists into a new one. Export saves playlist details as Open Share, JSON, CSV, XML or property list files — never audio.")
            }
        }
        .navigationTitle("Open Share")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PrivacySettingsView: View {
    @EnvironmentObject private var library: Library
    @ObservedObject private var searchHistory = SearchHistoryStore.shared

    @AppStorage(Library.recordHistoryKey) private var recordHistory = true

    @State private var confirmClearHistory = false
    @State private var confirmClearSearches = false
    @State private var confirmResetAll = false
    @State private var didResetAll = false

    var body: some View {
        Form {
            Section {
                Toggle("Record listening history", isOn: $recordHistory)
            } footer: {
                Text("Listening history powers statistics, recommendations, generated playlists and collections. It stays on this device.")
            }

            Section("Clear Data") {
                Button(role: .destructive) {
                    confirmClearHistory = true
                } label: {
                    Label("Clear listening history", systemImage: "clock.arrow.circlepath")
                }
                .disabled(library.historyCount == 0)

                Button(role: .destructive) {
                    confirmClearSearches = true
                } label: {
                    Label("Clear recent searches", systemImage: "magnifyingglass")
                }
                .disabled(library.searches.isEmpty && searchHistory.entries.isEmpty)

                Button(role: .destructive) {
                    confirmResetAll = true
                } label: {
                    Label("Reset all Listenify data", systemImage: "exclamationmark.triangle")
                }
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear listening history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) {
                library.clearHistory()
            }
        }
        .confirmationDialog("Clear recent searches?", isPresented: $confirmClearSearches, titleVisibility: .visible) {
            Button("Clear Searches", role: .destructive) {
                library.clearSearches()
                SearchKit.shared.clearHistory()
            }
        }
        .confirmationDialog("Reset all Listenify data?", isPresented: $confirmResetAll, titleVisibility: .visible) {
            Button("Reset Everything", role: .destructive) {
                resetAllData()
                didResetAll = true
            }
        } message: {
            Text("This deletes your listening history, recent searches, downloads, translation cache, Sing models and cached stems, and the playback log, and resets preferences to defaults. Your playlists, likes and saved collections are kept.")
        }
        .alert("Listenify data reset", isPresented: $didResetAll) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your listening history, searches, downloads, caches and preferences were reset. Your playlists, likes and saved collections were kept.")
        }
    }

    private func resetAllData() {
        library.cancelAllDownloads()
        library.clearHistory()
        library.clearSearches()
        SearchKit.shared.clearHistory()
        library.removeDownloads(library.downloads.map(\.song.videoId))
        for descriptor in SingModelCatalog.all {
            SingModelManager.shared.delete(descriptor)
        }
        PlaybackDiagnosticsLog.shared.clear()
        Task {
            await GlobalCacheManager.shared.clearAllDisposableCaches()
            await SingStemCache.shared.removeAll()
        }
        if let bundleId = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleId)
        }
        Haptics.notification(.warning)
    }
}

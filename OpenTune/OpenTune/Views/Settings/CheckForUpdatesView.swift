import SwiftUI

struct CheckForUpdatesView: View {
    private enum State: Equatable {
        case loading
        case result(UpdateCheckResult)
        case failed(String)
    }

    @State private var state: State = .loading
    @State private var isChecking = false
    @Environment(\.openURL) private var openURL

    private let currentVersion = AppVersionInfo.current

    var body: some View {
        Form {
            Section("Installed") {
                LabeledContent("Version") {
                    Text(currentVersion.shortVersion)
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }
                LabeledContent("Build") {
                    Text(currentVersion.buildNumber)
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }
            }

            Section("Status") {
                switch state {
                case .loading:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Checking GitHub for updates…")
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .padding(.vertical, 4)

                case let .result(.upToDate(_, latest)):
                    VStack(alignment: .leading, spacing: 6) {
                        Label("You're up to date", systemImage: "checkmark.seal.fill")
                            .font(.headline)
                            .foregroundStyle(.green)

                        if let latest {
                            Text("Latest published release is \(latest.displayTitle) (\(latest.tagName)).")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                        } else {
                            Text("No published releases were found on GitHub yet.")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .padding(.vertical, 4)

                case let .result(.updateAvailable(_, latest)):
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Update Available: \(latest.tagName)", systemImage: "arrow.down.circle.fill")
                            .font(.headline)
                            .foregroundStyle(AppTheme.accent)

                        if let date = latest.publishedDate {
                            Text("Published \(date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                        }

                        if let url = latest.webURL {
                            Button {
                                openURL(url)
                            } label: {
                                Label("View & Download on GitHub", systemImage: "arrow.up.right.square")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accent)
                            .padding(.top, 4)
                        }
                    }
                    .padding(.vertical, 4)

                case let .failed(message):
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Could not check for updates", systemImage: "exclamationmark.triangle")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .padding(.vertical, 4)
                }

                Button {
                    Task { await check(forceRefresh: true) }
                } label: {
                    HStack {
                        Label("Check Again", systemImage: "arrow.clockwise")
                        Spacer()
                        if isChecking {
                            ProgressView()
                        }
                    }
                }
                .disabled(isChecking)
            }

            if case let .result(result) = state, let release = releaseForNotes(from: result) {
                if !release.releaseNotes.isEmpty {
                    Section {
                        MarkdownView(source: release.releaseNotes)
                            .padding(.vertical, 4)
                    } header: {
                        Text("Release Notes — \(release.tagName)")
                    }
                }

                if !release.assets.isEmpty {
                    Section("Downloads") {
                        ForEach(release.assets) { asset in
                            if let url = asset.downloadURL {
                                Button {
                                    openURL(url)
                                } label: {
                                    HStack {
                                        Label(asset.name, systemImage: "doc.zipper")
                                            .lineLimit(1)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(asset.size), countStyle: .file))
                                            .font(.footnote)
                                            .foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Link(destination: GitHubReleaseService.releasesPageURL) {
                    Label("Open GitHub Releases", systemImage: "safari")
                }
            }
        }
        .navigationTitle("Check for Updates")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await check(forceRefresh: true)
        }
        .task {
            await check(forceRefresh: false)
        }
    }

    private func releaseForNotes(from result: UpdateCheckResult) -> GitHubRelease? {
        switch result {
        case let .upToDate(_, latest): return latest
        case let .updateAvailable(_, latest): return latest
        }
    }

    private func check(forceRefresh: Bool) async {
        isChecking = true
        if case .failed = state {
            state = .loading
        }
        defer { isChecking = false }

        do {
            let result = try await GitHubReleaseService.shared.checkForUpdates(
                current: currentVersion,
                forceRefresh: forceRefresh
            )
            state = .result(result)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

import AdKit
import OpenTuneCore
import SwiftUI
import UIKit

struct AboutSettingsView: View {
    private enum ReleasesState: Equatable {
        case loading
        case loaded([GitHubRelease])
        case failed(String)
    }

    @State private var appearance = AppearanceStore.shared
    @State private var releasesState: ReleasesState = .loading
    @State private var showOlderReleases = false
    @State private var showFeatureFlags = false

    private let versionInfo = AppVersionInfo.current

    var body: some View {
        Form {
            headerSection

            Section("Updates & Feedback") {
                NavigationLink(value: SettingsDestination.checkForUpdates) {
                    Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                }

                NavigationLink(value: SettingsDestination.feedback) {
                    Label("Send Feedback", systemImage: "envelope")
                }

                NavigationLink(value: SettingsDestination.diagnostics) {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
            }

            releaseNotesSection

            Section {
                NavigationLink(value: SettingsDestination.licenses) {
                    Label("Open-Source Licenses & Acknowledgments", systemImage: "doc.plaintext")
                }

                NavigationLink(value: SettingsDestination.providerPrivacy) {
                    Label("Provider Privacy", systemImage: "hand.raised")
                }

                Link(destination: GitHubReleaseService.releasesPageURL) {
                    Label("GitHub Repository & Releases", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            } header: {
                Text("Legal & Privacy")
            } footer: {
                Text("Powered by YouTube Music InnerTube & LRCLIB synced lyrics.")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await loadReleases(forceRefresh: true)
        }
        .task {
            await loadReleases(forceRefresh: false)
        }
        .sheet(isPresented: $showFeatureFlags) {
            NavigationStack {
                FFViewController()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Done") { showFeatureFlags = false }
                        }
                    }
            }
        }
    }

    private var headerSection: some View {
        Section {
            HStack(spacing: 16) {
                Group {
                    if FeatureFlags.isEnabled(FeatureFlags.featureFlagInspector) {
                        Button {
                            showFeatureFlags = true
                        } label: {
                            SelectedAppIconView(selectedAppIcon: appearance.selectedAppIcon)
                        }
                        .buttonStyle(.plain)
                    } else {
                        SelectedAppIconView(selectedAppIcon: appearance.selectedAppIcon)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(Branding.appName)
                        .font(.title2.weight(.bold))

                    Text(Branding.tagline)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.subtle)

                    Text("Version \(versionInfo.shortVersion) (Build \(versionInfo.buildNumber))")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)

            LabeledContent("Version") {
                Text(versionInfo.shortVersion)
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
            }

            LabeledContent("Build") {
                Text(versionInfo.buildNumber)
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private var releaseNotesSection: some View {
        Section {
            switch releasesState {
            case .loading:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Loading release notes…")
                        .foregroundStyle(AppTheme.subtle)
                }
                .padding(.vertical, 4)

            case let .loaded(releases):
                if let latest = releases.first {
                    releaseRow(for: latest)

                    if releases.count > 1 {
                        DisclosureGroup(
                            isExpanded: $showOlderReleases,
                            content: {
                                ForEach(releases.dropFirst().prefix(5)) { release in
                                    releaseRow(for: release)
                                }
                            },
                            label: {
                                Label("Previous Releases", systemImage: "clock.arrow.circlepath")
                                    .font(.subheadline.weight(.medium))
                            }
                        )
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No releases published yet")
                            .font(.subheadline.weight(.medium))
                        Text("Release notes will appear here once a release is published on GitHub.")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .padding(.vertical, 4)
                }

            case let .failed(message):
                VStack(alignment: .leading, spacing: 8) {
                    Label("Couldn't load release notes", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                    Button("Try Again") {
                        Task { await loadReleases(forceRefresh: true) }
                    }
                    .font(.footnote.weight(.semibold))
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Release Notes")
        }
    }

    @ViewBuilder
    private func releaseRow(for release: GitHubRelease) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(release.displayTitle)
                    .font(.headline)

                if release.prerelease {
                    Text("Pre-release")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.accent.opacity(0.16), in: Capsule())
                        .foregroundStyle(AppTheme.accent)
                }

                Spacer()

                if let date = release.publishedDate {
                    Text(date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            if release.releaseNotes.isEmpty {
                Text("No release notes provided.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                MarkdownView(source: release.releaseNotes)
            }
        }
        .padding(.vertical, 4)
    }

    private func loadReleases(forceRefresh: Bool) async {
        if case .failed = releasesState {
            releasesState = .loading
        }
        do {
            let releases = try await GitHubReleaseService.shared.fetchReleases(forceRefresh: forceRefresh)
            releasesState = .loaded(releases)
        } catch {
            releasesState = .failed(error.localizedDescription)
        }
    }
}

private struct SelectedAppIconView: View {
    let selectedAppIcon: AppearanceStore.AppIconOption

    private var iconImage: UIImage? {
        let active = AppearanceStore.AppIconOption.option(forAlternateIconName: UIApplication.shared.alternateIconName) ?? selectedAppIcon
        if let preview = UIImage(named: active.previewAssetName) { return preview }
        let activeName = UIApplication.shared.alternateIconName ?? selectedAppIcon.assetName

        if let activeName, let image = Self.loadIcon(named: activeName) {
            return image
        }
        return Self.loadPrimaryIcon()
    }

    var body: some View {
        Group {
            if let iconImage {
                Image(uiImage: iconImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [AppTheme.accent, AppTheme.accent.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.title.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 68, height: 68)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }

    private static func loadIcon(named name: String) -> UIImage? {
        if let image = UIImage(named: name) {
            return image
        }
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let alternates = icons["CFBundleAlternateIcons"] as? [String: Any],
           let entry = alternates[name] as? [String: Any],
           let files = entry["CFBundleIconFiles"] as? [String] {
            for file in files.reversed() {
                if let image = UIImage(named: file) {
                    return image
                }
            }
        }
        return nil
    }

    private static func loadPrimaryIcon() -> UIImage? {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] {
            for file in files.reversed() {
                if let image = UIImage(named: file) {
                    return image
                }
            }
        }
        for candidate in ["AppIcon60x60", "AppIcon", "AppIcon-1024"] {
            if let image = UIImage(named: candidate) {
                return image
            }
        }
        return nil
    }
}

struct OpenSourceLicensesView: View {
    var body: some View {
        List {
            Section("Listenify") {
                Text("Listenify for iOS — built with Swift, SwiftUI and AVFoundation on the Listenify core framework.")
            }
            Section("LRCLIB") {
                Text("Synchronized and plain lyrics provided by LRCLIB (lrclib.net), a community lyrics database. Lyrics remain the property of their respective rights holders and are shown for personal use only.")
            }
            Section("Apple frameworks") {
                Text("SwiftUI, AVFoundation, MediaPlayer, WidgetKit, ActivityKit, App Intents, Core Spotlight, Swift Charts and the Translation framework.")
            }
            Section("Third-party code") {
                Text("Listenify uses the Google Mobile Ads SDK and Google's User Messaging Platform on iOS for the optional AdKit advertising framework. Advertising is off by default. The Listenify core framework is written from scratch for this project. Vocal-separation models are downloaded separately and listed below.")
            }
            Section("Vocal separation models") {
                Text(SingModelCatalog.attributionText)
            }
        }
        .font(.footnote)
        .foregroundStyle(AppTheme.subtle)
        .navigationTitle("Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ProviderPrivacyView: View {
    @State private var privacyOptionsRequired = false
    @State private var presentingPrivacyOptions = false

    var body: some View {
        List {
            Section("YouTube Music") {
                Text("Search, browsing, radio and streaming requests go directly from this device to YouTube Music's servers through unofficial web endpoints. They include your search terms, the tracks you open, your language and region, and a visitor identifier YouTube issues. Listenify does not sign you in and sends no account data. These endpoints can change or stop working without notice; YouTube's own terms and privacy policy apply to these requests.")
            }
            Section("LRCLIB") {
                Text("To find lyrics, the title, artist and duration of the playing track are sent to lrclib.net. Reporting incorrect lyrics lets you pick another LRCLIB version, fix the timing, or open lrclib.net to correct them there; Listenify itself sends no report.")
            }
            Section("On this device") {
                Text("Your library, playlists, listening history, statistics, equalizer presets and settings are stored only in Listenify's app container on this device. Recommendations, generated playlists and listening statistics are computed on-device. Listenify's advertising framework (AdKit) is disabled by default and shows advertisements only when remote configuration, consent, licensing eligibility and provider readiness are verified. Advertisement analytics are separate from music analytics and never include your listening history, personal playlists or account information. Apple Music content and access are never monetized with advertisements. Translation and on-device intelligence features use Apple frameworks that run locally where the system supports it.")
            }
            Section("Google Mobile Ads") {
                Text("When advertising is enabled on iOS, AdKit can use the Google Mobile Ads SDK and Google's User Messaging Platform for consent. Google may collect device and advertising identifiers, IP address and approximate location, ad interactions, and diagnostic data to deliver and measure ads. Listenify requests non-personalized ads, does not send your listening history, playlists, or account information to Google, and never monetizes Apple Music. Tracking permission is never requested automatically, and personalized ads are off by default.")
                if privacyOptionsRequired {
                    Button("Manage Ad Privacy Options") {
                        Task { @MainActor in
                            presentingPrivacyOptions = true
                            _ = await AKAdManager.shared.presentPrivacyOptionsForm(from: nil)
                            presentingPrivacyOptions = false
                        }
                    }
                    .disabled(presentingPrivacyOptions)
                } else {
                    Text("Google does not currently require a privacy options form in your region. You can change tracking permission at any time in iOS Settings > Privacy & Security > Tracking.")
                }
                Text("To change or withdraw consent, use Manage Ad Privacy Options when available, change tracking permission in iOS Settings, or turn advertising off in Listenify's remote configuration. Consent choices apply to Google ads only and do not affect music playback.")
            }
        }
        .font(.footnote)
        .foregroundStyle(AppTheme.subtle)
        .navigationTitle("Provider privacy")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            privacyOptionsRequired = await AKAdManager.shared.isPrivacyOptionsFormRequired()
        }
    }
}

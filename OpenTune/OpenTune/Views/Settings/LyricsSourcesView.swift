import OpenTuneCore
import SwiftUI

struct LyricsSourcesView: View {
    @Environment(\.openURL) private var openURL

    @State private var enabled: [LyricsSource] = LyricsSourceSettings.enabledSources
    @State private var keys: [LyricsSource: String] = [:]
    @State private var baseURLs: [LyricsSource: String] = [:]
    @State private var requestingKey = false
    @State private var requestStatus: String?

    private func isEnabled(_ source: LyricsSource) -> Binding<Bool> {
        Binding(
            get: { enabled.contains(source) },
            set: { on in
                LyricsSourceSettings.setEnabled(on, for: source)
                enabled = LyricsSourceSettings.enabledSources
            }
        )
    }

    private func keyBinding(_ source: LyricsSource) -> Binding<String> {
        Binding(
            get: { keys[source] ?? "" },
            set: { value in
                keys[source] = value
                LyricsSourceKeychain.setAPIKey(value.isEmpty ? nil : value, for: source)
            }
        )
    }

    private func urlBinding(_ source: LyricsSource) -> Binding<String> {
        Binding(
            get: { baseURLs[source] ?? LyricsSourceSettings.baseURL(for: source) },
            set: { value in
                baseURLs[source] = value
                LyricsSourceSettings.setBaseURL(value, for: source)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                ForEach(LyricsSource.allCases) { source in
                    Toggle(isOn: isEnabled(source)) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(source.displayName)
                                if source.requiresAPIKey {
                                    Text("API KEY")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(AppTheme.subtle)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(AppTheme.elevatedSurface, in: Capsule())
                                }
                            }
                            Text(source.summary)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .accessibilityIdentifier("lyrics-source-\(source.rawValue)")
                }
            } header: {
                Text("Sources")
            } footer: {
                Text("Listenify tries each enabled source top to bottom and uses the first one that has lyrics. Sources that need a key stay off until a key is saved.")
            }

            ForEach(LyricsSource.allCases.filter { $0.requiresAPIKey && enabled.contains($0) }) { source in
                Section {
                    SecureField("API key", text: keyBinding(source))
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("lyrics-key-\(source.rawValue)")

                    TextField("API URL", text: urlBinding(source))
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("lyrics-url-\(source.rawValue)")

                    if source.supportsKeyRequest {
                        Button {
                            requestKey()
                        } label: {
                            if requestingKey {
                                Label("Requesting key…", systemImage: "hourglass")
                            } else {
                                Label("Request Key", systemImage: "key.badge.clock")
                            }
                        }
                        .disabled(requestingKey)
                        .accessibilityIdentifier("lyrics-request-key")
                        if let requestStatus {
                            Text(requestStatus)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }

                    if let url = source.websiteURL {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Get a key from \(source.displayName)", systemImage: "arrow.up.forward.app")
                        }
                    }
                } header: {
                    Text("\(source.displayName) access")
                } footer: {
                    if source == .musixmatch {
                        Text("Request Key asks Musixmatch for a token automatically. If it can't get one, paste a key yourself. Keys are stored in the Keychain.")
                    } else {
                        Text("Keys are stored in the Keychain.")
                    }
                }
            }
        }
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            for source in LyricsSource.allCases where source.requiresAPIKey {
                keys[source] = LyricsSourceKeychain.apiKey(for: source) ?? ""
                baseURLs[source] = LyricsSourceSettings.baseURL(for: source)
            }
        }
    }

    private func requestKey() {
        guard !requestingKey else { return }
        requestingKey = true
        requestStatus = nil
        Task {
            do {
                let token = try await MusixmatchTokenService.requestToken()
                LyricsSourceKeychain.setAPIKey(token, for: .musixmatch)
                keys[.musixmatch] = token
                requestStatus = "Key saved to the Keychain."
            } catch {
                requestStatus = error.localizedDescription
            }
            requestingKey = false
        }
    }
}

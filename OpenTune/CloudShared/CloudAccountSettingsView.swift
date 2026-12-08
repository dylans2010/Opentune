import OpenTunesCloudKit
import SwiftUI

public struct CloudAccountSettingsView: View {
    @ObservedObject private var services: CloudAccountServices

    public init(services: CloudAccountServices) {
        self.services = services
    }

    public var body: some View {
        Group {
            switch services.status {
            case .ready:
                if let model = services.cloudSyncModel {
                    CloudSyncSettingsView(model: model)
                } else {
                    ProgressView("Preparing account sync…")
                }
            case .connecting:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting your Listenify account…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signedOut:
                ContentUnavailableView {
                    Label("Account Sync", systemImage: "icloud")
                } description: {
                    Text("Sign in with your Listenify account to sync playlists, settings and music intelligence across your devices.")
                }
            case .failed(let message):
                List {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    } footer: {
                        Text("Your local library is unchanged. Pending changes stay saved on this device and are retried after reconnecting.")
                    }
                    Section {
                        Button("Try Again") {
                            Task { await services.retry() }
                        }
                    }
                }
                .navigationTitle("Cloud Sync")
            }
        }
    }
}

public struct ManageDevicesDestinationView: View {
    @ObservedObject private var services: CloudAccountServices

    public init(services: CloudAccountServices) {
        self.services = services
    }

    public var body: some View {
        Group {
            if let model = services.manageDevicesModel {
                ManageDevicesView(model: model)
            } else {
                ContentUnavailableView {
                    Label("Devices", systemImage: "laptopcomputer.and.iphone")
                } description: {
                    Text("Sign in with your Listenify account to see and manage your signed-in devices.")
                }
            }
        }
    }
}

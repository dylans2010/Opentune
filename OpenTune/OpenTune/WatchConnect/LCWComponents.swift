import SwiftUI
import UIKit

// MARK: - Shared small views for the Apple Watch setup screens

struct LCWStepHeader: View {
    let step: Int
    let total: Int
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: AppSpacing.xs) {
            if total > 0 {
                Text("Step \(step) of \(total)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                    .textCase(.uppercase)
            }
            Text(title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.sm)
    }
}

struct LCWInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(AppTheme.subtle)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

enum LCWFormatters {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "Never" }
        return date.formatted(.relative(presentation: .named))
    }
}

struct LCWStatusBadge: View {
    let text: String
    let isPositive: Bool

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background((isPositive ? AppTheme.accent : AppTheme.card).opacity(isPositive ? 0.18 : 1), in: Capsule())
            .foregroundStyle(isPositive ? AppTheme.textAccent : AppTheme.subtle)
    }
}

// MARK: - Apple Watch section on the Listenify Connect screen

struct LCWAppleWatchSection: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var cloud: CloudAccountServices
    @State private var integration = LCWIntegrationCenter.shared
    @State private var showSetup = false
    @State private var showManagement = false
    @State private var showDiagnostics = false

    var body: some View {
        Section {
            if let watch = integration.registry.watch {
                watchCard(watch)
            } else {
                pairButton
            }
            #if DEBUG
            if integration.isWatchFeatureEnabled {
                Button("Watch Diagnostics") { showDiagnostics = true }
                    .font(.footnote)
            }
            #endif
        } header: {
            Text("Apple Watch")
        } footer: {
            Text(integration.isWatchFeatureEnabled
                 ? "Listenify pairs with the Apple Watch app you already have installed through Apple's Watch app. Apple Watch needs watchOS 9 or later."
                 : "Apple Watch support is turned off in Feature Flags (Device Sync).")
        }
        .task {
            integration.start()
            integration.coordinator.setAccountID(cloud.currentAccountID?.description)
            integration.coordinator.refreshConnection()
        }
        .fullScreenCover(isPresented: $showSetup) {
            LCWPairingSetupView(accountID: cloud.currentAccountID?.description)
                .environmentObject(library)
        }
        .sheet(isPresented: $showManagement) {
            NavigationStack {
                LCWDeviceManagementView(accountID: cloud.currentAccountID?.description)
            }
            .environmentObject(library)
        }
        #if DEBUG
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack { LCWDiagnosticsView() }
        }
        #endif
    }

    private var pairButton: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: "applewatch")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listenify on Apple Watch")
                        .font(.body.weight(.semibold))
                    Text("Take your music with you, right from your wrist.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            Button {
                showSetup = true
            } label: {
                Label("Pair Apple Watch", systemImage: "applewatch")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!integration.isWatchFeatureEnabled)
        }
        .padding(.vertical, AppSpacing.xxs)
    }

    private func watchCard(_ watch: LCWRegisteredWatch) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: "applewatch")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(watch.device.deviceName)
                        .font(.body.weight(.semibold))
                    Text("watchOS \(watch.device.systemVersion) · Listenify \(watch.device.appVersion)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                LCWStatusBadge(text: integration.summaryLine, isPositive: watch.pairingState == .paired || watch.pairingState == .syncing)
            }

            VStack(spacing: 4) {
                LCWInfoRow(title: "Pairing", value: watch.pairingState.title)
                LCWInfoRow(title: "Connection", value: integration.connectivity.isReachable ? "Reachable" : "Not reachable")
                LCWInfoRow(title: "Last sync", value: LCWFormatters.relative(watch.lastSyncAt))
                LCWInfoRow(title: "Music", value: watch.musicSyncStatus)
                LCWInfoRow(title: "Playback", value: watch.playbackMode.title)
                LCWInfoRow(title: "Watch storage used", value: watch.storage.map { LCWFormatters.bytes($0.listenifyBytes) } ?? "Not reported yet")
            }

            if watch.pairingState == .disconnected {
                Text("The Apple Watch is not reachable right now. It stays paired and returns when it reconnects.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }

            HStack(spacing: AppSpacing.xs) {
                Button("Manage Apple Watch") { showManagement = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Sync Music") {
                    Task {
                        let input = await LCWAppleWatchInputBuilder.make(library: library, coordinator: integration.coordinator)
                        integration.coordinator.syncNow(input: input)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(watch.pendingItemCount > 0 && watch.pairingState == .syncing)
            }

            HStack(spacing: AppSpacing.xs) {
                Button("Open Device Settings") { openDeviceSettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Set Up Again") {
                    integration.coordinator.setUpAgain()
                    showSetup = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Remove Apple Watch", role: .destructive) {
                    integration.coordinator.removeWatch()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, AppSpacing.xxs)
    }

    private func openDeviceSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

}

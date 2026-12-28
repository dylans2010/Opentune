import SwiftUI
import UIKit

// MARK: - Setup stages

/// The four visible phases of Apple Watch setup. The coordinator has more
/// internal states than this; the progress bar shows the phase, not the state.
enum LCWSetupStage: Int, CaseIterable, Identifiable {
    case connect = 1
    case confirm
    case personalize
    case sync

    static var total: Int { allCases.count }
    var id: Int { rawValue }

    var label: String {
        switch self {
        case .connect: return "Connect"
        case .confirm: return "Confirm"
        case .personalize: return "Personalize"
        case .sync: return "Sync"
        }
    }

    static func from(step: Int) -> LCWSetupStage {
        switch step {
        case ..<3: return .connect
        case 3...5: return .confirm
        case 6...9: return .personalize
        default: return .sync
        }
    }
}

// MARK: - Page scaffold

/// Common look for every setup screen: soft accent backdrop, roomy scroll
/// content and one pinned action area at the bottom.
struct LCWSetupPage<Content: View, Footer: View>: View {
    let stage: LCWSetupStage
    let title: String
    let subtitle: String
    private let content: Content
    private let footer: Footer

    init(
        stage: LCWSetupStage,
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.stage = stage
        self.title = title
        self.subtitle = subtitle
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        ZStack {
            LCWSetupBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    LCWStepHeader(stage: stage, title: title, subtitle: subtitle)
                    content
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.xl)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: AppSpacing.xs) {
                    footer
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xs)
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(AppTheme.subtle.opacity(0.12))
                        .frame(height: 0.5)
                }
            }
        }
    }
}

struct LCWSetupBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            AppTheme.background
            RadialGradient(
                colors: [AppTheme.accent.opacity(colorScheme == .dark ? 0.26 : 0.16), .clear],
                center: .top,
                startRadius: 10,
                endRadius: 460
            )
            RadialGradient(
                colors: [Color.indigo.opacity(colorScheme == .dark ? 0.16 : 0.08), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }
}

struct LCWStepHeader: View {
    let stage: LCWSetupStage
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: 6) {
                ForEach(LCWSetupStage.allCases) { item in
                    Capsule(style: .continuous)
                        .fill(item.rawValue <= stage.rawValue ? AppTheme.accent : AppTheme.subtle.opacity(0.22))
                        .frame(height: 4)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: stage)

            HStack(spacing: 6) {
                Text(stage.label)
                    .foregroundStyle(AppTheme.textAccent)
                Text("Step \(stage.rawValue) of \(LCWSetupStage.total)")
                    .foregroundStyle(AppTheme.subtle)
            }
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Surfaces and art

private struct LCWCardModifier: ViewModifier {
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.card.opacity(0.85),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(AppTheme.primaryText.opacity(0.06), lineWidth: 1)
            }
    }
}

extension View {
    func lcwCard(padding: CGFloat = AppSpacing.md) -> some View {
        modifier(LCWCardModifier(padding: padding))
    }

    func lcwInnerSurface(padding: CGFloat = AppSpacing.sm) -> some View {
        self
            .padding(padding)
            .background(
                AppTheme.elevatedSurface.opacity(0.7),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
    }
}

/// Small square badge for a symbol, used in list rows and hero headers.
struct LCWIconTile: View {
    let symbol: String
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [AppTheme.accent.opacity(0.34), AppTheme.accent.opacity(0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

/// Round symbol on a soft glow. Stands in for artwork on the setup screens.
struct LCWGlowSymbol: View {
    let symbol: String
    var secondarySymbol: String?
    var size: CGFloat = 84

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [AppTheme.accent.opacity(0.32), AppTheme.accent.opacity(0.02)],
                        center: .center,
                        startRadius: 4,
                        endRadius: size
                    )
                )
                .frame(width: size * 1.7, height: size * 1.7)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [AppTheme.accent.opacity(0.30), AppTheme.accent.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.40, weight: .regular))
                        .foregroundStyle(AppTheme.textAccent)
                }
                .overlay {
                    Circle().strokeBorder(AppTheme.accent.opacity(0.24), lineWidth: 1)
                }

            if let secondarySymbol {
                Image(systemName: secondarySymbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(9)
                    .background(AppTheme.card, in: Circle())
                    .overlay { Circle().strokeBorder(AppTheme.accent.opacity(0.20), lineWidth: 1) }
                    .offset(x: size * 0.42, y: size * 0.34)
            }
        }
        .frame(height: size * 1.15)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// Compact two-part row with a symbol, a title and one line of detail.
struct LCWFeatureRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 26, height: 26)
                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm)
    }
}

// MARK: - Buttons

struct LCWProminentButtonStyle: ButtonStyle {
    var tint: Color = AppTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                LinearGradient(
                    colors: [tint, tint.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: Capsule(style: .continuous)
            )
            .overlay {
                Capsule(style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1)
            }
            .shadow(color: tint.opacity(0.30), radius: 12, y: 6)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

struct LCWQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppTheme.subtle)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Round, low-emphasis button for one symbol action next to a primary button.
struct LCWIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(AppTheme.textAccent)
            .frame(width: 52, height: 52)
            .background(AppTheme.accent.opacity(0.14), in: Circle())
            .overlay { Circle().strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Small views

struct LCWInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(AppTheme.subtle)
            Spacer(minLength: AppSpacing.sm)
            Text(value)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(AppTheme.primaryText)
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
        HStack(spacing: 5) {
            Circle()
                .fill(isPositive ? AppTheme.accent : AppTheme.subtle)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background((isPositive ? AppTheme.accent : AppTheme.subtle).opacity(0.14), in: Capsule())
        .foregroundStyle(isPositive ? AppTheme.textAccent : AppTheme.subtle)
    }
}

// MARK: - Apple Watch section on the Listenify Connect screen

struct LCWAppleWatchSection: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var cloud: CloudAccountServices
    @State private var integration = LCWIntegrationCenter.shared
    @State private var isSyncing = false
    @State private var showSetup = false
    @State private var showManagement = false
    @State private var showDiagnostics = false
    @State private var confirmRemoval = false

    var body: some View {
        Section {
            if let watch = integration.registry.watch {
                connectedCard(watch)
            } else {
                setupCard
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            Text(integration.isWatchFeatureEnabled
                 ? "Listenify uses the watch app from Apple's Watch app. Apple Watch needs watchOS 9 or later."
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
        .confirmationDialog("Revoke Watch Access?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Revoke Watch Access", role: .destructive) {
                integration.coordinator.revokeWatchAccess()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cuts the watch off and removes its synced music. To connect it again you must generate a new pairing code and type it on the watch. Apple's own watch pairing is not changed.")
        }
    }

    // MARK: Not set up

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                LCWIconTile(symbol: "applewatch", size: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Listenify on Apple Watch")
                        .font(.headline)
                    Text("Generate a code and type it in Listenify on your watch. Your music then syncs over Wi-Fi.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                #if DEBUG
                overflowMenu
                #endif
            }

            Button {
                showSetup = true
            } label: {
                Label("Generate Pairing Code", systemImage: "number.square.fill")
            }
            .buttonStyle(LCWProminentButtonStyle())
            .disabled(!integration.isWatchFeatureEnabled)

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text("Takes about a minute. Keep the watch near this iPhone.")
            }
            .font(.caption2)
            .foregroundStyle(AppTheme.subtle)
        }
        .padding(.vertical, AppSpacing.xxs)
    }

    // MARK: Paired

    private func connectedCard(_ watch: LCWRegisteredWatch) -> some View {
        let isPositive = watch.pairingState == .paired || watch.pairingState == .syncing

        return VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                LCWIconTile(symbol: "applewatch", size: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text(watch.device.deviceName)
                        .font(.headline)
                    Text("watchOS \(watch.device.systemVersion) · Listenify \(watch.device.appVersion)")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                LCWStatusBadge(text: integration.summaryLine, isPositive: isPositive)
            }

            VStack(spacing: AppSpacing.xs) {
                LCWInfoRow(title: "Last sync", value: LCWFormatters.relative(watch.lastSyncAt))
                rowDivider
                LCWInfoRow(title: "Music", value: watch.musicSyncStatus)
                rowDivider
                LCWInfoRow(title: "Playback", value: watch.playbackMode.title)
                rowDivider
                LCWInfoRow(title: "Watch storage", value: watch.storage.map { LCWFormatters.bytes($0.listenifyBytes) } ?? "Not reported yet")
            }
            .lcwInnerSurface()

            if watch.pairingState == .disconnected {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "wifi.slash")
                    Text("Not reachable right now. The watch stays paired and returns when it reconnects.")
                }
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
            }

            HStack(spacing: AppSpacing.xs) {
                Button {
                    showManagement = true
                } label: {
                    Label("Manage Watch", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(LCWProminentButtonStyle())

                Button {
                    syncNow()
                } label: {
                    if isSyncing {
                        ProgressView().tint(AppTheme.textAccent)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(LCWIconButtonStyle())
                .disabled(isSyncing)
                .accessibilityLabel("Sync Music")

                menu
            }
        }
        .padding(.vertical, AppSpacing.xxs)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(AppTheme.subtle.opacity(0.14))
            .frame(height: 0.5)
    }

    @ViewBuilder private var menu: some View {
        Menu {
            Button {
                openDeviceSettings()
            } label: {
                Label("Open Device Settings", systemImage: "gearshape")
            }

            Button {
                integration.coordinator.setUpAgain()
                showSetup = true
            } label: {
                Label("Set Up Again", systemImage: "arrow.clockwise")
            }

            Button {
                Task {
                    let input = await LCWAppleWatchInputBuilder.make(library: library, coordinator: integration.coordinator)
                    integration.coordinator.syncNow(input: input)
                }
            } label: {
                Label("Sync Music", systemImage: "arrow.triangle.2.circlepath")
            }

            Button(role: .destructive) {
                confirmRemoval = true
            } label: {
                Label("Revoke Watch Access", systemImage: "applewatch.slash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.subtle)
                .frame(width: 36, height: 36)
                .background(AppTheme.subtle.opacity(0.12), in: Circle())
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .accessibilityLabel("More Apple Watch actions")
    }

    #if DEBUG
    private var overflowMenu: some View {
        Menu {
            Button {
                showDiagnostics = true
            } label: {
                Label("Watch Diagnostics", systemImage: "waveform.path.ecg")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.subtle)
                .frame(width: 32, height: 32)
                .background(AppTheme.subtle.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Apple Watch options")
    }
    #endif

    private func syncNow() {
        guard !isSyncing else { return }
        isSyncing = true
        Task {
            let input = await LCWAppleWatchInputBuilder.make(library: library, coordinator: integration.coordinator)
            integration.coordinator.syncNow(input: input)
            isSyncing = false
        }
    }

    private func openDeviceSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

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

    private var isWorking: Bool {
        text.localizedCaseInsensitiveContains("transfer") ||
        text.localizedCaseInsensitiveContains("prepar") ||
        text.localizedCaseInsensitiveContains("sync") ||
        text.localizedCaseInsensitiveContains("queued") ||
        text.localizedCaseInsensitiveContains("applying") ||
        text.localizedCaseInsensitiveContains("waiting") ||
        text.localizedCaseInsensitiveContains("recover")
    }

    private var symbol: String {
        if isPositive { return "checkmark.circle.fill" }
        if isWorking { return "arrow.triangle.2.circlepath" }
        return "exclamationmark.circle.fill"
    }

    private var tint: Color {
        if isPositive { return Color(red: 0.18, green: 0.78, blue: 0.45) }
        if isWorking { return Color(red: 0.98, green: 0.62, blue: 0.20) }
        return Color(red: 0.95, green: 0.36, blue: 0.38)
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .symbolEffect(.pulse, options: .repeating, isActive: isWorking && !isPositive)
            Text(text)
                .font(.system(.caption2, design: .rounded).weight(.bold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(.white)
        .background(
            LinearGradient(
                colors: [tint, tint.opacity(0.78)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
        )
        .shadow(color: tint.opacity(0.28), radius: 5, y: 2)
    }
}

extension Notification.Name {
    static let wseOpenManageWatch = Notification.Name("wse.openManageWatch")
}

// MARK: - Apple Watch section on the Devices screen

struct LCWAppleWatchSection: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var cloud: CloudAccountServices
    @State private var engine = WSEEngineCoordinator.shared
    @State private var showSetup = false
    @State private var showManagement = false

    var body: some View {
        Section {
            if engine.isPaired, let watch = engine.pairedWatch {
                connectedCard(watch)
            } else {
                setupCard
            }
            if FeatureFlags.isEnabled(FeatureFlags.createWatchFace) {
                NavigationLink(value: SettingsDestination.watchFace) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Create Watch Face")
                            Text("Make your Apple Watch yours with music-inspired watch faces.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "applewatch")
                    }
                }
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            Text(integrationEnabled
                 ? "Songs, playlists, favourites, artwork and downloaded audio stay in sync while paired."
                 : "Apple Watch support is turned off in Feature Flags (Device Sync).")
        }
        .task {
            engine.setAccountID(cloud.currentAccountID?.description)
            engine.start(library: library)
            engine.session.refreshState()
            engine.refreshHealthReport()
        }
        .onReceive(NotificationCenter.default.publisher(for: .wseOpenManageWatch)) { _ in
            if engine.isPaired { showManagement = true }
        }
        .fullScreenCover(isPresented: $showSetup) {
            LCWPairingSetupView(accountID: cloud.currentAccountID?.description)
                .environmentObject(library)
        }
        .navigationDestination(isPresented: $showManagement) {
            LWManageSettingsView(accountID: cloud.currentAccountID?.description)
                .environmentObject(library)
        }
    }

    private var integrationEnabled: Bool {
        FeatureFlags.isEnabled(FeatureFlags.deviceSync)
    }

    // MARK: Not paired

    private var automaticSyncEnabled: Bool {
        engine.state.preferences.automatic.automaticEnabled
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                LCWIconTile(symbol: "applewatch", size: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Listenify on Apple Watch")
                        .font(.headline)
                    if integrationEnabled && automaticSyncEnabled {
                        Text("Keep your Apple Watch near and open Listenify. It connects and syncs by itself, with no code.")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.subtle)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Generate a code and type it in Listenify on your watch. Your music then syncs over Wi-Fi.")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.subtle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }

            if integrationEnabled && automaticSyncEnabled {
                HStack(spacing: AppSpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AppTheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Syncing to Apple Watch…")
                            .font(.subheadline.weight(.semibold))
                        Text("Automatic Watch Sync is on and checks again every 12 hours.")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(AppSpacing.sm)
                .background(
                    LinearGradient(
                        colors: [AppTheme.accent.opacity(0.16), AppTheme.accent.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AppTheme.accent.opacity(0.18), lineWidth: 0.8)
                )
            } else {
                Button {
                    showSetup = true
                } label: {
                    Label("Pair Apple Watch", systemImage: "number.square.fill")
                }
                .buttonStyle(LCWProminentButtonStyle())
                .disabled(!integrationEnabled)

                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                    Text("The code is single use and expires in five minutes.")
                }
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
            }
        }
        .padding(.vertical, AppSpacing.xxs)
        .onAppear { engine.syncToAvailableWatches() }
    }

    // MARK: Paired

    private func connectedCard(_ watch: WSEDeviceIdentity) -> some View {
        let positive = engine.syncState == .synchronized || engine.syncState == .paired
        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Button {
                showManagement = true
            } label: {
                HStack(alignment: .center, spacing: AppSpacing.sm) {
                    LCWWatchDeviceImageView(
                        modelIdentifier: watch.modelIdentifier,
                        deviceName: watch.deviceName,
                        height: 70
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text(watch.deviceName)
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                        LCWStatusBadge(text: engine.syncState.title, isPositive: positive)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Manage Watch")
            .accessibilityHint("Opens watch settings")

            if engine.syncState.isWorking {
                VStack(alignment: .leading, spacing: 4) {
                    if let fraction = engine.transferFraction, fraction > 0, fraction < 1 {
                        ProgressView(value: fraction)
                            .tint(AppTheme.accent)
                    } else {
                        ProgressView()
                            .tint(AppTheme.accent)
                    }
                    Text("Syncing with your Apple Watch…")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            if let message = engine.lastError ?? engine.state.syncStatus.lastError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(message)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, AppSpacing.xxs)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(AppTheme.subtle.opacity(0.14))
            .frame(height: 0.5)
    }
}

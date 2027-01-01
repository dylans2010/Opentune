import SwiftUI

struct ManagementRootView: View {
    @Environment(AdminAuthManager.self) private var auth

    var body: some View {
        Group {
            if auth.isAuthenticated {
                ManagementShellView()
            } else {
                LoginView()
            }
        }
        .task { await auth.restoreIfNeeded() }
    }
}

struct ManagementShellView: View {
    @Environment(AdminAuthManager.self) private var auth
    @Environment(ManagementModel.self) private var model

    var body: some View {
        @Bindable var bindable = model
        NavigationSplitView {
            List(selection: $bindable.selectedSection) {
                Section("General") {
                    row(.overview)
                    row(.featureFlags)
                    row(.watchFaceTemplates)
                }
                Section("Protection") {
                    row(.deviceLimits)
                    row(.credentials)
                    row(.idempotency)
                    row(.devices)
                    row(.fulfillments)
                    row(.replacementChallenges)
                }
                Section("Operations") {
                    row(.securityEvents)
                    row(.restrictions)
                    row(.playbackSessions)
                    row(.jobs)
                    row(.atomicRPCs)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 290)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.fill")
                        Text(auth.session?.user.email ?? "Administrator")
                            .lineLimit(1)
                    }
                    .font(.caption)
                    if let role = model.actorRole {
                        AdminPill(text: role.uppercased(), color: role == "owner" ? .purple : .accentColor)
                    }
                    Button(role: .destructive) {
                        auth.signOut()
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .controlSize(.small)
                }
                .padding(14)
            }
        } detail: {
            detail(for: model.selectedSection)
                .adminCanvas()
                .navigationTitle(model.selectedSection.title)
        }
        .task(id: auth.session?.accessToken) {
            await model.setToken(auth.session?.accessToken)
            guard auth.isAuthenticated else { return }
            await model.loadOverview()
        }
    }

    @ViewBuilder
    private func row(_ section: AdminSection) -> some View {
        Label(section.title, systemImage: section.systemImage)
            .tag(section)
    }

    @ViewBuilder
    private func detail(for section: AdminSection) -> some View {
        switch section {
        case .overview: OverviewView()
        case .deviceLimits: DeviceLimitsView()
        case .featureFlags: FeatureFlagsView()
        case .credentials: CredentialRegistryView()
        case .idempotency: IdempotencyView()
        case .devices: DeviceRegistryView()
        case .fulfillments: FulfillmentsView()
        case .replacementChallenges: ReplacementChallengesView()
        case .securityEvents: SecurityEventsView()
        case .restrictions: RestrictionsView()
        case .playbackSessions: PlaybackSessionsView()
        case .jobs: JobsView()
        case .atomicRPCs: AtomicRPCsView()
        case .watchFaceTemplates: WatchFaceTemplatesView()
        }
    }
}

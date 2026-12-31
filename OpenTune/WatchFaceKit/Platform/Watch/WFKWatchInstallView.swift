import SwiftUI
import WatchFaceKitCore

/// Add Watch Face screen on Apple Watch. Lists validated native templates that
/// reached the watch and asks the wearer to confirm before calling Apple's
/// ClockKit installation prompt.
struct WFKWatchInstallView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var installer = WFKInstallationManager.shared
    @ObservedObject private var integration = WFKWatchIntegration.shared

    @State private var confirmDescriptor: WFKNativeTemplateDescriptor?

    private var descriptors: [WFKNativeTemplateDescriptor] {
        manager.templateEngine.nativeTemplates
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !integration.isFeatureEnabled {
                    Text("Create Watch Face is turned off on your iPhone.")
                        .font(.caption)
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    Text("Apple Watch adds a validated .watchface package only after you confirm. Listenify cannot see, activate or delete watch faces afterwards.")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)

                    if descriptors.isEmpty {
                        Text("No native watch face template is on this Apple Watch yet. Import or receive a .watchface exported from Apple's Watch app. Your saved Listenify designs still work in Watch Face Mode.")
                            .font(.caption)
                            .foregroundStyle(LWPalette.secondaryText)
                    } else {
                        ForEach(descriptors) { descriptor in
                            Button {
                                confirmDescriptor = descriptor
                            } label: {
                                HStack(spacing: 6) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(descriptor.displayName)
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(manager.template(id: descriptor.presetID)?.displayName ?? descriptor.origin.title)
                                            .font(.system(size: 10, design: .rounded))
                                            .foregroundStyle(LWPalette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(LWPalette.accent)
                                }
                                .padding(8)
                                .background(LWPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    stateView
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
        .navigationTitle("Add Face")
        .confirmationDialog(
            "Add “\(confirmDescriptor?.displayName ?? "Watch Face")” to Apple Watch?",
            isPresented: Binding(
                get: { confirmDescriptor != nil },
                set: { if !$0 { confirmDescriptor = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Add Watch Face") {
                guard let descriptor = confirmDescriptor else { return }
                confirmDescriptor = nil
                Task { await installer.install(descriptor: descriptor, confirmedByUser: true) }
            }
            Button("Cancel", role: .cancel) { confirmDescriptor = nil }
        } message: {
            Text("Apple Watch shows its own confirmation prompt. Listenify cannot add a face silently.")
        }
    }

    @ViewBuilder
    private var stateView: some View {
        switch installer.state {
        case .idle:
            EmptyView()
        case .validating:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking package…").font(.caption2).foregroundStyle(LWPalette.secondaryText)
            }
        case .requested:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Waiting for Apple Watch…").font(.caption2).foregroundStyle(LWPalette.secondaryText)
            }
        case .completed:
            if let message = installer.lastMessage {
                Text(message).font(.system(size: 11, design: .rounded)).foregroundStyle(LWPalette.accent)
            }
        case .failed:
            if let message = installer.lastMessage {
                Text(message).font(.system(size: 11, design: .rounded)).foregroundStyle(LWPalette.warning)
            }
        }
    }
}

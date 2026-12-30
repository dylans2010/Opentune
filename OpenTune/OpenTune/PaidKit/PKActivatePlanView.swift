import OpenAuthKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Primary activation interface. Requires an authenticated Listenify account,
/// validates the key, prevents duplicate submissions and shows the actual
/// server-confirmed plan after redemption.
struct PKActivatePlanView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var manager = PKManager.shared
    @State private var keyInput = ""
    @State private var state: PKActivationState = .idle
    @State private var showActivateConfirmation = false
    @FocusState private var fieldFocused: Bool
    @State private var appeared = false

    var onManagePlan: (() -> Void)?

    private let validator = PKActivationValidator()

    var body: some View {
        Group {
            if !manager.isEnabled {
                ContentUnavailableView(
                    "Paid Plans Unavailable",
                    systemImage: "key.slash",
                    description: Text("Paid Plans are currently turned off. Your existing memberships are kept.")
                )
            } else if !authManager.isAuthenticated {
                PKAccountRequirementView(onCancel: { dismiss() })
                    .transition(.opacity)
            } else if case .success(let response) = state {
                PKActivationSuccessView(
                    response: response,
                    accountEmail: authManager.currentUser?.email,
                    onManagePlan: onManagePlan ?? { dismiss() },
                    onDone: { dismiss() }
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                activationForm
                    .transition(.opacity)
            }
        }
        .navigationTitle(caseSuccess ? "Plan Activated" : "Activate a Plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isSuccess {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if manager.isEnabled && !authManager.isAuthenticated {
                            dismiss()
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(isValidating)
                }
            }
        }
        .onAppear {
            if !appeared {
                withAnimation(.snappy(duration: 0.25)) { appeared = true }
            }
            if manager.isEnabled, authManager.isAuthenticated {
                manager.accountDidChange(accountID: authManager.currentUser?.id)
            }
        }
        .onChange(of: authManager.isAuthenticated) { _, authenticated in
            if authenticated {
                manager.accountDidChange(accountID: authManager.currentUser?.id)
            }
        }
        .onChange(of: keyInput) { _, newValue in
            let normalized = validator.normalize(newValue)
            if normalized != newValue {
                keyInput = normalized
            }
        }
        .alert("Activate Plan?", isPresented: $showActivateConfirmation) {
            Button("Yes") {
                performActivation()
            }
            Button("No", role: .cancel) {
                Haptics.selection()
            }
        } message: {
            Text("Each key can only be used once, after you activate this plan, this key will no longer be able to be used. Are you sure you want to activate this plan on this device?")
        }
    }

    private var isSuccess: Bool {
        if case .success = state { return true }
        return false
    }

    private var caseSuccess: Bool { isSuccess }

    private var isValidating: Bool {
        state.isValidating
    }

    private var canSubmit: Bool {
        !keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isValidating
    }

    private var activationForm: some View {
        ScrollView {
            VStack(spacing: 22) {
                hero

                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        TextField("LSTN-XXXX-XXXX-XXXX-XXXX", text: $keyInput)
                            .textFieldStyle(.plain)
                            .font(.system(.body, design: .monospaced))
                            .focused($fieldFocused)
                            .submitLabel(.done)
                            .onSubmit { submit() }
                            .disabled(isValidating)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            .keyboardType(.asciiCapable)
                            #endif
                            .padding(12)
                            .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(borderColor, lineWidth: 1)
                            }
                            .accessibilityLabel("Activation key")
                            .accessibilityIdentifier("pk-activation-key-field")

                        Button {
                            pasteFromClipboard()
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                                .labelStyle(.iconOnly)
                                .frame(width: 42, height: 42)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isValidating)
                        .accessibilityLabel("Paste activation key")
                        .accessibilityIdentifier("pk-activation-paste")
                    }

                    if let failure = state.error {
                        errorBanner(failure)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if isValidating {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(isValidating ? "Validating…" : "Activate Plan")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(AppTheme.accent)
                    .disabled(!canSubmit || isValidating)
                    .accessibilityIdentifier("pk-activation-submit")
                }

                if manager.membershipStatus == .active, let current = manager.currentEntitlement {
                    currentMembershipNote(current)
                }

                Text("Activation keys are redeemed on Listenify's secure servers. You can manage your plan any time in Settings.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }
            .padding(20)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var hero: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.accent.opacity(0.28), AppTheme.accent.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 88, height: 88)
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .symbolRenderingMode(.hierarchical)
            }
            .padding(.top, 8)
            .accessibilityHidden(true)

            Text("Activate a Plan")
                .font(.title.bold())
                .multilineTextAlignment(.center)
            Text("Enter your Listenify activation key to add a plan to your account. Hyphens and letter case are handled automatically.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
    }

    private var borderColor: Color {
        if state.error != nil { return .red.opacity(0.7) }
        if fieldFocused { return AppTheme.accent }
        return AppTheme.separator.opacity(0.45)
    }

    private func errorBanner(_ error: PKActivationError) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(error.title)
                    .font(.footnote.weight(.semibold))
                Text(error.localizedDescription)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pk-activation-error")
    }

    private func currentMembershipNote(_ entitlement: PKEntitlement) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(PKAppearance.planColor(manager.currentPlan))
            VStack(alignment: .leading, spacing: 2) {
                Text("Current membership: \(manager.currentPlan.name)")
                    .font(.footnote.weight(.semibold))
                Text("Redeeming another key applies Listenify's existing-membership policy on the server.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func pasteFromClipboard() {
        #if canImport(UIKit)
        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else { return }
        Haptics.selection()
        keyInput = validator.normalize(pasted)
        if state.error != nil { state = .idle }
        #endif
    }

    private func submit() {
        guard canSubmit else { return }
        guard manager.isEnabled else {
            state = .failure(.paidPlansUnavailable)
            return
        }
        guard authManager.isAuthenticated else {
            state = .failure(.authenticationRequired)
            return
        }
        guard case .success = validator.validate(keyInput) else {
            state = .failure(.malformedKey)
            Haptics.notification(.warning)
            return
        }
        fieldFocused = false
        Haptics.selection()
        showActivateConfirmation = true
    }

    private func performActivation() {
        guard canSubmit else { return }
        withAnimation(.snappy(duration: 0.2)) {
            state = .validating
        }
        let submittedKey = keyInput
        Task { @MainActor in
            let result = await manager.redeem(activationKey: submittedKey)
            switch result {
            case .success(let response):
                withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
                    state = .success(response)
                }
            case .failure(let error):
                withAnimation(.snappy(duration: 0.25)) {
                    state = .failure(error)
                }
                Haptics.notification(.warning)
            }
        }
    }
}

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
            VStack(spacing: 18) {
                header
                keyCard
                if let failure = state.error {
                    errorBanner(failure)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if manager.membershipStatus == .active, let current = manager.currentEntitlement {
                    currentMembershipNote(current)
                }
                Text("Keys are redeemed securely and only work once.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(
            LinearGradient(
                colors: [AppTheme.accent.opacity(0.10), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.accent, AppTheme.accent.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 58, height: 58)
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.hierarchical)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Activate a Plan")
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.primaryText)
                Text("Enter your activation key to unlock your membership.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }

    private var keyCard: some View {
        VStack(spacing: 14) {
            TextField("LSTN-XXXX-XXXX-XXXX-XXXX", text: $keyInput)
                .textFieldStyle(.plain)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .focused($fieldFocused)
                .submitLabel(.done)
                .onSubmit { submit() }
                .disabled(isValidating)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                .keyboardType(.asciiCapable)
                #endif
                .padding(.horizontal, 14)
                .frame(height: 54)
                .liquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: fieldFocused ? 1.5 : 1)
                }
                .accessibilityLabel("Activation key")
                .accessibilityIdentifier("pk-activation-key-field")

            HStack(spacing: 10) {
                Button {
                    pasteFromClipboard()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .liquidGlassButton()
                .disabled(isValidating)
                .accessibilityLabel("Paste activation key")
                .accessibilityIdentifier("pk-activation-paste")

                Button {
                    submit()
                } label: {
                    HStack(spacing: 8) {
                        if isValidating {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(isValidating ? "Validating…" : "Activate")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                }
                .liquidGlassButton(prominent: true, tint: AppTheme.accent)
                .disabled(!canSubmit || isValidating)
                .accessibilityIdentifier("pk-activation-submit")
            }
        }
        .padding(16)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous),
            tint: AppTheme.accent.opacity(0.06)
        )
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
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous), tint: Color.red.opacity(0.12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pk-activation-error")
    }

    private func currentMembershipNote(_ entitlement: PKEntitlement) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(PKAppearance.planColor(manager.currentPlan))
            VStack(alignment: .leading, spacing: 2) {
                Text("Current plan: \(manager.currentPlan.name)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Text("A new key follows your current membership rules.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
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

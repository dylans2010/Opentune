import SwiftUI

struct AtomicRPCsView: View {
    @Environment(AdminAuthManager.self) private var auth
    @Environment(ManagementModel.self) private var model

    @State private var operation: AtomicRPCOperation = .revokeKeyCascade
    @State private var accountId = ""
    @State private var targetId = ""
    @State private var reason = ""
    @State private var restrictionType = "manual_review"
    @State private var password = ""
    @State private var showConfirm = false
    @State private var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Atomic RPCs",
                    subtitle: "Run supported atomic database operations through their gated Management API routes. Every mutation uses an Idempotency-Key and writes an admin audit record."
                ) { }
                if let error = model.atomicRPCs.error { AdminNotice(text: error, isError: true) }
                if let notice { AdminNotice(text: notice, isError: false) }

                AdminCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Operation").font(.headline)
                        Picker("Operation", selection: $operation) {
                            ForEach(AtomicRPCOperation.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .frame(maxWidth: 420)
                        HStack(spacing: 8) {
                            Text(operation.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Spacer()
                            AdminPill(text: "Min role: \(operation.minimumRole.uppercased())", color: operation.minimumRole == "admin" ? .orange : .green)
                            if operation.requiresStepUp {
                                AdminPill(text: "OWNER + STEP-UP", color: .purple)
                            }
                        }
                        Text(operation.detail).font(.callout).foregroundStyle(.secondary)

                        Divider()

                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                            if needsAccount {
                                GridRow { TextField("Account identifier (auth0|…)", text: $accountId).gridCellColumns(2) }
                            }
                            if needsTarget {
                                GridRow {
                                    TextField(targetLabel, text: $targetId)
                                        .gridCellColumns(2)
                                }
                            }
                            if operation == .restrictAccount || operation == .restoreAccount || operation == .removeDeviceBinding || operation == .revokeCredential || operation == .revokePlaybackSession || operation == .revokeKeyCascade || operation == .rotateCredential {
                                GridRow {
                                    TextField(reasonLabel, text: $reason)
                                        .gridCellColumns(2)
                                }
                            }
                            if operation == .restrictAccount {
                                GridRow {
                                    TextField("Restriction type (manual_review)", text: $restrictionType)
                                        .gridCellColumns(2)
                                }
                            }
                        }

                        if operation.requiresStepUp {
                            Text("Owner role and a fresh password confirmation are required for production credentials. The new secret is shown once on the Credential Registry screen after rotation.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Button {
                            password = ""
                            showConfirm = true
                        } label: {
                            HStack(spacing: 8) {
                                if model.atomicRPCs.isRunning { ProgressView().controlSize(.small) }
                                Label("Run Operation", systemImage: "bolt.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(operation == .restoreAccount ? .accentColor : .red)
                        .disabled(model.atomicRPCs.isRunning || !inputsValid)
                    }
                }

                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Result History").font(.headline)
                            Spacer()
                            if !model.atomicRPCs.results.isEmpty {
                                Button("Clear") { model.atomicRPCs.clearResults() }.controlSize(.small)
                            }
                        }
                        if model.atomicRPCs.results.isEmpty {
                            Text("No operations run in this session.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            ForEach(model.atomicRPCs.results) { result in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                        .foregroundStyle(result.success ? .green : .red)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(result.operation).font(.caption.monospaced().weight(.semibold))
                                        Text(result.message).font(.callout)
                                    }
                                    Spacer()
                                    Text(result.timestamp.formatted(date: .omitted, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
            }
        }
        .alert("Confirm \(operation.title)?", isPresented: $showConfirm) {
            if operation.requiresStepUp {
                SecureField("Administrator password", text: $password)
            }
            Button("Cancel", role: .cancel) {}
            Button("Run", role: .destructive) { Task { await execute() } }
        } message: {
            Text("\(operation.detail) This writes an audit record and cannot be undone automatically.")
        }
    }

    private var needsAccount: Bool {
        operation == .removeDeviceBinding || operation == .restrictAccount || operation == .restoreAccount
    }

    private var needsTarget: Bool {
        operation == .removeDeviceBinding || operation == .revokeKeyCascade || operation == .revokePlaybackSession
    }

    private var targetLabel: String {
        switch operation {
        case .removeDeviceBinding: return "Binding ID or device ID"
        case .revokeKeyCascade: return "License key ID"
        case .revokePlaybackSession: return "Playback session ID"
        default: return "Target ID"
        }
    }

    private var reasonLabel: String {
        operation == .restrictAccount || operation == .restoreAccount ? "Required reason" : "Reason (optional)"
    }

    private var inputsValid: Bool {
        let hasAccount = !needsAccount || !accountId.trimmingCharacters(in: .whitespaces).isEmpty
        let hasTarget = !needsTarget || !targetId.trimmingCharacters(in: .whitespaces).isEmpty
        let hasReason = !(operation == .restrictAccount || operation == .restoreAccount) || !reason.trimmingCharacters(in: .whitespaces).isEmpty
        return hasAccount && hasTarget && hasReason
    }

    private func execute() async {
        var stepUp: String?
        if operation.requiresStepUp {
            do {
                let token = try await auth.reauthenticate(password: password)
                await model.setToken(token)
                stepUp = token
            } catch {
                model.atomicRPCs.error = error.localizedDescription
                return
            }
            password = ""
        }
        let result = await model.atomicRPCs.execute(
            operation,
            accountId: accountId,
            targetId: targetId,
            reason: reason,
            restrictionType: restrictionType,
            stepUpToken: stepUp,
            client: model.client
        )
        notice = result.message
        if result.success {
            reason = ""
            if operation != .removeDeviceBinding { targetId = "" }
        }
    }
}

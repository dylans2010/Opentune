#if canImport(SwiftUI)
import SwiftUI

/// Native Manage Devices destination shared by iOS and macOS.
public struct ManageDevicesView: View {
    @State private var model: ManageDevicesModel
    @State private var renameTarget: RegisteredDevice?
    @State private var renameText = ""
    @State private var removeTarget: RegisteredDevice?
    @State private var confirmRevokeOthers = false

    public init(model: ManageDevicesModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        List {
            Section {
                if let current = model.currentDevice {
                    NavigationLink(value: current) {
                        deviceRow(current, subtitle: "This device")
                    }
                } else if model.isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading devices…").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("This Device")
            }

            Section {
                if model.otherDevices.isEmpty {
                    ContentUnavailableView(
                        "No Other Devices",
                        systemImage: "laptopcomputer.and.iphone",
                        description: Text("Sign in to OpenTunes on another device and it will appear here.")
                    )
                } else {
                    ForEach(model.otherDevices) { device in
                        NavigationLink(value: device) {
                            deviceRow(device, subtitle: device.isActive ? "Signed in" : "Signed out")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                removeTarget = device
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                            if device.isActive {
                                Button {
                                    Task { await model.revoke(device) }
                                } label: {
                                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                                }
                                .tint(.orange)
                            }
                        }
                        .contextMenu {
                            Button("Rename…", systemImage: "pencil") {
                                renameTarget = device
                                renameText = device.resolvedName
                            }
                            if device.isActive {
                                Button("Sign Out Device", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                    Task { await model.revoke(device) }
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Other Devices")
            } footer: {
                Text("A device that is signed out must authenticate again before it can sync or control playback.")
            }

            if !model.activeDevices.isEmpty {
                Section {
                    Button("Sign Out All Other Devices", role: .destructive) {
                        confirmRevokeOthers = true
                    }
                }
            }

            if let message = model.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            } else if let action = model.lastActionMessage {
                Section {
                    Label(action, systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Manage Devices")
        .navigationDestination(for: RegisteredDevice.self) { device in
            DeviceDetailsView(device: device, model: model)
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .alert("Rename Device", isPresented: renameDialogBinding) {
            TextField("Device Name", text: $renameText)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Save") {
                if let target = renameTarget {
                    let name = renameText
                    Task { await model.rename(target, to: name) }
                }
                renameTarget = nil
            }
        }
        .confirmationDialog(
            "Sign out every other device?",
            isPresented: $confirmRevokeOthers,
            titleVisibility: .visible
        ) {
            Button("Sign Out All Other Devices", role: .destructive) {
                Task { await model.revokeAllOtherDevices() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They will need to sign in again before syncing or controlling playback.")
        }
        .confirmationDialog(
            "Remove “\(removeTarget?.resolvedName ?? "this device")”?",
            isPresented: removeTargetBinding,
            titleVisibility: .visible
        ) {
            Button("Remove Device", role: .destructive) {
                if let device = removeTarget {
                    Task { await model.remove(device) }
                }
                removeTarget = nil
            }
            Button("Cancel", role: .cancel) { removeTarget = nil }
        } message: {
            Text("The device is removed from your account. It keeps no access to your cloud data.")
        }
    }

    @ViewBuilder
    private func deviceRow(_ device: RegisteredDevice, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: device.platform == "macOS" ? "laptopcomputer" : "iphone")
                    .foregroundStyle(.secondary)
                Text(device.resolvedName)
                    .font(.headline)
            }
            Text("\(subtitle) · \(device.model)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let lastActivity = device.lastActivityAt {
                Text("Last active \(lastActivity.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private var renameDialogBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var removeTargetBinding: Binding<Bool> {
        Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } })
    }
}

/// Details and destructive actions for one registered device.
public struct DeviceDetailsView: View {
    public let device: RegisteredDevice
    @State private var model: ManageDevicesModel
    @State private var confirmSignOut = false

    init(device: RegisteredDevice, model: ManageDevicesModel) {
        self.device = device
        _model = State(initialValue: model)
    }

    public var body: some View {
        List {
            Section("Device") {
                LabeledContent("Name", value: device.resolvedName)
                LabeledContent("Platform", value: device.platform)
                LabeledContent("Model", value: device.model)
                LabeledContent("System", value: device.osVersion)
                LabeledContent("OpenTunes", value: device.appVersion)
            }

            Section("Account") {
                LabeledContent("Registered", value: device.registeredAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Last signed in", value: device.lastAuthenticatedAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Last activity", value: device.lastActivityAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                LabeledContent("Last sync", value: device.lastSyncedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                LabeledContent("Status", value: device.isActive ? "Active" : "Revoked")
            }

            Section("Capabilities") {
                if device.capabilities.isEmpty {
                    Text("No capabilities reported.").foregroundStyle(.secondary)
                } else {
                    ForEach(device.capabilities, id: \.self) { capability in
                        Text(capability)
                    }
                }
            }

            if device.isActive && device.id != model.currentDeviceID {
                Section {
                    Button("Sign Out Device", role: .destructive) { confirmSignOut = true }
                }
            }
        }
        .navigationTitle(device.resolvedName)
        .confirmationDialog("Sign out this device?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) {
                Task { await model.revoke(device) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its session is revoked on the server, so it cannot sync or control playback until it signs in again.")
        }
    }
}
#endif

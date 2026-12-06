import Foundation
import Observation

/// Drives the Manage Devices screen from real backend records.
@Observable
@MainActor
public final class ManageDevicesModel {
    public private(set) var devices: [RegisteredDevice] = []
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var lastActionMessage: String?

    public let currentDeviceID: DeviceID
    private let service: DeviceRegistryService

    public init(currentDeviceID: DeviceID, service: DeviceRegistryService) {
        self.currentDeviceID = currentDeviceID
        self.service = service
    }

    public var currentDevice: RegisteredDevice? {
        devices.first { $0.id == currentDeviceID }
    }

    public var otherDevices: [RegisteredDevice] {
        devices.filter { $0.id != currentDeviceID }
    }

    public var activeDevices: [RegisteredDevice] {
        otherDevices.filter(\.isActive)
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            devices = try await service.devices().sorted { lhs, rhs in
                if lhs.id == currentDeviceID { return true }
                if rhs.id == currentDeviceID { return false }
                return lhs.resolvedName.localizedStandardCompare(rhs.resolvedName) == .orderedAscending
            }
        } catch {
            errorMessage = (error as? CloudError)?.localizedDescription ?? "Devices could not be loaded."
        }
    }

    public func rename(_ device: RegisteredDevice, to name: String) async {
        do {
            let updated = try await service.rename(device.id, to: name)
            replace(updated)
            lastActionMessage = "Renamed to “\(updated.resolvedName)”."
        } catch {
            errorMessage = (error as? CloudError)?.localizedDescription ?? "The device could not be renamed."
        }
    }

    public func revoke(_ device: RegisteredDevice) async {
        do {
            try await service.revoke(device.id)
            await load()
            lastActionMessage = "“\(device.resolvedName)” was signed out."
        } catch {
            errorMessage = (error as? CloudError)?.localizedDescription ?? "The device could not be signed out."
        }
    }

    public func remove(_ device: RegisteredDevice) async {
        do {
            try await service.remove(device.id)
            devices.removeAll { $0.id == device.id }
            lastActionMessage = "“\(device.resolvedName)” was removed."
        } catch {
            errorMessage = (error as? CloudError)?.localizedDescription ?? "The device could not be removed."
        }
    }

    public func revokeAllOtherDevices() async {
        do {
            let revoked = try await service.revokeAllOtherDevices()
            await load()
            lastActionMessage = revoked.isEmpty
                ? "No other devices were signed in."
                : "Signed out \(revoked.count) other device\(revoked.count == 1 ? "" : "s")."
        } catch {
            errorMessage = (error as? CloudError)?.localizedDescription ?? "Other devices could not be signed out."
        }
    }

    private func replace(_ device: RegisteredDevice) {
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
    }
}

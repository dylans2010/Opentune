import Foundation

/// Generates and restores the installation identity.
///
/// The `DeviceID` is created once per installation and stored in the Keychain,
/// so an app update or relaunch keeps the same registration while a full
/// reinstall gets a new, cleanly registered installation.
public actor DeviceIdentityStore {
    private static let keychainAccount = "device.installationIdentifier"

    private let keychain: KeychainStore
    private var cached: DeviceID?

    public init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

    /// Returns the stored installation identifier, creating one on first launch.
    public func deviceID() -> DeviceID {
        if let cached { return cached }
        if let raw = keychain.string(for: Self.keychainAccount),
           let restored = try? DeviceID(validating: raw) {
            cached = restored
            return restored
        }
        let created = DeviceID.generate()
        try? keychain.set(created.rawValue, for: Self.keychainAccount)
        cached = created
        return created
    }

    /// Removes the stored installation identifier (sign-out of a device that
    /// must be treated as a fresh installation).
    public func reset() {
        cached = nil
        keychain.remove(Self.keychainAccount)
    }
}

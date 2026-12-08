import Foundation

public actor DeviceIdentityStore {
    private static let keychainAccount = "device.installationIdentifier"

    private let keychain: KeychainStore
    private var cached: DeviceID?

    public init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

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

    public func reset() {
        cached = nil
        keychain.remove(Self.keychainAccount)
    }
}

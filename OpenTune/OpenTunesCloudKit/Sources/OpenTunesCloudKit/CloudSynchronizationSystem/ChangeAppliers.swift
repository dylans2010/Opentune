import Foundation

public struct SettingsChangeApplier: CloudChangeApplying {
    private let settingsSync: SettingsSyncService

    public init(settingsSync: SettingsSyncService) {
        self.settingsSync = settingsSync
    }

    public func applyRemoteChange(_ change: SyncChange) async throws {
        guard change.category == SyncCategory.settings.rawValue,
              change.action != .delete,
              let payload = change.payload else { return }
        _ = try await settingsSync.applyRemoteDocument(payload)
    }
}

public actor ChangeRouter: CloudChangeApplying {
    private var appliers: [any CloudChangeApplying] = []

    public init() {}

    public func add(_ applier: any CloudChangeApplying) {
        appliers.append(applier)
    }

    public func applyRemoteChange(_ change: SyncChange) async throws {
        for applier in appliers {
            try await applier.applyRemoteChange(change)
        }
    }
}

import Foundation
import WatchFaceKitCore

/// Which device produced a sync message.
public enum WFKSyncRole: String, Codable, Hashable, Sendable {
    case phone
    case watch

    public static var current: WFKSyncRole {
        #if os(watchOS)
        return .watch
        #else
        return .phone
        #endif
    }
}

/// The single envelope type carried by the WatchFaceKit side channel on the
/// existing WatchConnectivity session. It rides as JSON `Data` under
/// `WFKConstants.ConnectivityKey.envelope`, so the existing WSE/LCW routing is
/// untouched and no second `WCSession` delegate exists.
public struct WFKSyncMessage: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Hashable, Sendable {
        /// Handshake with the current feature state and favorite presets.
        case hello
        /// One saved design (create or update).
        case designUpsert
        /// Remove a saved Listenify design (never a system watch face).
        case designDelete
        /// Watch Face Settings and editor preferences.
        case settingsUpdate
        /// Replaceable App Group snapshot (playback, library, statistics, device).
        case snapshotUpdate
        /// Favorite template ids only.
        case favoriteTemplates
        /// Watch asks the iPhone for the artwork file of a design.
        case artworkRequest
        /// iPhone tells the watch an artwork file is queued.
        case artworkAvailable
        /// A native `.watchface` package is queued for the watch to install.
        case nativeTemplateAvailable
        /// The watch removed a native template it no longer needs, or reports
        /// a completed transfer; never implies a system face was activated.
        case syncAck

        /// Kinds that describe replaceable state and can be coalesced.
        var isReplaceable: Bool {
            switch self {
            case .hello, .settingsUpdate, .snapshotUpdate, .favoriteTemplates:
                return true
            default:
                return false
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var createdAt: Date
    public var sender: WFKSyncRole
    public var featureEnabled: Bool?
    public var configuration: WFKConfiguration?
    public var design: WFKWatchFace?
    public var designID: String?
    public var designIDs: [String]?
    public var artworkID: String?
    public var artworkFileName: String?
    public var artworkDesignID: String?
    public var nativeTemplate: WFKNativeTemplateDescriptor?
    public var snapshot: WFKSharedSnapshot?
    public var favoriteTemplateIDs: [String]?
    public var note: String?

    public init(
        id: String = UUID().uuidString,
        kind: Kind,
        createdAt: Date = Date(),
        sender: WFKSyncRole = WFKSyncRole.current,
        featureEnabled: Bool? = nil,
        configuration: WFKConfiguration? = nil,
        design: WFKWatchFace? = nil,
        designID: String? = nil,
        designIDs: [String]? = nil,
        artworkID: String? = nil,
        artworkFileName: String? = nil,
        artworkDesignID: String? = nil,
        nativeTemplate: WFKNativeTemplateDescriptor? = nil,
        snapshot: WFKSharedSnapshot? = nil,
        favoriteTemplateIDs: [String]? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.sender = sender
        self.featureEnabled = featureEnabled
        self.configuration = configuration
        self.design = design
        self.designID = designID
        self.designIDs = designIDs
        self.artworkID = artworkID
        self.artworkFileName = artworkFileName
        self.artworkDesignID = artworkDesignID
        self.nativeTemplate = nativeTemplate
        self.snapshot = snapshot
        self.favoriteTemplateIDs = favoriteTemplateIDs
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, createdAt, sender, featureEnabled, configuration, design, designID,
             designIDs, artworkID, artworkFileName, artworkDesignID, nativeTemplate,
             snapshot, favoriteTemplateIDs, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        kind = try c.decode(Kind.self, forKey: .kind)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        sender = try c.decodeIfPresent(WFKSyncRole.self, forKey: .sender) ?? .phone
        featureEnabled = try c.decodeIfPresent(Bool.self, forKey: .featureEnabled)
        configuration = try c.decodeIfPresent(WFKConfiguration.self, forKey: .configuration)
        design = try c.decodeIfPresent(WFKWatchFace.self, forKey: .design)
        designID = try c.decodeIfPresent(String.self, forKey: .designID)
        designIDs = try c.decodeIfPresent([String].self, forKey: .designIDs)
        artworkID = try c.decodeIfPresent(String.self, forKey: .artworkID)
        artworkFileName = try c.decodeIfPresent(String.self, forKey: .artworkFileName)
        artworkDesignID = try c.decodeIfPresent(String.self, forKey: .artworkDesignID)
        nativeTemplate = try c.decodeIfPresent(WFKNativeTemplateDescriptor.self, forKey: .nativeTemplate)
        snapshot = try c.decodeIfPresent(WFKSharedSnapshot.self, forKey: .snapshot)
        favoriteTemplateIDs = try c.decodeIfPresent([String].self, forKey: .favoriteTemplateIDs)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// Encodes messages into the plist-safe dictionary the existing WSE session
/// managers forward to the WatchFaceKit handler.
public enum WFKConnectivityCodec {
    public static func encode(_ message: WFKSyncMessage) -> Data? {
        try? WFKDesignCodec.encoder().encode(message)
    }

    public static func decode(_ data: Data) -> WFKSyncMessage? {
        try? WFKDesignCodec.decoder().decode(WFKSyncMessage.self, from: data)
    }

    public static func dictionary(for message: WFKSyncMessage) -> [String: Any]? {
        guard let data = encode(message) else { return nil }
        return [WFKConstants.ConnectivityKey.envelope: data]
    }

    public static func message(from dictionary: [String: Any]) -> WFKSyncMessage? {
        guard let data = dictionary[WFKConstants.ConnectivityKey.envelope] as? Data else { return nil }
        return decode(data)
    }

    public static func isWFKDictionary(_ dictionary: [String: Any]) -> Bool {
        dictionary[WFKConstants.ConnectivityKey.envelope] != nil
    }

    public static func fileMetadata(kind: String, transferID: String, extra: [String: Any] = [:]) -> [String: Any] {
        var metadata = extra
        metadata[WFKConstants.ConnectivityKey.fileKind] = kind
        metadata[WFKConstants.ConnectivityKey.transferID] = transferID
        return metadata
    }

    public static func fileKind(in metadata: [String: Any]) -> String? {
        metadata[WFKConstants.ConnectivityKey.fileKind] as? String
    }
}

/// Feature state that the iPhone pushes to the watch. The watch app's
/// availability closure reads this; the widget extension reads
/// `WFKSharedSnapshot.featureEnabled` instead.
public enum WFKSharedFeatureState {
    public static let key = "wfk.feature.enabled"

    public static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    public static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: key)
    }
}

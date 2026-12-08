import AEFoundation
import Foundation

public struct AESpeakerProtectionPlan: Sendable, Hashable {
    public var highPassHz: Double
    public var maximumBassBoostDB: Double
    public var isBassEnhancementEnabled: Bool
    public var notes: [String]

    public init(
        highPassHz: Double,
        maximumBassBoostDB: Double,
        isBassEnhancementEnabled: Bool,
        notes: [String] = []
    ) {
        self.highPassHz = highPassHz
        self.maximumBassBoostDB = maximumBassBoostDB
        self.isBassEnhancementEnabled = isBassEnhancementEnabled
        self.notes = notes
    }
}

public enum SpeakerProtectionPlanner {

    public static func plan(
        for transport: AEHardwareRoute.Transport,
        userEnabledBassEnhancement: Bool
    ) -> AESpeakerProtectionPlan {
        switch transport {
        case .builtInSpeaker, .builtInReceiver:
            return AESpeakerProtectionPlan(
                highPassHz: 90,
                maximumBassBoostDB: 3,
                isBassEnhancementEnabled: userEnabledBassEnhancement,
                notes: ["Small built-in transducers are protected below 90 Hz."]
            )
        case .carAudio:
            return AESpeakerProtectionPlan(
                highPassHz: 40,
                maximumBassBoostDB: 0,
                isBassEnhancementEnabled: false,
                notes: ["No sub-sonic protection beyond a 40 Hz high-pass in a vehicle."]
            )
        case .wiredHeadphones, .bluetooth:
            return AESpeakerProtectionPlan(
                highPassHz: 20,
                maximumBassBoostDB: 0,
                isBassEnhancementEnabled: false,
                notes: ["No speaker protection is applied to headphone routes."]
            )
        case .usbDAC, .thunderbolt, .hdmi, .aggregate:
            return AESpeakerProtectionPlan(
                highPassHz: 20,
                maximumBassBoostDB: 0,
                isBassEnhancementEnabled: false,
                notes: ["No speaker protection is applied to external audio interfaces."]
            )
        case .airPlay, .unknown:
            return AESpeakerProtectionPlan(
                highPassHz: 40,
                maximumBassBoostDB: 0,
                isBassEnhancementEnabled: false,
                notes: ["Route-specific protection is unavailable; a conservative 40 Hz high-pass is used."]
            )
        }
    }

    public static func protectionBand(for plan: AESpeakerProtectionPlan) -> AEEQBand {
        AEEQBand(type: .highPass, frequency: plan.highPassHz, gainDB: 0, q: 0.707, slopeDBPerOctave: 24)
    }
}

public enum AEHeadphoneProfileProvenance: String, Codable, Sendable, CaseIterable, Hashable {
    case validatedMeasurement
    case userImported
    case genericOutput

    public var displayName: String {
        switch self {
        case .validatedMeasurement: "Validated Measurement"
        case .userImported: "User Imported"
        case .genericOutput: "Generic Output Profile"
        }
    }

    public var allowsModelSpecificClaim: Bool { self == .validatedMeasurement }
}

public struct AEHeadphoneTargetProfile: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var provenance: AEHeadphoneProfileProvenance
    public var bands: [AEEQBand]
    public var sourceNote: String
    public var measuredDeviceID: String?

    public init(
        id: String,
        name: String,
        provenance: AEHeadphoneProfileProvenance,
        bands: [AEEQBand] = [],
        sourceNote: String,
        measuredDeviceID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.provenance = provenance
        self.bands = bands
        self.sourceNote = sourceNote
        self.measuredDeviceID = measuredDeviceID
    }

    public var isCorrectionActive: Bool { !bands.isEmpty }

    public var disclosure: String {
        switch provenance {
        case .validatedMeasurement:
            return "Correction from a validated measurement of this device."
        case .userImported:
            return "Correction curve imported by you. Accuracy depends on the source."
        case .genericOutput:
            return "Generic output profile. It does not correct a specific headphone model."
        }
    }
}

public enum AEHeadphoneProfileRegistry {
    public static let genericOutput = AEHeadphoneTargetProfile(
        id: "generic",
        name: "Generic Output",
        provenance: .genericOutput,
        bands: [],
        sourceNote: "No measured correction is available for this output."
    )

    public static func validatedProfile(forDeviceID deviceID: String) -> AEHeadphoneTargetProfile? {
        guard !deviceID.isEmpty else { return nil }
        return nil
    }

    public static func profile(withID id: String) -> AEHeadphoneTargetProfile? {
        id == genericOutput.id ? genericOutput : nil
    }
}

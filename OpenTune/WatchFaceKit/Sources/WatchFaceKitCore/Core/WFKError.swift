import Foundation

/// Structured errors for Create Watch Face. User-facing text never exposes
/// raw system errors: `diagnosticDetail` carries the technical reason for logs
/// and diagnostics screens only.
public enum WFKError: Error, LocalizedError, Equatable, Sendable, Identifiable {
    case featureDisabled
    case unsupportedWatchModel(String)
    case unsupportedWatchOSVersion(required: String, current: String)
    case unsupportedFaceTemplate(String)
    case invalidComplicationAssignment(String)
    case missingArtwork(String)
    case corruptedConfiguration(String)
    case invalidNativeFacePackage(String)
    case unavailablePairedDevice
    case installationCancelled
    case installationFailed(String)
    case insufficientStorage(requiredBytes: Int64, availableBytes: Int64)
    case synchronizationFailed(String)
    case unsupportedDistributionConfiguration(String)
    case unsupportedOperation(String)
    case importTooLarge(limitBytes: Int, actualBytes: Int)
    case importRejected(String)
    case importUnsafePath
    case importUnreadable
    case persistenceFailed(String)
    case templateUnavailable(String)
    case templateIntegrityMismatch(String)
    case templateDownloadFailed(String)

    public var id: String {
        switch self {
        case .featureDisabled: return "featureDisabled"
        case .unsupportedWatchModel: return "unsupportedWatchModel"
        case .unsupportedWatchOSVersion: return "unsupportedWatchOSVersion"
        case .unsupportedFaceTemplate: return "unsupportedFaceTemplate"
        case .invalidComplicationAssignment: return "invalidComplicationAssignment"
        case .missingArtwork: return "missingArtwork"
        case .corruptedConfiguration: return "corruptedConfiguration"
        case .invalidNativeFacePackage: return "invalidNativeFacePackage"
        case .unavailablePairedDevice: return "unavailablePairedDevice"
        case .installationCancelled: return "installationCancelled"
        case .installationFailed: return "installationFailed"
        case .insufficientStorage: return "insufficientStorage"
        case .synchronizationFailed: return "synchronizationFailed"
        case .unsupportedDistributionConfiguration: return "unsupportedDistributionConfiguration"
        case .unsupportedOperation: return "unsupportedOperation"
        case .importTooLarge: return "importTooLarge"
        case .importRejected: return "importRejected"
        case .importUnsafePath: return "importUnsafePath"
        case .importUnreadable: return "importUnreadable"
        case .persistenceFailed: return "persistenceFailed"
        case .templateUnavailable: return "templateUnavailable"
        case .templateIntegrityMismatch: return "templateIntegrityMismatch"
        case .templateDownloadFailed: return "templateDownloadFailed"
        }
    }

    /// Short title for alerts and error rows.
    public var title: String {
        switch self {
        case .featureDisabled: return "Create Watch Face Is Off"
        case .unsupportedWatchModel, .unsupportedWatchOSVersion: return "Apple Watch Not Supported"
        case .unsupportedFaceTemplate: return "Face Design Unavailable"
        case .invalidComplicationAssignment: return "Complication Not Compatible"
        case .missingArtwork: return "Artwork Unavailable"
        case .corruptedConfiguration: return "Design Could Not Be Read"
        case .invalidNativeFacePackage: return "Watch Face File Not Valid"
        case .unavailablePairedDevice: return "No Apple Watch Connected"
        case .installationCancelled: return "Installation Cancelled"
        case .installationFailed: return "Watch Face Not Added"
        case .insufficientStorage: return "Not Enough Space"
        case .synchronizationFailed: return "Sync Did Not Finish"
        case .unsupportedDistributionConfiguration: return "Build Cannot Install Faces"
        case .unsupportedOperation: return "Not Available on This Apple Watch"
        case .importTooLarge: return "File Too Large"
        case .importRejected: return "File Not Accepted"
        case .importUnsafePath: return "File Path Not Safe"
        case .importUnreadable: return "File Could Not Be Read"
        case .persistenceFailed: return "Design Could Not Be Saved"
        case .templateUnavailable: return "Watch Face Template Unavailable"
        case .templateIntegrityMismatch: return "Template Failed Its Safety Check"
        case .templateDownloadFailed: return "Template Could Not Be Downloaded"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .featureDisabled:
            return "Create Watch Face is turned off. Saved designs stay on this device."
        case .unsupportedWatchModel:
            return "This face design does not support the connected Apple Watch model. You can still save it as a Listenify design."
        case .unsupportedWatchOSVersion(let required, let current):
            return "This face needs watchOS \(required) or later. The connected Apple Watch has watchOS \(current)."
        case .unsupportedFaceTemplate:
            return "This face template is not available in this version of Listenify."
        case .invalidComplicationAssignment:
            return "That complication does not fit this position on the watch face."
        case .missingArtwork:
            return "The artwork for this face is not available right now. Choose another song, album, artist or image, or try again when you are online."
        case .corruptedConfiguration:
            return "This design is damaged or was made by a newer version of Listenify."
        case .invalidNativeFacePackage:
            return "This file is not a valid Apple Watch face package. Listenify only accepts watch face files exported by Apple's Watch app."
        case .unavailablePairedDevice:
            return "No Apple Watch is connected. Pair and set up your Apple Watch in Listenify Connect first."
        case .installationCancelled:
            return "Apple Watch did not add the watch face. Nothing on your watch changed."
        case .installationFailed:
            return "Apple Watch could not add this watch face. Nothing on your watch changed."
        case .insufficientStorage(let requiredBytes, let availableBytes):
            let required = ByteCountFormatter.string(fromByteCount: max(0, requiredBytes), countStyle: .file)
            let available = ByteCountFormatter.string(fromByteCount: max(0, availableBytes), countStyle: .file)
            return "This needs about \(required) and only \(available) is free."
        case .synchronizationFailed:
            return "Listenify could not finish syncing this watch face. Your design is saved on this device and will sync later."
        case .unsupportedDistributionConfiguration:
            return "This build cannot install watch faces from Listenify because its distribution configuration is not supported."
        case .unsupportedOperation:
            return "This Apple Watch or watchOS version cannot run that operation."
        case .importTooLarge(let limitBytes, let actualBytes):
            let limit = ByteCountFormatter.string(fromByteCount: Int64(max(0, limitBytes)), countStyle: .file)
            return "This file is larger than the \(limit) limit for shared Listenify watch face designs."
        case .importRejected:
            return "This file is not a valid Listenify watch face design."
        case .importUnsafePath:
            return "This file path is not safe to use."
        case .importUnreadable:
            return "This file could not be read."
        case .persistenceFailed:
            return "Listenify could not write this design to storage. Your existing designs are unchanged."
        case .templateUnavailable:
            return "A native watch face template for this design is not available right now. Your Listenify design is saved and Watch Face Mode still works."
        case .templateIntegrityMismatch:
            return "The watch face template did not pass its safety check, so Listenify did not use it."
        case .templateDownloadFailed:
            return "Listenify could not download the watch face template. Check your connection and try again."
        }
    }

    public var failureReason: String? {
        switch self {
        case .featureDisabled:
            return "The com.Listenify.CreateWatchFace.isEnabled feature flag is off."
        case .invalidNativeFacePackage:
            return "Apple does not publish the internal format of .watchface packages, so Listenify cannot verify or build one itself."
        case .templateUnavailable(let reason):
            return reason
        case .templateIntegrityMismatch(let reason):
            return reason
        case .templateDownloadFailed(let reason):
            return reason
        default:
            return nil
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .featureDisabled:
            return "Turn the feature on in Feature Flags, then try again."
        case .unsupportedWatchModel, .unsupportedWatchOSVersion:
            return "Choose a design that matches this Apple Watch, or keep it saved to use later."
        case .unsupportedFaceTemplate:
            return "Choose another template from the gallery."
        case .invalidComplicationAssignment:
            return "Choose a complication that supports this complication family."
        case .missingArtwork:
            return "Choose different artwork or try again later."
        case .corruptedConfiguration:
            return "Import the file again or delete the damaged design. Other designs are not affected."
        case .invalidNativeFacePackage:
            return "Export the watch face from Apple's Watch app, then import that .watchface file."
        case .unavailablePairedDevice:
            return "Open Listenify Connect on this iPhone and set up your Apple Watch."
        case .installationCancelled:
            return "Tap Add Watch Face on Apple Watch to try again."
        case .installationFailed:
            return "Open the Watch app, confirm the face is still available, and try again. If it keeps failing, restart Apple Watch."
        case .insufficientStorage:
            return "Free space on the device, or clear cached watch face previews in Watch Face Settings."
        case .synchronizationFailed:
            return "Keep the Apple Watch near this iPhone and try Sync Now later."
        case .unsupportedDistributionConfiguration:
            return "Use a development or TestFlight build of Listenify that contains the matching complication identifiers."
        case .unsupportedOperation:
            return "Update watchOS or use Listenify's in-app Watch Face Mode instead."
        case .importTooLarge:
            return "Ask for a smaller Listenify design file, or save only the design without embedded artwork."
        case .importRejected:
            return "Choose a .listenifyface file exported from Listenify."
        case .importUnsafePath, .importUnreadable:
            return "Choose another file and try again."
        case .persistenceFailed:
            return "Free some storage space, then save the design again."
        case .templateUnavailable:
            return "Try again later, or use this design in Listenify Watch Face Mode."
        case .templateIntegrityMismatch:
            return "Try downloading the template again. Nothing on your Apple Watch changed."
        case .templateDownloadFailed:
            return "Check your internet connection, then tap Retry."
        }
    }

    /// Title for the main recovery button. `nil` when the user can only dismiss.
    public var recoveryActionTitle: String? {
        switch self {
        case .featureDisabled, .unsupportedFaceTemplate, .corruptedConfiguration, .importRejected, .importTooLarge, .importUnsafePath, .importUnreadable:
            return "OK"
        case .unsupportedWatchModel, .unsupportedWatchOSVersion, .invalidComplicationAssignment, .missingArtwork, .invalidNativeFacePackage:
            return "Choose Again"
        case .unavailablePairedDevice:
            return "Open Listenify Connect"
        case .installationCancelled:
            return "Try Again"
        case .installationFailed:
            return "Try Again"
        case .insufficientStorage:
            return "Manage Cache"
        case .synchronizationFailed:
            return "Sync Now"
        case .unsupportedDistributionConfiguration, .unsupportedOperation, .persistenceFailed:
            return "Learn More"
        case .templateUnavailable:
            return "OK"
        case .templateIntegrityMismatch, .templateDownloadFailed:
            return "Retry"
        }
    }

    /// True when the user (not a failure) stopped an operation.
    public var isCancellation: Bool {
        if case .installationCancelled = self { return true }
        return false
    }

    /// Technical detail for logs only. Never show this as the primary message.
    public var diagnosticDetail: String {
        switch self {
        case .unsupportedWatchModel(let value):
            return "unsupported watch model: \(value)"
        case .unsupportedWatchOSVersion(let required, let current):
            return "watchOS \(current) < required \(required)"
        case .unsupportedFaceTemplate(let id):
            return "unsupported template: \(id)"
        case .invalidComplicationAssignment(let reason):
            return "invalid complication assignment: \(reason)"
        case .missingArtwork(let reason):
            return "artwork unavailable: \(reason)"
        case .corruptedConfiguration(let reason):
            return "configuration error: \(reason)"
        case .invalidNativeFacePackage(let reason):
            return "native package rejected: \(reason)"
        case .installationFailed(let reason):
            return "installation failed: \(reason)"
        case .synchronizationFailed(let reason):
            return "sync failed: \(reason)"
        case .unsupportedDistributionConfiguration(let reason):
            return "distribution configuration: \(reason)"
        case .unsupportedOperation(let reason):
            return "unsupported operation: \(reason)"
        case .importRejected(let reason):
            return "import rejected: \(reason)"
        case .persistenceFailed(let reason):
            return "persistence failed: \(reason)"
        case .insufficientStorage(let required, let available):
            return "storage required=\(required) available=\(available)"
        case .importTooLarge(let limit, let actual):
            return "import limit=\(limit) actual=\(actual)"
        case .templateUnavailable(let reason):
            return "template unavailable: \(reason)"
        case .templateIntegrityMismatch(let reason):
            return "template integrity mismatch: \(reason)"
        case .templateDownloadFailed(let reason):
            return "template download failed: \(reason)"
        case .featureDisabled, .unavailablePairedDevice, .installationCancelled, .importUnsafePath, .importUnreadable:
            return id
        }
    }
}

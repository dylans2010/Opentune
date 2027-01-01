import Foundation

/// Why a native installation could not be prepared or requested. Each kind has
/// plain-language guidance and a recovery path; raw system errors stay in the
/// diagnostic fields for the developer diagnostics screen only.
public enum WFKNativeInstallationFailureKind: String, Codable, Hashable, Sendable, CaseIterable {
    case featureDisabled
    case noPairedWatch
    case watchUnsupported
    case noCompatibleTemplate
    case templateMissing
    case templateIntegrity
    case invalidTemplate
    case unsupportedDistribution
    case storage
    case network
    case downloadFailed
    case cancelled
    case invalidFile
    case permissionDenied
    case faceNotAvailable
    case notFileURL
    case system
    case alreadyInProgress

    public var title: String {
        switch self {
        case .featureDisabled: return "Create Watch Face Is Off"
        case .noPairedWatch: return "No Apple Watch Connected"
        case .watchUnsupported: return "Apple Watch Not Supported"
        case .noCompatibleTemplate: return "No Compatible Watch Face"
        case .templateMissing: return "Watch Face Template Not Available"
        case .templateIntegrity: return "Template Did Not Pass Its Check"
        case .invalidTemplate: return "Watch Face File Not Valid"
        case .unsupportedDistribution: return "This Build Cannot Add That Face"
        case .storage: return "Not Enough Space"
        case .network: return "No Connection"
        case .downloadFailed: return "Download Did Not Finish"
        case .cancelled: return "Cancelled"
        case .invalidFile: return "Watch Face Not Accepted"
        case .permissionDenied: return "Watch Face File Not Readable"
        case .faceNotAvailable: return "Face Not Available on This Apple Watch"
        case .notFileURL: return "Watch Face File Missing"
        case .system: return "Watch Face Not Added"
        case .alreadyInProgress: return "Already In Progress"
        }
    }

    public var message: String {
        switch self {
        case .featureDisabled:
            return "Create Watch Face is turned off. Saved designs stay on this device."
        case .noPairedWatch:
            return "Pair and set up your Apple Watch in Listenify Connect first."
        case .watchUnsupported:
            return "This Apple Watch or its watchOS version cannot add this face. You can still use the design in Watch Face Mode."
        case .noCompatibleTemplate:
            return "Listenify does not have a native template for this design on this Apple Watch yet. Your Listenify design is saved and Watch Face Mode still works."
        case .templateMissing:
            return "The native template file is not on this iPhone yet, and no download is available right now. Your design is saved."
        case .templateIntegrity:
            return "The watch face template is missing, damaged or does not match its catalog record. Listenify did not install it."
        case .invalidTemplate:
            return "This template is not a valid Apple Watch face file. Nothing on your Apple Watch changed."
        case .unsupportedDistribution:
            return "This build of Listenify cannot add faces that use Listenify complications. Use a TestFlight or App Store build, or a template that contains only Apple's complications."
        case .storage:
            return "Free some storage on this iPhone, then try again."
        case .network:
            return "Connect to the internet and try again. Saved designs and downloaded templates keep working offline."
        case .downloadFailed:
            return "Listenify could not download the watch face template. Check your connection and try again."
        case .cancelled:
            return "Nothing on your Apple Watch changed."
        case .invalidFile:
            return "Apple's installer rejected the template file as not valid. Nothing on your Apple Watch changed."
        case .permissionDenied:
            return "Listenify does not have permission to read the template file. Download or place the template again, then retry."
        case .faceNotAvailable:
            return "This watch face is not available on your Apple Watch model or watchOS version. Nothing on your Apple Watch changed."
        case .notFileURL:
            return "The template file could not be found before installation. Prepare the template again."
        case .system:
            return "Apple Watch could not add this watch face. Nothing on your Apple Watch changed."
        case .alreadyInProgress:
            return "Wait for the current watch face operation to finish."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .featureDisabled:
            return "Turn the feature on in Feature Flags, then try again."
        case .noPairedWatch:
            return "Open Listenify Connect on this iPhone and set up your Apple Watch."
        case .watchUnsupported:
            return "Update watchOS or use Listenify Watch Face Mode instead."
        case .noCompatibleTemplate:
            return "Choose another Listenify design or use this one in Watch Face Mode."
        case .templateMissing:
            return "Try again later, or use this design in Watch Face Mode."
        case .templateIntegrity:
            return "Try downloading the template again. Nothing on your Apple Watch changed."
        case .invalidTemplate, .invalidFile:
            return "The template must be exported from Apple's Watch app. Ask the template owner for a new export."
        case .unsupportedDistribution:
            return "Install Listenify from TestFlight or the App Store, then try again."
        case .storage:
            return "Clear cached watch face previews in Watch Face Settings, then try again."
        case .network, .downloadFailed:
            return "Check your internet connection, then tap Try Again."
        case .cancelled:
            return "Tap Try Again when you are ready."
        case .permissionDenied, .notFileURL:
            return "Tap Try Again to prepare the template again."
        case .faceNotAvailable:
            return "Use Listenify Watch Face Mode, or choose a template made for this Apple Watch."
        case .system:
            return "Keep your Apple Watch nearby and unlocked, then tap Try Again."
        case .alreadyInProgress:
            return nil
        }
    }

    public var systemImage: String {
        switch self {
        case .featureDisabled: return "flag.slash"
        case .noPairedWatch: return "applewatch.slash"
        case .watchUnsupported: return "applewatch.radiowaves.left.and.right"
        case .noCompatibleTemplate: return "square.dashed"
        case .templateMissing: return "shippingbox"
        case .templateIntegrity: return "checkmark.shield"
        case .invalidTemplate, .invalidFile, .notFileURL: return "doc.badge.xmark"
        case .unsupportedDistribution: return "building.2"
        case .storage: return "internaldrive"
        case .network: return "wifi.slash"
        case .downloadFailed: return "arrow.down.circle"
        case .cancelled: return "xmark.circle"
        case .permissionDenied: return "lock"
        case .faceNotAvailable: return "applewatch.slash"
        case .system: return "exclamationmark.triangle"
        case .alreadyInProgress: return "hourglass"
        }
    }

    /// Default retry policy. Network, storage and system problems can be
    /// retried safely; configuration and incompatibility problems cannot.
    public var defaultIsRetryable: Bool {
        switch self {
        case .noPairedWatch, .network, .downloadFailed, .storage, .templateMissing,
             .templateIntegrity, .invalidFile, .permissionDenied, .faceNotAvailable,
             .notFileURL, .system:
            return true
        case .featureDisabled, .watchUnsupported, .noCompatibleTemplate, .invalidTemplate,
             .unsupportedDistribution, .cancelled, .alreadyInProgress:
            return false
        }
    }
}

/// A reported system error. Shown only on the developer diagnostics screen;
/// user-facing copy comes from the failure kind above.
public struct WFKNativeInstallationDiagnosticError: Codable, Hashable, Sendable {
    public var domain: String
    public var code: Int
    public var message: String?

    public init(domain: String, code: Int, message: String? = nil) {
        self.domain = domain
        self.code = code
        self.message = message
    }
}

/// Structured failure for the installation state machine.
public struct WFKNativeInstallationFailure: Codable, Hashable, Sendable, Equatable {
    public var kind: WFKNativeInstallationFailureKind
    public var detail: String?
    public var systemError: WFKNativeInstallationDiagnosticError?
    public var isRetryable: Bool
    public var occurredAt: Date

    public init(
        kind: WFKNativeInstallationFailureKind,
        detail: String? = nil,
        systemError: WFKNativeInstallationDiagnosticError? = nil,
        isRetryable: Bool? = nil,
        occurredAt: Date = Date()
    ) {
        self.kind = kind
        self.detail = detail
        self.systemError = systemError
        self.isRetryable = isRetryable ?? kind.defaultIsRetryable
        self.occurredAt = occurredAt
    }

    public var title: String { kind.title }
    public var message: String { kind.message }
    public var recoverySuggestion: String? { kind.recoverySuggestion }
    public var systemImage: String { kind.systemImage }
    public var primaryActionTitle: String? { isRetryable ? "Try Again" : nil }
}

/// Error wrapper thrown by the platform ClockKit installer so Core can map
/// Apple's documented error codes without importing ClockKit.
public struct WFKNativeSystemInstallError: Error, LocalizedError, Sendable, Equatable {
    public let failure: WFKNativeInstallationFailure

    public init(failure: WFKNativeInstallationFailure) {
        self.failure = failure
    }

    public var errorDescription: String? { failure.message }
    public var failureReason: String? { failure.detail }
    public var recoverySuggestion: String? { failure.recoverySuggestion }
}

extension WFKNativeInstallationFailure {
    /// Maps any error surfaced during preparation or installation to structured
    /// user-facing information. Never exposes raw system errors as the main copy.
    public static func from(_ error: Error, at date: Date = Date()) -> WFKNativeInstallationFailure {
        if let wrapped = error as? WFKNativeSystemInstallError {
            return wrapped.failure
        }
        if error is CancellationError {
            return WFKNativeInstallationFailure(kind: .cancelled, occurredAt: date)
        }
        if let wfk = error as? WFKError {
            return from(wfk: wfk, at: date)
        }
        if let urlError = error as? URLError {
            return from(urlError: urlError, at: date)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return from(urlError: URLError(URLError.Code(rawValue: nsError.code)), at: date)
        }
        return WFKNativeInstallationFailure(
            kind: .system,
            detail: nil,
            systemError: WFKNativeInstallationDiagnosticError(domain: nsError.domain, code: nsError.code, message: nil),
            occurredAt: date
        )
    }

    public static func from(wfk error: WFKError, at date: Date = Date()) -> WFKNativeInstallationFailure {
        let kind: WFKNativeInstallationFailureKind
        switch error {
        case .featureDisabled:
            kind = .featureDisabled
        case .unsupportedWatchModel, .unsupportedWatchOSVersion, .unsupportedOperation:
            kind = .watchUnsupported
        case .unsupportedFaceTemplate:
            kind = .noCompatibleTemplate
        case .invalidComplicationAssignment, .missingArtwork, .corruptedConfiguration,
             .invalidNativeFacePackage, .importTooLarge, .importRejected,
             .importUnsafePath, .importUnreadable:
            kind = .invalidTemplate
        case .unavailablePairedDevice:
            kind = .noPairedWatch
        case .installationCancelled:
            kind = .cancelled
        case .installationFailed:
            kind = .system
        case .insufficientStorage, .persistenceFailed:
            kind = .storage
        case .synchronizationFailed:
            kind = .system
        case .unsupportedDistributionConfiguration:
            kind = .unsupportedDistribution
        case .templateUnavailable:
            kind = .templateMissing
        case .templateIntegrityMismatch:
            kind = .templateIntegrity
        case .templateDownloadFailed:
            kind = .downloadFailed
        }
        return WFKNativeInstallationFailure(kind: kind, detail: error.diagnosticDetail, occurredAt: date)
    }

    private static func from(urlError: URLError, at date: Date) -> WFKNativeInstallationFailure {
        let systemError = WFKNativeInstallationDiagnosticError(
            domain: NSURLErrorDomain,
            code: urlError.errorCode,
            message: nil
        )
        switch urlError.code {
        case .cancelled:
            return WFKNativeInstallationFailure(kind: .cancelled, occurredAt: date)
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .dnsLookupFailed,
             .cannotConnectToHost, .cannotFindHost, .internationalRoamingOff, .dataNotAllowed:
            return WFKNativeInstallationFailure(
                kind: .network,
                detail: "URLError \(urlError.errorCode)",
                systemError: systemError,
                occurredAt: date
            )
        default:
            return WFKNativeInstallationFailure(
                kind: .downloadFailed,
                detail: "URLError \(urlError.errorCode)",
                systemError: systemError,
                occurredAt: date
            )
        }
    }
}

/// Structured installation state. Every state carries user-facing copy and a
/// clear next step so the screen can never look stuck.
public enum WFKNativeInstallationState: Equatable, Sendable {
    case idle
    case resolvingTemplate
    case checkingCompatibility
    case checkingLocalResources
    case downloadingTemplate(progress: Double?)
    case validatingTemplate
    case readyToInstall
    case awaitingUserAction
    case installing
    case installationRequestSucceeded
    case cancelled
    case unsupported(WFKNativeInstallationFailure)
    case failed(WFKNativeInstallationFailure)

    public var isPreparing: Bool {
        switch self {
        case .resolvingTemplate, .checkingCompatibility, .checkingLocalResources,
             .downloadingTemplate, .validatingTemplate:
            return true
        default:
            return false
        }
    }

    public var isBusy: Bool {
        isPreparing || self == .installing
    }

    public var isReadyToInstall: Bool {
        self == .readyToInstall
    }

    public var isInstalling: Bool {
        self == .installing
    }

    public var isSuccess: Bool {
        self == .installationRequestSucceeded
    }

    public var progress: Double? {
        if case .downloadingTemplate(let progress) = self {
            return progress
        }
        return nil
    }

    public var failure: WFKNativeInstallationFailure? {
        switch self {
        case .unsupported(let failure), .failed(let failure): return failure
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .idle: return "Add to Apple Watch"
        case .resolvingTemplate, .checkingCompatibility, .checkingLocalResources,
             .downloadingTemplate, .validatingTemplate:
            return "Preparing Watch Face"
        case .readyToInstall: return "Ready to Add"
        case .awaitingUserAction: return "Confirm the Watch Face"
        case .installing: return "Waiting for Apple Watch"
        case .installationRequestSucceeded: return "Request Finished"
        case .cancelled: return "Cancelled"
        case .unsupported(let failure), .failed(let failure): return failure.title
        }
    }

    public var message: String {
        switch self {
        case .idle:
            return "Listenify prepares a validated Listenify watch face template for this design."
        case .resolvingTemplate:
            return "Looking for the Listenify watch face template for this design."
        case .checkingCompatibility:
            return "Checking your Apple Watch model and watchOS version."
        case .checkingLocalResources:
            return "Checking the template on this iPhone."
        case .downloadingTemplate(let progress):
            if let progress, progress > 0, progress < 1 {
                return "Downloading the validated template… \(Int((progress * 100).rounded()))%"
            }
            return "Downloading the validated template…"
        case .validatingTemplate:
            return "Verifying the watch face template."
        case .readyToInstall:
            return "Apple Watch shows its own confirmation prompt next. Listenify cannot change the active face."
        case .awaitingUserAction:
            return "Check what the installed face includes, then continue. Apple Watch asks you to confirm after that."
        case .installing:
            return "Keep your Apple Watch nearby and unlocked. If Apple asks you to confirm the face, tap Add."
        case .installationRequestSucceeded:
            return "Apple's installer finished the request. Check the Watch Face Gallery or the Watch app to see the face. Listenify cannot confirm or change the active face."
        case .cancelled:
            return "Nothing on your Apple Watch changed."
        case .unsupported(let failure), .failed(let failure):
            if let recovery = failure.recoverySuggestion {
                return "\(failure.message) \(recovery)"
            }
            return failure.message
        }
    }

    public var systemImage: String {
        switch self {
        case .idle: return "applewatch.radiowaves.left.and.right"
        case .resolvingTemplate, .checkingCompatibility, .checkingLocalResources,
             .downloadingTemplate, .validatingTemplate:
            return "hourglass"
        case .readyToInstall: return "checkmark.circle"
        case .awaitingUserAction: return "hand.tap"
        case .installing: return "applewatch.radiowaves.left.and.right"
        case .installationRequestSucceeded: return "checkmark.circle.fill"
        case .cancelled: return "xmark.circle"
        case .unsupported(let failure), .failed(let failure): return failure.systemImage
        }
    }

    public var canRetry: Bool {
        switch self {
        case .failed(let failure), .unsupported(let failure):
            return failure.isRetryable
        case .cancelled:
            return true
        default:
            return false
        }
    }

    public var isUnsupported: Bool {
        if case .unsupported = self { return true }
        return false
    }

    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    /// Debug description without any sensitive data.
    public var diagnosticName: String {
        switch self {
        case .idle: return "idle"
        case .resolvingTemplate: return "resolvingTemplate"
        case .checkingCompatibility: return "checkingCompatibility"
        case .checkingLocalResources: return "checkingLocalResources"
        case .downloadingTemplate: return "downloadingTemplate"
        case .validatingTemplate: return "validatingTemplate"
        case .readyToInstall: return "readyToInstall"
        case .awaitingUserAction: return "awaitingUserAction"
        case .installing: return "installing"
        case .installationRequestSucceeded: return "installationRequestSucceeded"
        case .cancelled: return "cancelled"
        case .unsupported(let failure): return "unsupported(\(failure.kind.rawValue))"
        case .failed(let failure): return "failed(\(failure.kind.rawValue))"
        }
    }
}

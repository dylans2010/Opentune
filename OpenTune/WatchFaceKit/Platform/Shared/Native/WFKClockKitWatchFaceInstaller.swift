import ClockKit
import Foundation
import WatchFaceKitCore

/// Production installer backed by Apple's documented ClockKit API:
/// `CLKWatchFaceLibrary.addWatchFace(at:completionHandler:)` (iOS 14+,
/// watchOS 7+, available on iPhone and Apple Watch).
///
/// The call is made only by `WFKNativeInstallationCoordinator` after the user
/// explicitly confirms. Error codes come from `CLKWatchFaceLibrary.ErrorDomain`
/// and `CLKWatchFaceLibrary.ErrorCode`; no private API, injection or package
/// editing is used. Success means Apple's library finished the request. It
/// does not report and cannot confirm which face is active.
public struct WFKClockKitWatchFaceInstaller: WFKNativeFaceInstalling {
    public init() {}

    public func addWatchFace(at url: URL) async throws {
        guard url.isFileURL else {
            throw WFKNativeSystemInstallError(failure: WFKNativeInstallationFailure(
                kind: .notFileURL,
                detail: "CLKWatchFaceLibrary.addWatchFace(at:) requires a file URL.",
                isRetryable: false
            ))
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WFKNativeSystemInstallError(failure: WFKNativeInstallationFailure(
                kind: .notFileURL,
                detail: "The template file does not exist.",
                isRetryable: true
            ))
        }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let library = CLKWatchFaceLibrary()
                library.addWatchFace(at: url) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch {
            throw WFKNativeSystemInstallError(failure: WFKClockKitWatchFaceInstaller.map(error: error))
        }
    }

    /// Maps a ClockKit error to structured failure information. The installed
    /// SDK (`CLKWatchFaceLibrary.h`) declares the domain
    /// `CLKWatchFaceLibrary.ErrorDomain` and these codes:
    /// 1 notFileURL, 2 invalidFile, 3 permissionDenied, 4 faceNotAvailable,
    /// 5 noURL. Unknown codes are preserved as `.system` with their raw
    /// domain/code for diagnostics; no undocumented meaning is invented.
    public static func map(error: Error) -> WFKNativeInstallationFailure {
        let nsError = error as NSError
        let diagnostic = WFKNativeInstallationDiagnosticError(
            domain: nsError.domain,
            code: nsError.code,
            message: nil
        )
        guard nsError.domain == CLKWatchFaceLibrary.ErrorDomain,
              let code = CLKWatchFaceLibrary.ErrorCode(rawValue: nsError.code) else {
            return WFKNativeInstallationFailure(
                kind: .system,
                detail: nil,
                systemError: diagnostic
            )
        }
        let kind: WFKNativeInstallationFailureKind
        switch code {
        case .notFileURL:
            kind = .notFileURL
        case .invalidFile:
            kind = .invalidFile
        case .permissionDenied:
            kind = .permissionDenied
        case .faceNotAvailable:
            kind = .faceNotAvailable
        case .noURL:
            kind = .notFileURL
        @unknown default:
            kind = .system
        }
        return WFKNativeInstallationFailure(
            kind: kind,
            detail: "ClockKit error \(nsError.code) in \(nsError.domain)",
            systemError: diagnostic
        )
    }
}

import ClockKit
import Foundation
import WatchFaceKitCore

/// Requests native `.watchface` installation through Apple's public ClockKit
/// API on the Apple Watch itself.
///
/// Rules:
/// - Only a validated template that already exists in the local native folder
///   is passed to `CLKWatchFaceLibrary`.
/// - The call happens only after the wearer confirms on Apple Watch.
/// - A completed request means Apple's library accepted the call. Listenify
///   cannot read, list, activate or delete watch faces and never claims the
///   face is active.
/// - Failures leave everything on the watch unchanged.
@MainActor
final class WFKInstallationManager: ObservableObject {
    static let shared = WFKInstallationManager()

    enum State: Equatable {
        case idle
        case validating
        case requested(fileName: String)
        case completed(fileName: String)
        case failed(message: String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastMessage: String?

    private var manager: WFKManager { .shared }

    private init() {}

    /// Sends a registered native template to Apple Watch's own installation
    /// prompt. `confirmedByUser` must be true only after the wearer taps the
    /// Add button; it is never called silently.
    func install(descriptor: WFKNativeTemplateDescriptor, confirmedByUser: Bool) async {
        guard confirmedByUser else {
            state = .failed(message: WFKError.installationCancelled.errorDescription ?? "")
            lastMessage = WFKError.installationCancelled.errorDescription
            return
        }
        guard manager.featureEnabled else {
            state = .failed(message: WFKError.featureDisabled.errorDescription ?? "")
            lastMessage = WFKError.featureDisabled.errorDescription
            return
        }
        if case .requested = state { return }

        state = .validating
        lastMessage = nil

        guard WFKPackageValidator.isSafeFileName(descriptor.fileName),
              descriptor.fileName.lowercased().hasSuffix(".\(WFKConstants.nativeFaceExtension)") else {
            fail(.invalidNativeFacePackage("The template file name is not valid."))
            return
        }
        guard let url = manager.storage.nativeTemplateURL(fileName: descriptor.fileName) else {
            fail(.invalidNativeFacePackage("The watch face package is missing on this Apple Watch."))
            return
        }
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard !isDirectory else {
            fail(.unsupportedOperation("Apple's installer needs a single-file .watchface package on Apple Watch. Folder packages cannot be sent over WatchConnectivity."))
            return
        }
        do {
            _ = try WFKPackageValidator.validateNativeWatchFace(at: url)
        } catch let error as WFKError {
            fail(error)
            return
        } catch {
            fail(.invalidNativeFacePackage("The watch face package could not be validated."))
            return
        }

        state = .requested(fileName: descriptor.fileName)
        do {
            try await Self.addWatchFace(at: url)
            state = .completed(fileName: descriptor.fileName)
            lastMessage = "Apple Watch finished the add watch face request. Look in the Watch Face Gallery or the Watch app to see if the face was added. Listenify cannot confirm or change the active face."
        } catch {
            state = .failed(message: WFKError.installationFailed(error.localizedDescription).errorDescription ?? "")
            lastMessage = WFKError.installationFailed(error.localizedDescription).errorDescription
        }
    }

    func clearMessage() {
        if case .completed = state { state = .idle }
        if case .failed = state { state = .idle }
        lastMessage = nil
    }

    private func fail(_ error: WFKError) {
        state = .failed(message: error.errorDescription ?? "")
        lastMessage = error.errorDescription
        manager.reportError(error)
    }

    /// Bridges ClockKit's completion-handler API into async/await. ClockKit
    /// documents that the handler may run on any queue, which is safe for
    /// resuming the continuation.
    private static func addWatchFace(at url: URL) async throws {
        if #available(watchOS 9.0, *) {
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
        } else {
            throw WFKError.unsupportedWatchOSVersion(required: "9.0", current: "earlier")
        }
    }
}

import Foundation
import Photos

enum VXSaveError: LocalizedError {
    case photoAccessDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .photoAccessDenied:
            return String(localized: "Listenify needs permission to add videos to your photo library. Allow it in Settings.")
        case .saveFailed(let detail):
            return String(localized: "The Sing video could not be saved. \(detail)")
        }
    }
}

/// Saves finished Video Sing recordings, with the burned-in lyrics and song
/// information, to the user's photo library.
@MainActor
final class VXPhotoSaveController {
    static let shared = VXPhotoSaveController()

    private init() {}

    func saveVideo(at url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw VXSaveError.photoAccessDenied
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: url, options: options)
            }
        } catch {
            throw VXSaveError.saveFailed(error.localizedDescription)
        }
    }
}

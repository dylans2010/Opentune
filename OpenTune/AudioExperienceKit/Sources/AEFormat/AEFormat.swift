import Foundation
import AEFoundation

public enum AEFormatIdentifiers {
    public static let containerUTI = "com.opentune.audio-experience"
    public static let sidecarUTI = "com.opentune.audio-experience.sidecar"
    public static let fileExtension = "ae"
    public static let sidecarExtension = AESidecarManifest.fileExtension
    public static let conformsTo: [String] = ["public.audio", "public.data"]

    public static let extensionAuditNote =
        ".ae is not claimed by an installed audio UTI; identification requires the AEBF magic."
}

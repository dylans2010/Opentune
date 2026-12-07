import Foundation
import AEFoundation

// AEFormat — the AEBF v1 container.
//
// Public entry points:
//   - `AEContainerWriter` builds a container (`.streamable`, `.archival`, `.sidecarOnly`).
//   - `AEContainerReader` parses and verifies one.
//   - `AEChunkCodec` encodes/decodes individual payload types.
//   - `AEMerkleChunkVerifier` and `AERSFECodec` provide integrity and erasure recovery.
//   - `AEContainerSanitizer` audits, canonicalizes and repairs untrusted files.
//   - `AESidecarManifest` persists per-track optimization state without re-containerizing audio.

/// The registered uniform type identifier recommended for `.ae` files.
public enum AEFormatIdentifiers {
    public static let containerUTI = "com.opentune.audio-experience"
    public static let sidecarUTI = "com.opentune.audio-experience.sidecar"
    public static let fileExtension = "ae"
    public static let sidecarExtension = AESidecarManifest.fileExtension
    public static let conformsTo: [String] = ["public.audio", "public.data"]

    /// The `.ae` extension is used by Adobe After Effects *project* files only with compound
    /// extensions (`.aep`, `.aet`, `.aex`) and is not a registered system UTI for audio. The UTI
    /// above is authoritative; extension collisions are resolved by content sniffing (magic bytes),
    /// never by extension alone.
    public static let extensionAuditNote =
        ".ae is not claimed by an installed audio UTI; identification requires the AEBF magic."
}

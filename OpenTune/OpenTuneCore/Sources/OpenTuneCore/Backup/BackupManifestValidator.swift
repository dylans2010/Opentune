import Foundation
import ZIPFoundation

/// One finding from manifest validation.
public struct BackupValidationIssue: Sendable, Equatable {
    public enum Severity: String, Sendable {
        case fatal
        case warning
    }

    public var severity: Severity
    /// Stable machine-readable code, e.g. `unsupportedVersion`.
    public var code: String
    public var message: String
    /// Archive-relative path the issue is about, if any.
    public var entryPath: String?

    public init(severity: Severity, code: String, message: String, entryPath: String? = nil) {
        self.severity = severity
        self.code = code
        self.message = message
        self.entryPath = entryPath
    }
}

/// Structured result of validating a backup ZIP.
///
/// `isValid` is false when any fatal issue is present; in that case the
/// importer must refuse the backup. Warnings never block an import — the
/// offending entry, key or track is skipped and logged instead.
public struct BackupValidationReport: Sendable {
    /// The decoded manifest, when it could be read at all.
    public var manifest: BackupManifest?
    public var issues: [BackupValidationIssue]
    /// Central-directory entry count observed in the archive.
    public var archiveEntryCount: Int
    /// Songs found in `library.json` during the deep check (nil when the
    /// deep check did not run, e.g. the manifest itself was fatal).
    public var librarySongCount: Int?
    /// Tracks in the manifest / `library.json` that failed per-track
    /// validation and will be skipped at import (never a reason to fail the
    /// whole restore).
    public var skippedTrackCount: Int

    public init(
        manifest: BackupManifest? = nil,
        issues: [BackupValidationIssue] = [],
        archiveEntryCount: Int = 0,
        librarySongCount: Int? = nil,
        skippedTrackCount: Int = 0
    ) {
        self.manifest = manifest
        self.issues = issues
        self.archiveEntryCount = archiveEntryCount
        self.librarySongCount = librarySongCount
        self.skippedTrackCount = skippedTrackCount
    }

    public var isValid: Bool { !issues.contains { $0.severity == .fatal } }
    public var fatals: [BackupValidationIssue] { issues.filter { $0.severity == .fatal } }
    public var warnings: [BackupValidationIssue] { issues.filter { $0.severity == .warning } }
}

/// Validates a backup ZIP against the manifest contract in
/// ``BackupManifest`` (format `opentune.backup`, version 1) before any write
/// happens.
///
/// Two stages:
/// 1. `validateArchive` — opens the ZIP read-only, reads `manifest.json`,
///    checks the format identifier and version via `BackupManifest.validated()`,
///    and checks the manifest's claimed entries against the central directory
///    (audio entries and playlist artwork must exist with matching sizes).
///    `library.json` is required; `settings.json` is a warning when missing
///    (the settings payload also lives inside the manifest). No bytes are
///    extracted to the library; the manifest is read through a scratch temp
///    file that is deleted afterwards.
/// 2. `validateExtracted` — after ``BackupArchiveReader`` has extracted the
///    backup into a caller-owned temp dir, deep-checks the extracted
///    `library.json` (and `settings.json` when present) track by track:
///    malformed tracks are counted as skipped warnings, never fatals.
///
/// A missing manifest, a wrong format identifier, an unsupported version, a
/// local track without a dedup identity, or a missing `library.json` is
/// fatal. A missing or size-mismatched audio/artwork entry, an unlisted
/// file, and a bad individual track are warnings — the track is skipped and
/// logged, never a reason to fail the whole restore.
public enum BackupManifestValidator {

    /// Root entry names of the backup layout (see `BackupArchiveWriter`).
    public static let manifestEntryPath = "manifest.json"
    public static let settingsEntryPath = "settings.json"
    public static let libraryEntryPath = "library.json"
    public static let artworkEntryPrefix = "artwork/"
    public static let audioEntryPrefix = "audio/"

    /// Maximum manifest size read into memory (1 MiB — a manifest is small
    /// metadata; anything larger is not a manifest we trust).
    public static let maxManifestBytes: Int64 = 1 * 1024 * 1024

    public enum Failure: Error, LocalizedError {
        case unreadableArchive
        case cancelled

        public var errorDescription: String? {
            switch self {
            case .unreadableArchive:
                return "That file isn't a readable ZIP archive."
            case .cancelled:
                return "Validation cancelled."
            }
        }
    }

    /// Decodes a manifest. The writer encodes dates as ISO-8601, so that
    /// strategy is tried first; a seconds-since-epoch fallback keeps older
    /// hand-written manifests readable.
    public static func decodeManifest(from data: Data) -> BackupManifest? {
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let manifest = try? isoDecoder.decode(BackupManifest.self, from: data) { return manifest }
        return try? JSONDecoder().decode(BackupManifest.self, from: data)
    }

    /// Stage 1: validate the manifest and the entry list of the archive at
    /// `archiveURL` without extracting anything into the library.
    ///
    /// - Parameters:
    ///   - archiveURL: The backup ZIP. Opened read-only, never modified.
    ///   - limits: Security limits, shared with ``ZipAudioArchive``; the
    ///     entry-count and per-entry size caps are enforced here too.
    ///   - shouldCancel: Checked between stages; aborts with
    ///     ``Failure/cancelled``.
    public static func validateArchive(
        at archiveURL: URL,
        limits: ZipAudioArchive.Limits = .default,
        shouldCancel: @Sendable () -> Bool = { false }
    ) throws -> BackupValidationReport {
        guard let archive = try? Archive(url: archiveURL, accessMode: .read, pathEncoding: nil) else {
            throw Failure.unreadableArchive
        }

        var issues: [BackupValidationIssue] = []
        var archiveEntries: [String: Entry] = [:]
        var archiveEntryCount = 0
        var unsafeCount = 0
        for entry in archive {
            archiveEntryCount += 1
            if archiveEntryCount > limits.maxEntries {
                issues.append(BackupValidationIssue(
                    severity: .fatal, code: "tooManyEntries",
                    message: "The archive has too many entries (\(archiveEntryCount)); the limit is \(limits.maxEntries)."
                ))
                return BackupValidationReport(issues: issues, archiveEntryCount: archiveEntryCount)
            }
            guard BackupArchiveReader.isSafePath(entry.path) else {
                unsafeCount += 1
                continue
            }
            if entry.type == .file {
                archiveEntries[entry.path] = entry
                if entry.uncompressedSize > UInt64(limits.maxEntryBytes) {
                    issues.append(BackupValidationIssue(
                        severity: .warning, code: "entryOversize",
                        message: "“\(entry.path)” exceeds the per-entry size limit and will be skipped.",
                        entryPath: entry.path
                    ))
                }
            }
        }
        if unsafeCount > 0 {
            issues.append(BackupValidationIssue(
                severity: .warning, code: "unsafeEntries",
                message: "\(unsafeCount) entr\(unsafeCount == 1 ? "y" : "ies") with unsafe paths (absolute, “..” or NUL) will be ignored.",
                entryPath: nil
            ))
        }
        if shouldCancel() { throw Failure.cancelled }

        // The manifest itself is required: without it this is not a backup.
        guard let manifestEntry = archiveEntries[manifestEntryPath] else {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "missingManifest",
                message: "The archive has no manifest.json, so it can't be verified as an OpenTune backup."
            ))
            return BackupValidationReport(issues: issues, archiveEntryCount: archiveEntryCount)
        }
        guard manifestEntry.uncompressedSize > 0, manifestEntry.uncompressedSize <= UInt64(maxManifestBytes) else {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "manifestOversize",
                message: "manifest.json is \(manifestEntry.uncompressedSize == 0 ? "empty" : "too large to be a manifest").",
                entryPath: manifestEntryPath
            ))
            return BackupValidationReport(issues: issues, archiveEntryCount: archiveEntryCount)
        }

        let manifestData: Data
        do {
            manifestData = try readEntry(manifestEntry, from: archive)
        } catch {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "manifestUnreadable",
                message: "manifest.json couldn't be read (\(error.localizedDescription)).",
                entryPath: manifestEntryPath
            ))
            return BackupValidationReport(issues: issues, archiveEntryCount: archiveEntryCount)
        }
        if shouldCancel() { throw Failure.cancelled }

        guard let manifest = decodeManifest(from: manifestData) else {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "manifestMalformed",
                message: "manifest.json is malformed."
            ))
            return BackupValidationReport(issues: issues, archiveEntryCount: archiveEntryCount)
        }

        // Format + version, via the manifest's own rule: wrong format or a
        // version other than current is fatal; unknown *fields* are fine.
        do {
            try manifest.validated()
        } catch let error as BackupManifestError {
            switch error {
            case .unsupportedFormat(let format):
                issues.append(BackupValidationIssue(
                    severity: .fatal, code: "unknownFormat",
                    message: "This isn't an OpenTune backup (format “\(format)”)."
                ))
            case .unsupportedVersion(let version):
                issues.append(BackupValidationIssue(
                    severity: .fatal, code: "unsupportedVersion",
                    message: "Backup format version \(version) isn't supported by this version of OpenTune."
                ))
            case .localTrackWithoutIdentity(let videoId):
                issues.append(BackupValidationIssue(
                    severity: .fatal, code: "localTrackWithoutIdentity",
                    message: "Local track “\(videoId)” has no dedup identity, so it can't be matched on import."
                ))
            case .invalidEntry(let message):
                issues.append(BackupValidationIssue(
                    severity: .fatal, code: "invalidEntry", message: message
                ))
            }
        } catch {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "manifestInvalid",
                message: "The manifest failed validation (\(error.localizedDescription))."
            ))
        }

        // Required file: the whole-library document.
        if archiveEntries[libraryEntryPath] == nil {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "missingLibrary",
                message: "The archive has no library.json."
            ))
        }
        // Optional file: the settings payload also lives inside the manifest,
        // so a missing settings.json only loses the standalone copy.
        if archiveEntries[settingsEntryPath] == nil {
            issues.append(BackupValidationIssue(
                severity: .warning, code: "missingSettings",
                message: "settings.json isn't in the archive; settings will be read from the manifest instead."
            ))
        }

        // Integrity: every audio entry the manifest claims must exist with
        // the declared byte size; a missing or mismatched one only loses
        // that track (warning, never fatal).
        var claimedPaths: Set<String> = [manifestEntryPath, settingsEntryPath, libraryEntryPath]
        for audio in manifest.audio {
            claimedPaths.insert(audio.archivePath)
            guard let actual = archiveEntries[audio.archivePath] else {
                issues.append(BackupValidationIssue(
                    severity: .warning, code: "audioMissing",
                    message: "Audio for “\(audio.videoId)” is listed in the manifest but isn't in the archive; the track will be skipped unless it already exists on this device.",
                    entryPath: audio.archivePath
                ))
                continue
            }
            if Int64(actual.uncompressedSize) != audio.byteSize {
                issues.append(BackupValidationIssue(
                    severity: .warning, code: "audioSizeMismatch",
                    message: "Audio for “\(audio.videoId)” is \(actual.uncompressedSize) bytes in the archive but the manifest says \(audio.byteSize); it will be skipped.",
                    entryPath: audio.archivePath
                ))
            }
        }
        // Playlist artwork, same rule: a missing file only loses the art.
        for playlist in manifest.playlists {
            guard let artwork = playlist.artworkEntry else { continue }
            claimedPaths.insert(artwork)
            guard let actual = archiveEntries[artwork] else {
                issues.append(BackupValidationIssue(
                    severity: .warning, code: "artworkMissing",
                    message: "Artwork for playlist “\(playlist.name)” isn't in the archive; the playlist will import without custom artwork.",
                    entryPath: artwork
                ))
                continue
            }
            if let expected = playlist.artworkByteSize, Int64(actual.uncompressedSize) != expected {
                issues.append(BackupValidationIssue(
                    severity: .warning, code: "artworkSizeMismatch",
                    message: "Artwork for playlist “\(playlist.name)” is \(actual.uncompressedSize) bytes in the archive but the manifest says \(expected); it will be skipped.",
                    entryPath: artwork
                ))
            }
        }
        // Per-track check on the manifest's own playlists: a song without an
        // id or title can't be restored and is skipped, never fatal.
        var skippedTracks = 0
        for playlist in manifest.playlists {
            for song in playlist.songs where song.videoId.isEmpty || song.title.isEmpty {
                skippedTracks += 1
            }
        }
        if skippedTracks > 0 {
            issues.append(BackupValidationIssue(
                severity: .warning, code: "manifestTrackSkipped",
                message: "\(skippedTracks) song\(skippedTracks == 1 ? "" : "s") in the manifest have no usable id or title and will be skipped."
            ))
        }
        // Recognized backup files the manifest doesn't claim are warned
        // about; anything else in the archive is ignored silently.
        for path in archiveEntries.keys where !claimedPaths.contains(path) && isRecognizedBackupPath(path) {
            issues.append(BackupValidationIssue(
                severity: .warning, code: "entryUnlisted",
                message: "“\(path)” is in the archive but not in the manifest; it will be ignored.",
                entryPath: path
            ))
        }

        return BackupValidationReport(
            manifest: manifest, issues: issues,
            archiveEntryCount: archiveEntryCount, skippedTrackCount: skippedTracks
        )
    }

    /// Stage 2: deep-check an already-extracted backup (see
    /// ``BackupArchiveReader``). Validates `library.json` track by track,
    /// verifies extracted audio/artwork sizes on disk against the manifest,
    /// and checks `settings.json` decodes. Bad tracks are warnings counted
    /// in `skippedTrackCount`; they are skipped at import, never fatal.
    public static func validateExtracted(_ extracted: ExtractedBackup) -> BackupValidationReport {
        var issues: [BackupValidationIssue] = []
        var songCount: Int?
        var skippedTracks = 0

        let libraryData: Data
        do {
            libraryData = try Data(contentsOf: extracted.libraryURL)
        } catch {
            issues.append(BackupValidationIssue(
                severity: .fatal, code: "libraryUnreadable",
                message: "The extracted library.json couldn't be read.",
                entryPath: libraryEntryPath
            ))
            return BackupValidationReport(manifest: extracted.manifest, issues: issues)
        }
        let payload = BackupLibraryPayload.decode(from: libraryData)
        songCount = payload.songCount
        skippedTracks = payload.skippedTracks
        for warning in payload.warnings {
            issues.append(BackupValidationIssue(
                severity: .warning, code: "libraryTrackSkipped", message: warning
            ))
        }
        if payload.playlistsSkipped > 0 {
            issues.append(BackupValidationIssue(
                severity: .warning, code: "libraryPlaylistSkipped",
                message: "\(payload.playlistsSkipped) playlist\(payload.playlistsSkipped == 1 ? "" : "s") couldn't be read and will be skipped."
            ))
        }

        // On-disk sizes of the extracted payload files vs the manifest.
        if let manifest = extracted.manifest {
            var audioByPath: [String: BackupArchiveReader.ExtractedEntry] = [:]
            for file in extracted.audioFiles { audioByPath[file.archivePath] = file }
            for audio in manifest.audio {
                guard let file = audioByPath[audio.archivePath] else { continue }
                if file.byteCount != audio.byteSize {
                    issues.append(BackupValidationIssue(
                        severity: .warning, code: "audioSizeMismatch",
                        message: "Extracted audio for “\(audio.videoId)” is \(file.byteCount) bytes but the manifest says \(audio.byteSize); it will be skipped.",
                        entryPath: audio.archivePath
                    ))
                }
            }
            var artworkByPath: [String: BackupArchiveReader.ExtractedEntry] = [:]
            for file in extracted.artworkFiles { artworkByPath[file.archivePath] = file }
            for playlist in manifest.playlists {
                guard let artwork = playlist.artworkEntry,
                      let expected = playlist.artworkByteSize,
                      let file = artworkByPath[artwork],
                      file.byteCount != expected else { continue }
                issues.append(BackupValidationIssue(
                    severity: .warning, code: "artworkSizeMismatch",
                    message: "Extracted artwork for playlist “\(playlist.name)” is \(file.byteCount) bytes but the manifest says \(expected); it will be skipped.",
                    entryPath: artwork
                ))
            }
        }

        if let settingsURL = extracted.settingsURL {
            if let data = try? Data(contentsOf: settingsURL),
               decodeSettings(from: data) != nil {
                // Structurally fine; per-key tolerance is built into the
                // snapshot's own decoding (unknown keys ignored, bad values
                // fall back to nil).
            } else {
                issues.append(BackupValidationIssue(
                    severity: .warning, code: "settingsMalformed",
                    message: "settings.json couldn't be read; settings will fall back to the copy in the manifest.",
                    entryPath: settingsEntryPath
                ))
            }
        }

        return BackupValidationReport(
            manifest: extracted.manifest, issues: issues,
            librarySongCount: songCount, skippedTrackCount: skippedTracks
        )
    }

    /// Decodes a `settings.json` snapshot. The snapshot has no dates, so a
    /// plain decoder is enough.
    public static func decodeSettings(from data: Data) -> BackupSettingsSnapshot? {
        try? JSONDecoder().decode(BackupSettingsSnapshot.self, from: data)
    }

    /// A path the backup format owns. Unlisted files under these paths are
    /// warned about; anything else in the archive is ignored silently.
    static func isRecognizedBackupPath(_ path: String) -> Bool {
        path == manifestEntryPath || path == settingsEntryPath || path == libraryEntryPath
            || path.hasPrefix(artworkEntryPrefix) || path.hasPrefix(audioEntryPrefix)
    }

    /// Reads one small entry (the manifest) through a scratch temp file,
    /// deleted afterwards. Uses the file-based extract API so CRC validation
    /// still applies.
    private static func readEntry(_ entry: Entry, from archive: Archive) throws -> Data {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("opentune-manifest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let dest = scratch.appendingPathComponent("manifest.json")
        _ = try archive.extract(entry, to: dest)
        return try Data(contentsOf: dest)
    }
}

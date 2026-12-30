import Foundation

/// Transport boundary used by the replication engine. Production code talks to
/// WatchConnectivity through `WLRETransportClient`; tests inject a deterministic
/// mock that can delay, duplicate, reorder, drop or corrupt operations.
public protocol WLRETransport: Sendable {
    func sendUserInfo(_ envelope: WLRETransportEnvelope) async throws
    func sendFile(at url: URL, envelope: WLRETransportEnvelope, fileExtension: String) async throws
    func sendApplicationContext(_ envelope: WLRETransportEnvelope) async throws
    /// Operation identifiers currently owned by the system transport (file and
    /// user-info transfers).
    func outstandingOperationIDs() async -> Set<UUID>
    /// Cancels system transfers for the given operations (pause, removal).
    func cancelFileTransfers(operationIDs: Set<UUID>) async
}

/// Property-list-safe dictionary encoding for WatchConnectivity payloads.
public enum WLREEnvelopeCodec {
    public static func encode(_ envelope: WLRETransportEnvelope) throws -> Data {
        try WLRECodec.encode(envelope)
    }

    public static func decode(_ data: Data) throws -> WLRETransportEnvelope {
        do {
            return try WLRECodec.decode(WLRETransportEnvelope.self, from: data)
        } catch {
            throw WLREProtocolError.malformedEnvelope
        }
    }

    /// Durable user-info dictionary. Only `wlre.envelope` is used; the payload
    /// inside the envelope stays within the message bound.
    public static func userInfoDictionary(for envelope: WLRETransportEnvelope) throws -> [String: Any] {
        let data = try encode(envelope)
        guard data.count <= WLREConstants.maximumMessageBytes else {
            throw WLREProtocolError.payloadTooLarge(data.count)
        }
        return [WLREConstants.envelopeKey: data]
    }

    public static func envelope(fromDictionary dictionary: [String: Any]) throws -> WLRETransportEnvelope {
        let data: Data
        if let direct = dictionary[WLREConstants.envelopeKey] as? Data {
            data = direct
        } else if let nsData = dictionary[WLREConstants.envelopeKey] as? NSData {
            data = nsData as Data
        } else {
            throw WLREProtocolError.malformedEnvelope
        }
        return try decode(data)
    }

    public static func isWLREEnvelope(_ dictionary: [String: Any]) -> Bool {
        dictionary[WLREConstants.envelopeKey] != nil
    }

    /// File metadata for `WCSession.transferFile(_:metadata:)`. Every value is
    /// a property-list type (Data, String or NSNumber). The original file name
    /// never decides the destination path on the receiver.
    public static func fileMetadata(for envelope: WLRETransportEnvelope, fileExtension: String) throws -> [String: Any] {
        let data = try encode(envelope)
        guard data.count <= WLREConstants.maximumMessageBytes else {
            throw WLREProtocolError.payloadTooLarge(data.count)
        }
        let ext = sanitizedExtension(fileExtension)
        var metadata: [String: Any] = [
            WLREConstants.envelopeKey: data,
            WLREConstants.kindKey: envelope.payloadKind,
            WLREConstants.operationIDKey: envelope.operationID.uuidString,
            WLREConstants.replicationSessionIDKey: envelope.replicationSessionID.uuidString,
            WLREConstants.fileExtensionKey: ext,
        ]
        if let manifestID = envelope.manifestID { metadata[WLREConstants.manifestIDKey] = manifestID.uuidString }
        if let pageIndex = envelope.pageIndex { metadata[WLREConstants.pageIndexKey] = NSNumber(value: pageIndex) }
        if let assetID = envelope.assetID { metadata[WLREConstants.assetIDKey] = assetID }
        if let assetVersion = envelope.assetVersion { metadata[WLREConstants.assetVersionKey] = assetVersion }
        if let sha = envelope.sha256 { metadata[WLREConstants.sha256Key] = sha }
        if let bytes = envelope.expectedByteCount { metadata[WLREConstants.byteCountKey] = NSNumber(value: bytes) }
        return metadata
    }

    /// Decodes the envelope carried by incoming file metadata. Returns nil when
    /// the file is not a WLRE operation or the metadata is unreadable.
    public static func envelope(fromFileMetadata metadata: [String: Any]) -> WLRETransportEnvelope? {
        if let data = metadata[WLREConstants.envelopeKey] as? Data {
            return try? decode(data)
        }
        if let nsData = metadata[WLREConstants.envelopeKey] as? NSData {
            return try? decode(nsData as Data)
        }
        return nil
    }

    public static func sanitizedExtension(_ raw: String) -> String {
        let cleaned = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let allowed = cleaned.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
        }
        guard allowed, cleaned.count >= 1, cleaned.count <= 8 else { return "bin" }
        return cleaned
    }
}

/// Outcome of one transport submission attempt.
public enum WLRETransportSubmissionResult: Sendable, Equatable {
    case submitted
    case alreadyOutstanding
    case cancelled
    case failed(WLREFailureCategory, String)
}

/// Classifies raw errors into the explicit failure categories. Never maps a
/// temporary failure to a permanent one.
public enum WLREFailureClassifier {
    public static func classify(_ error: Error) -> (category: WLREFailureCategory, code: String) {
        if let protocolError = error as? WLREProtocolError {
            switch protocolError {
            case .accountMismatch, .missingAccount:
                return (.accountMismatch, "accountMismatch")
            case .deviceMismatch:
                return (.deviceMismatch, "deviceMismatch")
            case .payloadTooLarge, .invalidByteCount, .invalidDigest, .invalidAssetIdentifier, .invalidOperationIdentifier, .invalidPageIndex, .unsupportedPayloadKind, .malformedEnvelope, .unsupportedProtocolVersion:
                return (.invalidIncomingMetadata, "invalidMetadata")
            }
        }
        if let validation = error as? WLREManifestValidationError {
            switch validation {
            case .digestMismatch:
                return (.checksumMismatch, "manifestDigestMismatch")
            case .missingPages:
                return (.missingManifestPage, "missingManifestPage")
            default:
                return (.invalidIncomingMetadata, "manifestInvalid")
            }
        }
        if let storeError = error as? WLREPersistentStore.StoreError {
            return (.databaseTransaction, "database")
        }
        let nsError = error as NSError
        switch (nsError.domain, nsError.code) {
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)):
            return (.insufficientWatchStorage, "outOfSpace")
        case (NSCocoaErrorDomain, NSFileReadNoSuchFileError), (NSPOSIXErrorDomain, Int(ENOENT)):
            return (.filePreparation, "fileMissing")
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost), (NSURLErrorDomain, NSURLErrorTimedOut), (NSURLErrorDomain, NSURLErrorCannotConnectToHost):
            return (.temporaryConnectivity, "network")
        case (NSURLErrorDomain, NSURLErrorHTTPTooManyRedirects), (NSURLErrorDomain, NSURLErrorBadURL), (NSURLErrorDomain, NSURLErrorUnsupportedURL):
            return (.remoteSourceResolution, "sourceURL")
        case (NSURLErrorDomain, NSURLErrorUserAuthenticationRequired), (NSURLErrorDomain, NSURLErrorUserCancelledAuthentication):
            return (.expiredSourceAuthorization, "authorization")
        default:
            break
        }
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorHTTPTooManyRedirects, NSURLErrorBadServerResponse, NSURLErrorResourceUnavailable:
                return (.remoteSourceResolution, "source")
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorSecureConnectionFailed:
                return (.temporaryConnectivity, "connectivity")
            default:
                return (.fileTransport, "urlError\(nsError.code)")
            }
        }
        let message = nsError.localizedDescription.lowercased()
        if message.contains("space") || message.contains("disk full") {
            return (.insufficientWatchStorage, "outOfSpace")
        }
        if message.contains("no such file") || message.contains("doesn't exist") {
            return (.filePreparation, "fileMissing")
        }
        return (.interrupted, "unknown")
    }

    /// SQLite errors are database transaction failures and recoverable.
    public static func classifyHTTPStatus(_ status: Int) -> (category: WLREFailureCategory, code: String)? {
        switch status {
        case 200...299: return nil
        case 401, 403: return (.expiredSourceAuthorization, "http\(status)")
        case 404, 410: return (.remoteSourceResolution, "http\(status)")
        case 408, 429, 500...599: return (.temporaryConnectivity, "http\(status)")
        default: return (.remoteSourceResolution, "http\(status)")
        }
    }
}

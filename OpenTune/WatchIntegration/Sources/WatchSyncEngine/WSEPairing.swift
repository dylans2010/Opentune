import CryptoKit
import Foundation

/// Cryptographic helpers shared by pairing and integrity checks. Every value
/// comes from the system CSPRNG or CryptoKit.
public enum WSESecurity {
    public static func randomBytes(count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: count)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255, using: &generator)
        }
        return bytes
    }

    public static func randomHex(byteCount: Int = 32) -> String {
        randomBytes(count: byteCount).map { String(format: "%02x", $0) }.joined()
    }

    public static func randomSecret(byteCount: Int = 32) -> Data {
        Data(randomBytes(count: byteCount))
    }

    /// Six-digit code from the system CSPRNG, uniformly distributed in 0...999999.
    public static func confirmationCode() -> String {
        let value = UInt32.random(in: 0...999_999)
        return String(format: "%06u", value)
    }

    public static func secureEquals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        guard left.count == right.count else { return false }
        var difference: UInt8 = 0
        for index in left.indices {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    /// Streaming SHA-256 for large files so the file never lands in memory.
    public static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = try? handle.read(upToCount: 1 << 20)
            guard let chunk, !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Hashed account reference. The watch never stores the raw account id.
    public static func accountScope(forAccountIdentifier identifier: String, salt: String) -> String {
        sha256Hex("\(salt)|\(identifier)")
    }

    /// HMAC proof that the peer holds the shared secret without sending it.
    public static func sessionProof(secret: Data, nonce: String, deviceID: String) -> String {
        let key = SymmetricKey(data: secret)
        let message = Data("\(nonce)|\(deviceID)".utf8)
        return HMAC<SHA256>.authenticationCode(for: message, using: key)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public static func verifySessionProof(proof: String, secret: Data, nonce: String, deviceID: String) -> Bool {
        secureEquals(proof, sessionProof(secret: secret, nonce: nonce, deviceID: deviceID))
    }

    /// Mints a fresh shared secret for a paired relationship.
    public static func makePairingSecret() -> Data {
        randomSecret(byteCount: 32)
    }
}

/// Holds the short-lived six-digit pairing code. The code authorizes only the
/// application-level relationship; it is never a long-term key.
public struct WSEPairingCodeManager: Codable, Sendable, Equatable {
    public struct ActiveCode: Codable, Sendable, Equatable {
        public var sessionID: String
        public var code: String
        public var createdAt: Date
        public var expiresAt: Date
        public var remainingAttempts: Int
        public var used: Bool

        public init(sessionID: String, code: String, createdAt: Date, expiresAt: Date, remainingAttempts: Int, used: Bool = false) {
            self.sessionID = sessionID
            self.code = code
            self.createdAt = createdAt
            self.expiresAt = expiresAt
            self.remainingAttempts = remainingAttempts
            self.used = used
        }
    }

    public private(set) var active: ActiveCode?
    public let lifetime: TimeInterval
    public let maximumAttempts: Int

    public init(lifetime: TimeInterval = WSEConstants.pairingCodeLifetime, maximumAttempts: Int = WSEConstants.maximumVerificationAttempts) {
        self.lifetime = lifetime
        self.maximumAttempts = maximumAttempts
        self.active = ActiveCode(
            sessionID: UUID().uuidString,
            code: WSESecurity.confirmationCode(),
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(lifetime),
            remainingAttempts: maximumAttempts
        )
    }

    @discardableResult
    public mutating func generate(at date: Date = Date(), code: String? = nil) -> ActiveCode {
        let value = code ?? WSESecurity.confirmationCode()
        let created = ActiveCode(
            sessionID: UUID().uuidString,
            code: value,
            createdAt: date,
            expiresAt: date.addingTimeInterval(lifetime),
            remainingAttempts: maximumAttempts
        )
        active = created
        return created
    }

    /// Checks a code without consuming it. Only a valid code may then be
    /// consumed by `consume()` so a single code can pair once.
    public mutating func validate(_ code: String, at date: Date = Date()) -> WSEPairingCodeValidation {
        guard var current = active else { return .noActiveCode }
        if current.used { return .alreadyUsed }
        if date >= current.expiresAt { return .expired }
        if current.remainingAttempts <= 0 { return .tooManyAttempts }
        let digits = code.filter(\.isNumber)
        if !WSESecurity.secureEquals(digits, current.code) {
            current.remainingAttempts -= 1
            active = current
            return current.remainingAttempts <= 0 ? .tooManyAttempts : .invalidCode
        }
        return .valid
    }

    /// Marks the active code single-use after a valid verification.
    public mutating func consume() {
        guard var current = active else { return }
        current.used = true
        active = current
    }

    public mutating func invalidate() {
        active = nil
    }

    public var isExpired: Bool {
        guard let active else { return true }
        return Date() >= active.expiresAt
    }

    public var attemptsRemaining: Int {
        active?.remainingAttempts ?? 0
    }
}

/// Idealized pairing session state for the six-digit flow. Persisted by the
/// platform layer; no secrets live in this struct.
public enum WSEPairingSessionState: String, Codable, Sendable {
    case idle
    case codeGenerated
    case responseReceived
    case awaitingConfirmation
    case approved
    case rejected
    case expired
    case revoked
}

public struct WSEPairingSession: Codable, Sendable, Equatable {
    public var sessionID: String
    public var nonce: String
    public var initiatorDeviceID: String
    public var responderDeviceID: String?
    public var accountScope: String?
    public var createdAt: Date
    public var expiresAt: Date
    public var state: WSEPairingSessionState
    public var attempts: Int

    public init(
        sessionID: String = UUID().uuidString,
        nonce: String = WSESecurity.randomHex(),
        initiatorDeviceID: String,
        responderDeviceID: String? = nil,
        accountScope: String? = nil,
        createdAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(WSEConstants.pairingCodeLifetime),
        state: WSEPairingSessionState = .codeGenerated,
        attempts: Int = 0
    ) {
        self.sessionID = sessionID
        self.nonce = nonce
        self.initiatorDeviceID = initiatorDeviceID
        self.responderDeviceID = responderDeviceID
        self.accountScope = accountScope
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.state = state
        self.attempts = attempts
    }

    public func isExpired(at date: Date = Date()) -> Bool {
        date >= expiresAt
    }

    public mutating func expireIfNeeded(at date: Date = Date()) {
        if isExpired(at: date), state != .approved, state != .revoked {
            state = .expired
        }
    }
}

/// Error type kept for callers that still branch on pairing errors.
public typealias WSEPairingError = WSEError

/// Pure decisions for pairing. The platform managers call these so both apps
/// apply the same validation rules.
public enum WSEPairingDecision {
    /// Validates a confirmation from the watch and returns the session state.
    public static func confirm(
        session: inout WSEPairingSession,
        codeManager: inout WSEPairingCodeManager,
        confirmation: WSEPairingConfirmation,
        expectedAccountScope: String?,
        at date: Date = Date()
    ) throws {
        guard !session.isExpired(at: date) else { throw WSEError.pairingSessionExpired }
        guard confirmation.accepted else {
            session.state = .rejected
            throw WSEError.pairingCodeMismatch
        }
        if let expected = expectedAccountScope, !expected.isEmpty,
           let incoming = session.accountScope, !incoming.isEmpty, expected != incoming {
            throw WSEError.accountMismatch
        }
        let hasSessionID = !confirmation.sessionID.isEmpty
        if hasSessionID, confirmation.sessionID != session.sessionID {
            throw WSEError.pairingSessionNotFound
        }
        switch codeManager.validate(confirmation.code, at: date) {
        case .valid:
            codeManager.consume()
            session.responderDeviceID = confirmation.deviceID
            session.state = .approved
        case .invalidCode:
            session.attempts += 1
            throw WSEError.pairingCodeMismatch
        case .expired:
            session.state = .expired
            throw WSEError.pairingCodeExpired
        case .noActiveCode:
            throw WSEError.noActivePairingCode
        case .alreadyUsed:
            throw WSEError.pairingCodeUsed
        case .tooManyAttempts:
            session.state = .expired
            throw WSEError.tooManyVerificationAttempts
        }
    }

    /// A failed sync never invalidates a valid pairing. Only an explicit
    /// revocation does.
    public static func canRevoke(paired: Bool, explicitRevocation: Bool) -> Bool {
        paired && explicitRevocation
    }
}

/// Imports the previous LCW pairing into WSE without asking for a new code when
/// the existing credentials validate. The legacy pairing secret and installed
/// watch record are what prove the relationship.
public enum WSEPairingMigration {
    public struct LegacyWatchRecord: Codable, Sendable, Equatable {
        public var installationID: String
        public var accountScope: String
        public var deviceName: String?
        public var modelIdentifier: String?
        public var systemVersion: String?
        public var appVersion: String?
        public var buildNumber: String?
        public var grantID: String?
        public var lastSyncAt: Date?
        public var manifestRevision: Int64?

        public init(
            installationID: String,
            accountScope: String,
            deviceName: String? = nil,
            modelIdentifier: String? = nil,
            systemVersion: String? = nil,
            appVersion: String? = nil,
            buildNumber: String? = nil,
            grantID: String? = nil,
            lastSyncAt: Date? = nil,
            manifestRevision: Int64? = nil
        ) {
            self.installationID = installationID
            self.accountScope = accountScope
            self.deviceName = deviceName
            self.modelIdentifier = modelIdentifier
            self.systemVersion = systemVersion
            self.appVersion = appVersion
            self.buildNumber = buildNumber
            self.grantID = grantID
            self.lastSyncAt = lastSyncAt
            self.manifestRevision = manifestRevision
        }
    }

    public struct MigrationResult: Sendable, Equatable {
        public var credential: WSEPairingCredential
        public var baseRevision: Int64
        public var needsReplacementSnapshot: Bool
    }

    /// Migrates a validated legacy watch record. Returns nil when the record
    /// has no installation id or account scope, because that relationship
    /// cannot be proved and needs a fresh pairing.
    public static func migrate(
        legacy: LegacyWatchRecord,
        secretAvailable: Bool,
        now: Date = Date()
    ) -> MigrationResult? {
        guard !legacy.installationID.isEmpty, !legacy.accountScope.isEmpty else { return nil }
        // Without the stored secret the watch cannot prove it holds the pairing;
        // a fresh code is required instead of trusting an unproven record.
        guard secretAvailable else { return nil }
        let device = WSEDeviceIdentity(
            installationID: legacy.installationID,
            deviceName: legacy.deviceName ?? "Apple Watch",
            modelIdentifier: legacy.modelIdentifier,
            systemVersion: legacy.systemVersion ?? "",
            appVersion: legacy.appVersion ?? "",
            buildNumber: legacy.buildNumber ?? "",
            role: .watch,
            pairedAt: now,
            lastSyncAt: legacy.lastSyncAt
        )
        let credential = WSEPairingCredential(
            peerDeviceID: legacy.installationID,
            peerDevice: device,
            accountScope: legacy.accountScope,
            pairedAt: now,
            negotiated: WSECapabilities(),
            grantID: legacy.grantID
        )
        let revision = legacy.manifestRevision ?? 0
        return MigrationResult(
            credential: credential,
            baseRevision: revision,
            // The old system had no compressed snapshot or revision journal,
            // so a replacement bootstrap follows the migration.
            needsReplacementSnapshot: true
        )
    }
}

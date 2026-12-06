import Foundation
@preconcurrency import FirebaseAppCheck
@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// Outcome of a single Firebase connectivity probe.
public enum FirebaseCheckStatus: String, Sendable, Equatable {
    case passed
    case failed
    case skipped
}

/// Section a probe belongs to in the debug report.
public enum FirebaseCheckGroup: String, Sendable, Equatable, CaseIterable {
    case core
    case authentication
    case appCheck
    case firestore
    case database

    public var title: String {
        switch self {
        case .core: return String(localized: "Configuration")
        case .authentication: return String(localized: "Authentication")
        case .appCheck: return String(localized: "App Check")
        case .firestore: return String(localized: "Cloud Firestore")
        case .database: return String(localized: "Realtime Database")
        }
    }
}

/// One row of the in-app Firebase connectivity report.
public struct FirebaseCheckResult: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let status: FirebaseCheckStatus
    public let detail: String
    public let group: FirebaseCheckGroup
    public let durationMs: Int?

    public init(
        title: String,
        status: FirebaseCheckStatus,
        detail: String,
        group: FirebaseCheckGroup,
        durationMs: Int? = nil
    ) {
        self.id = title
        self.title = title
        self.status = status
        self.detail = detail
        self.group = group
        self.durationMs = durationMs
    }
}

/// Documents read by the Firestore probe. Backed by the read-only `_health/{docId}`
/// rule in `firestore.rules`; a missing document still proves read access.
private let checkHealthCollection = "_health"
private let checkHealthDocument = "ping"
/// Owner-scoped collection used by the write round-trip probe.
private let checkDiagnosticsCollection = "_diagnostics"
private let checkDatabaseTimeout: TimeInterval = 8
private let checkFirestoreTimeout: TimeInterval = 10

/// Runs every Firebase service and collection this app actually depends on and reports whether
/// each one is usable from the current build. Every probe is bounded by a timeout so the debug
/// button can never hang, and every probe is wrapped so an unconfigured Firebase reports
/// `.skipped` instead of trapping.
///
/// The report never includes credentials, tokens, the API key, or project secrets.
@MainActor
public enum FirebaseConnectionCheck {

    /// Runs every probe and returns the report in display order.
    public static func run() async -> [FirebaseCheckResult] {
        var results: [FirebaseCheckResult] = []
        results.append(configurationResult())
        results.append(await authResult())

        guard FirebaseApp.app() != nil else {
            let reason = "Firebase is not initialized, so network probes were skipped."
            results.append(FirebaseCheckResult(title: "App Check Token", status: .skipped, detail: reason, group: .appCheck))
            results.append(FirebaseCheckResult(title: "Realtime Database Socket", status: .skipped, detail: reason, group: .database))
            results.append(FirebaseCheckResult(title: "Realtime Database Server Time", status: .skipped, detail: reason, group: .database))
            let skippedFirestore = [
                "Health Document Read",
                "Your Profile Document",
                "Conversations Access",
                "Usernames Index",
                "Write Round-Trip",
            ]
            for title in skippedFirestore {
                results.append(FirebaseCheckResult(title: title, status: .skipped, detail: reason, group: .firestore))
            }
            return results
        }

        results.append(await appCheckResult(configured: true))
        results.append(await databaseResult())
        results.append(await databaseServerTimeResult())
        results.append(await firestoreHealthResult())

        let uid = Auth.auth().currentUser?.uid
        results.append(await firestoreProfileResult(uid: uid))
        results.append(await firestoreConversationsResult(uid: uid))
        results.append(await firestoreUsernamesResult(uid: uid))
        results.append(await firestoreWriteResult(uid: uid))
        return results
    }

    // MARK: - Local state

    private static func configurationResult() -> FirebaseCheckResult {
        let state = FirebaseBootstrap.shared.state
        let configured = FirebaseApp.app() != nil
        let detail: String
        if configured {
            detail = "FirebaseApp is configured (\(state.summary))."
        } else {
            detail = "No FirebaseApp exists. GoogleService-Info.plist is missing from the bundle or failed to load (\(state.summary))."
        }
        return FirebaseCheckResult(
            title: "Firebase Configuration",
            status: configured ? .passed : .failed,
            detail: detail,
            group: .core
        )
    }

    // MARK: - Authentication

    private static func authResult() async -> FirebaseCheckResult {
        guard FirebaseApp.app() != nil else {
            return FirebaseCheckResult(
                title: "Signed-in User",
                status: .skipped,
                detail: "Firebase is not initialized.",
                group: .authentication
            )
        }

        guard let user = Auth.auth().currentUser else {
            return FirebaseCheckResult(
                title: "Signed-in User",
                status: .skipped,
                detail: "Auth is available but nobody is signed in. Social features need an account.",
                group: .authentication
            )
        }

        let anonymous = user.isAnonymous
        let masked = user.uid.count > 6 ? "…\(user.uid.suffix(4))" : user.uid

        enum TokenOutcome: Sendable {
            case refreshed(expiresAt: Date)
            case failed(String)
            case timedOut
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: TokenOutcome.timedOut) {
            await withCheckedContinuation { (continuation: CheckedContinuation<TokenOutcome, Never>) in
                user.getIDTokenForcingRefresh(true) { token, error in
                    if let token, !token.isEmpty {
                        continuation.resume(returning: .refreshed(expiresAt: Date().addingTimeInterval(3600)))
                    } else {
                        let message = error.map { SocialLogger.redact(text: $0.localizedDescription) } ?? "no ID token was returned"
                        continuation.resume(returning: .failed(message))
                    }
                }
            }
        }
        let elapsed = milliseconds(since: started)

        switch outcome {
        case .refreshed:
            return FirebaseCheckResult(
                title: "Signed-in User",
                status: anonymous ? .failed : .passed,
                detail: anonymous
                    ? "Signed in anonymously (uid \(masked)). Anonymous accounts cannot use messaging or shared playlists."
                    : "Signed in as a full account (uid \(masked)); the ID token refreshed successfully.",
                group: .authentication,
                durationMs: elapsed
            )
        case .failed(let message):
            return FirebaseCheckResult(
                title: "Signed-in User",
                status: .failed,
                detail: "ID token refresh failed: \(message)",
                group: .authentication,
                durationMs: elapsed
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "Signed-in User",
                status: .failed,
                detail: "No token response after \(Int(checkFirestoreTimeout)) seconds (timed out).",
                group: .authentication,
                durationMs: elapsed
            )
        }
    }

    // MARK: - App Check

    private static func appCheckResult(configured: Bool) async -> FirebaseCheckResult {
        guard configured else {
            return FirebaseCheckResult(
                title: "App Check Token",
                status: .skipped,
                detail: "Firebase is not initialized.",
                group: .appCheck
            )
        }

        guard #available(iOS 14.0, macOS 14.0, *) else {
            return FirebaseCheckResult(
                title: "App Check Token",
                status: .skipped,
                detail: "App Check requires iOS 14 or macOS 14.",
                group: .appCheck
            )
        }

        enum TokenOutcome: Sendable {
            case token
            case failed(String)
            case timedOut
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: TokenOutcome.timedOut) {
            await withCheckedContinuation { (continuation: CheckedContinuation<TokenOutcome, Never>) in
                AppCheck.appCheck().token(forcingRefresh: true) { token, error in
                    if token != nil {
                        continuation.resume(returning: .token)
                    } else {
                        let message = error.map { SocialLogger.redact(text: $0.localizedDescription) } ?? "no token was returned"
                        continuation.resume(returning: .failed(message))
                    }
                }
            }
        }
        let elapsed = milliseconds(since: started)
        #if DEBUG
        let providerNote = "Debug provider is installed; register this debug token in the Firebase console before enforcing App Check."
        #else
        let providerNote = "App Attest provider is installed."
        #endif

        switch outcome {
        case .token:
            return FirebaseCheckResult(
                title: "App Check Token",
                status: .passed,
                detail: "A fresh App Check token was issued. \(providerNote)",
                group: .appCheck,
                durationMs: elapsed
            )
        case .failed(let message):
            return FirebaseCheckResult(
                title: "App Check Token",
                status: .failed,
                detail: "App Check could not issue a token: \(message). \(providerNote)",
                group: .appCheck,
                durationMs: elapsed
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "App Check Token",
                status: .failed,
                detail: "No App Check token after \(Int(checkFirestoreTimeout)) seconds (timed out). \(providerNote)",
                group: .appCheck,
                durationMs: elapsed
            )
        }
    }

    // MARK: - Realtime Database

    private static func databaseResult() async -> FirebaseCheckResult {
        let started = Date()
        let connected = await withTimeout(seconds: checkDatabaseTimeout, fallback: Bool?.none) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool?, Never>) in
                let reference = Database.database().reference(withPath: ".info/connected")
                reference.observeSingleEvent(of: .value) { snapshot in
                    continuation.resume(returning: snapshot.value as? Bool ?? false)
                } withCancel: { _ in
                    continuation.resume(returning: nil)
                }
            }
        }
        let elapsed = milliseconds(since: started)

        switch connected {
        case true?:
            return FirebaseCheckResult(
                title: "Realtime Database Socket",
                status: .passed,
                detail: "Connected — the database socket is open.",
                group: .database,
                durationMs: elapsed
            )
        case false?:
            return FirebaseCheckResult(
                title: "Realtime Database Socket",
                status: .failed,
                detail: "Not connected — the database reported an offline socket. Check network access and the database URL in GoogleService-Info.plist.",
                group: .database,
                durationMs: elapsed
            )
        case nil:
            return FirebaseCheckResult(
                title: "Realtime Database Socket",
                status: .failed,
                detail: "No connection state after \(Int(checkDatabaseTimeout)) seconds (timed out).",
                group: .database,
                durationMs: elapsed
            )
        }
    }

    private static func databaseServerTimeResult() async -> FirebaseCheckResult {
        enum TimeOutcome: Sendable {
            case offset(Int64)
            case timedOut
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkDatabaseTimeout, fallback: TimeOutcome.timedOut) {
            await withCheckedContinuation { (continuation: CheckedContinuation<TimeOutcome, Never>) in
                let reference = Database.database().reference(withPath: ".info/serverTimeOffset")
                reference.observeSingleEvent(of: .value) { snapshot in
                    let offset = (snapshot.value as? NSNumber)?.int64Value ?? 0
                    continuation.resume(returning: .offset(offset))
                } withCancel: { _ in
                    continuation.resume(returning: .timedOut)
                }
            }
        }
        let elapsed = milliseconds(since: started)

        switch outcome {
        case .offset(let offset):
            let seconds = Double(offset) / 1000.0
            let skewOk = abs(seconds) < 120
            return FirebaseCheckResult(
                title: "Realtime Database Server Time",
                status: skewOk ? .passed : .failed,
                detail: skewOk
                    ? String(format: "Server clock offset %.0f ms — within tolerance.", Double(offset))
                    : String(format: "Server clock offset %.0f ms — device clock is skewed, which breaks shared listening sessions.", Double(offset)),
                group: .database,
                durationMs: elapsed
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "Realtime Database Server Time",
                status: .failed,
                detail: "No server time after \(Int(checkDatabaseTimeout)) seconds (timed out).",
                group: .database,
                durationMs: elapsed
            )
        }
    }

    // MARK: - Cloud Firestore

    private static func firestoreHealthResult() async -> FirebaseCheckResult {
        enum Outcome: Sendable {
            case readable(exists: Bool)
            case denied
            case unavailable(String)
            case timedOut
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: Outcome.timedOut) {
            do {
                let document = try await Firestore.firestore()
                    .collection(checkHealthCollection)
                    .document(checkHealthDocument)
                    .getDocument()
                return .readable(exists: document.exists)
            } catch {
                let code = (error as NSError).code
                if code == FirestoreErrorCode.permissionDenied.rawValue {
                    return .denied
                }
                return .unavailable(SocialErrorMessage.diagnosticDetail(error))
            }
        }
        let elapsed = milliseconds(since: started)

        switch outcome {
        case .readable(let exists):
            return FirebaseCheckResult(
                title: "Health Document Read",
                status: .passed,
                detail: exists
                    ? "Read succeeded (\(checkHealthCollection)/\(checkHealthDocument) exists)."
                    : "Read succeeded (no \(checkHealthCollection)/\(checkHealthDocument) document yet).",
                group: .firestore,
                durationMs: elapsed
            )
        case .denied:
            return FirebaseCheckResult(
                title: "Health Document Read",
                status: .failed,
                detail: "Permission denied. Deploy firestore.rules so the read-only \(checkHealthCollection) rule is active, and sign in if the rule requires it.",
                group: .firestore,
                durationMs: elapsed
            )
        case .unavailable(let message):
            return FirebaseCheckResult(
                title: "Health Document Read",
                status: .failed,
                detail: "Read failed: \(message)",
                group: .firestore,
                durationMs: elapsed
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "Health Document Read",
                status: .failed,
                detail: "No response after \(Int(checkFirestoreTimeout)) seconds (timed out).",
                group: .firestore,
                durationMs: elapsed
            )
        }
    }

    private static func firestoreProfileResult(uid: String?) async -> FirebaseCheckResult {
        guard let uid else {
            return FirebaseCheckResult(
                title: "Your Profile Document",
                status: .skipped,
                detail: "Sign in to check the users collection.",
                group: .firestore
            )
        }

        enum Outcome: Sendable {
            case readable(exists: Bool)
            case denied
            case unavailable(String)
            case timedOut
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: Outcome.timedOut) {
            do {
                let document = try await Firestore.firestore()
                    .collection("users")
                    .document(uid)
                    .getDocument(source: .server)
                return .readable(exists: document.exists)
            } catch {
                let code = (error as NSError).code
                if code == FirestoreErrorCode.permissionDenied.rawValue {
                    return .denied
                }
                return .unavailable(SocialErrorMessage.diagnosticDetail(error))
            }
        }
        let elapsed = milliseconds(since: started)

        switch outcome {
        case .readable(let exists):
            return FirebaseCheckResult(
                title: "Your Profile Document",
                status: exists ? .passed : .failed,
                detail: exists
                    ? "users/{uid} exists and is readable by its owner."
                    : "No users/{uid} document yet. Create a profile (and a username) before using social features.",
                group: .firestore,
                durationMs: elapsed
            )
        case .denied:
            return FirebaseCheckResult(
                title: "Your Profile Document",
                status: .failed,
                detail: "Permission denied reading users/{uid}. Deploy firestore.rules and make sure the account is not anonymous.",
                group: .firestore,
                durationMs: elapsed
            )
        case .unavailable(let message):
            return FirebaseCheckResult(
                title: "Your Profile Document",
                status: .failed,
                detail: "Read failed: \(message)",
                group: .firestore,
                durationMs: elapsed
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "Your Profile Document",
                status: .failed,
                detail: "No response after \(Int(checkFirestoreTimeout)) seconds (timed out).",
                group: .firestore,
                durationMs: elapsed
            )
        }
    }

    private static func firestoreConversationsResult(uid: String?) async -> FirebaseCheckResult {
        guard let uid else {
            return FirebaseCheckResult(
                title: "Conversations Access",
                status: .skipped,
                detail: "Sign in to check messaging collections.",
                group: .firestore
            )
        }

        struct Outcome: Sendable {
            var status: FirebaseCheckStatus
            var detail: String
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: Outcome(status: .failed, detail: "No response after \(Int(checkFirestoreTimeout)) seconds (timed out).")) {
            do {
                let snapshot = try await Firestore.firestore()
                    .collection("conversations")
                    .whereField("memberIDs", arrayContains: uid)
                    .limit(to: 1)
                    .getDocuments()
                return Outcome(
                    status: .passed,
                    detail: "Conversations are queryable (\(snapshot.documents.count) visible)."
                )
            } catch {
                return Outcome(
                    status: .failed,
                    detail: "Query failed: \(SocialLogger.redact(text: SocialErrorMessage.diagnosticDetail(error)))"
                )
            }
        }
        let elapsed = milliseconds(since: started)

        return FirebaseCheckResult(
            title: "Conversations Access",
            status: outcome.status,
            detail: outcome.detail,
            group: .firestore,
            durationMs: elapsed
        )
    }

    private static func firestoreUsernamesResult(uid: String?) async -> FirebaseCheckResult {
        guard uid != nil else {
            return FirebaseCheckResult(
                title: "Usernames Index",
                status: .skipped,
                detail: "Sign in to check the usernames collection.",
                group: .firestore
            )
        }

        struct Outcome: Sendable {
            var status: FirebaseCheckStatus
            var detail: String
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: Outcome(status: .failed, detail: "No response after \(Int(checkFirestoreTimeout)) seconds (timed out).")) {
            do {
                let snapshot = try await Firestore.firestore()
                    .collection("usernames")
                    .limit(to: 1)
                    .getDocuments()
                return Outcome(
                    status: .passed,
                    detail: "Username claims are readable (\(snapshot.documents.count) sampled), so username search and reservation can work."
                )
            } catch {
                return Outcome(
                    status: .failed,
                    detail: "Read failed: \(SocialLogger.redact(text: SocialErrorMessage.diagnosticDetail(error)))"
                )
            }
        }
        let elapsed = milliseconds(since: started)

        return FirebaseCheckResult(
            title: "Usernames Index",
            status: outcome.status,
            detail: outcome.detail,
            group: .firestore,
            durationMs: elapsed
        )
    }

    private static func firestoreWriteResult(uid: String?) async -> FirebaseCheckResult {
        guard let uid else {
            return FirebaseCheckResult(
                title: "Write Round-Trip",
                status: .skipped,
                detail: "Sign in to check Firestore writes.",
                group: .firestore
            )
        }

        enum Outcome: Sendable {
            case written(verified: Bool)
            case denied
            case unavailable(String)
            case timedOut
        }

        let started = Date()
        let outcome = await withTimeout(seconds: checkFirestoreTimeout, fallback: Outcome.timedOut) {
            do {
                let reference = Firestore.firestore()
                    .collection(checkDiagnosticsCollection)
                    .document(uid)
                try await reference.setData([
                    "probe": "diagnostics",
                    "uid": uid,
                    "writtenAt": FieldValue.serverTimestamp(),
                ], merge: true)
                let snapshot = try await reference.getDocument(source: .server)
                let verified = snapshot.exists && (snapshot.data()?["probe"] as? String) == "diagnostics"
                try? await reference.delete()
                return .written(verified: verified)
            } catch {
                let code = (error as NSError).code
                if code == FirestoreErrorCode.permissionDenied.rawValue {
                    return .denied
                }
                return .unavailable(SocialErrorMessage.diagnosticDetail(error))
            }
        }
        let elapsed = milliseconds(since: started)

        switch outcome {
        case .written(let verified):
            return FirebaseCheckResult(
                title: "Write Round-Trip",
                status: verified ? .passed : .failed,
                detail: verified
                    ? "Wrote, read back and removed a temporary marker document — rules, App Check and writes are working."
                    : "The write returned without error but the document could not be read back.",
                group: .firestore,
                durationMs: elapsed
            )
        case .denied:
            return FirebaseCheckResult(
                title: "Write Round-Trip",
                status: .failed,
                detail: "Permission denied writing \(checkDiagnosticsCollection)/{uid}. Deploy firestore.rules so the owner-only diagnostics rule is active, and check App Check enforcement.",
                group: .firestore,
                durationMs: elapsed
            )
        case .unavailable(let message):
            return FirebaseCheckResult(
                title: "Write Round-Trip",
                status: .failed,
                detail: "Write failed: \(message)",
                group: .firestore,
                durationMs: elapsed
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "Write Round-Trip",
                status: .failed,
                detail: "No write confirmation after \(Int(checkFirestoreTimeout)) seconds (timed out).",
                group: .firestore,
                durationMs: elapsed
            )
        }
    }

    // MARK: - Helpers

    private static func milliseconds(since start: Date) -> Int {
        max(1, Int(Date().timeIntervalSince(start) * 1000))
    }

    /// Runs `operation`, returning `fallback` if it has not finished within `seconds`.
    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        fallback: T,
        operation: @escaping @Sendable () async -> T
    ) async -> T {
        await withTaskGroup(of: T.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return fallback
            }
            let first = await group.next() ?? fallback
            group.cancelAll()
            return first
        }
    }
}

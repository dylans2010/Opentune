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

/// One row of the in-app Firebase connectivity report.
public struct FirebaseCheckResult: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let status: FirebaseCheckStatus
    public let detail: String

    public init(title: String, status: FirebaseCheckStatus, detail: String) {
        self.id = title
        self.title = title
        self.status = status
        self.detail = detail
    }
}

/// Documents read by the Firestore probe. Backed by the read-only `_health/{docId}`
/// rule in `firestore.rules`; a missing document still proves read access.
private let checkHealthCollection = "_health"
private let checkHealthDocument = "ping"
private let checkDatabaseTimeout: TimeInterval = 8
private let checkFirestoreTimeout: TimeInterval = 10

/// Runs the Firebase services this app actually depends on and reports whether each one
/// can be reached from the current build. Every probe is bounded by a timeout so the
/// debug button can never hang, and every probe is wrapped so an unconfigured Firebase
/// reports `.skipped` instead of trapping.
///
/// The report never includes credentials, tokens, the API key, or project secrets.
@MainActor
public enum FirebaseConnectionCheck {

    /// Runs every probe and returns the report in display order.
    public static func run() async -> [FirebaseCheckResult] {
        var results: [FirebaseCheckResult] = [configurationResult()]
        results.append(authResult())

        guard FirebaseApp.app() != nil else {
            let reason = "Firebase is not initialized, so network probes were skipped."
            results.append(FirebaseCheckResult(title: "Realtime Database", status: .skipped, detail: reason))
            results.append(FirebaseCheckResult(title: "Cloud Firestore", status: .skipped, detail: reason))
            results.append(appCheckResult(configured: false))
            return results
        }

        results.append(await databaseResult())
        results.append(await firestoreResult())
        results.append(appCheckResult(configured: true))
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
            detail: detail
        )
    }

    private static func authResult() -> FirebaseCheckResult {
        guard FirebaseApp.app() != nil else {
            return FirebaseCheckResult(
                title: "Firebase Authentication",
                status: .skipped,
                detail: "Firebase is not initialized."
            )
        }

        let user = Auth.auth().currentUser
        if let user {
            let anonymous = user.isAnonymous
            let masked = user.uid.count > 6 ? "…\(user.uid.suffix(4))" : user.uid
            return FirebaseCheckResult(
                title: "Firebase Authentication",
                status: .passed,
                detail: anonymous
                    ? "Signed in anonymously (uid \(masked))."
                    : "Signed in as a full account (uid \(masked))."
            )
        }

        return FirebaseCheckResult(
            title: "Firebase Authentication",
            status: .passed,
            detail: "Auth is available but nobody is signed in."
        )
    }

    private static func appCheckResult(configured: Bool) -> FirebaseCheckResult {
        guard configured else {
            return FirebaseCheckResult(
                title: "App Check",
                status: .skipped,
                detail: "Firebase is not initialized."
            )
        }

        #if DEBUG
        return FirebaseCheckResult(
            title: "App Check",
            status: .passed,
            detail: "Debug provider is installed. Register the debug token in the Firebase console if App Check enforcement rejects requests."
        )
        #else
        return FirebaseCheckResult(
            title: "App Check",
            status: .passed,
            detail: "App Attest provider is installed."
        )
        #endif
    }

    // MARK: - Realtime Database

    private static func databaseResult() async -> FirebaseCheckResult {
        let connected = await withTaskGroup(of: Bool?.self) { group -> Bool? in
            group.addTask {
                await withCheckedContinuation { (continuation: CheckedContinuation<Bool?, Never>) in
                    let reference = Database.database().reference(withPath: ".info/connected")
                    reference.observeSingleEvent(of: .value) { snapshot in
                        continuation.resume(returning: snapshot.value as? Bool ?? false)
                    } withCancel: { _ in
                        continuation.resume(returning: nil)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(checkDatabaseTimeout))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        switch connected {
        case true?:
            return FirebaseCheckResult(
                title: "Realtime Database",
                status: .passed,
                detail: "Connected — the database socket is open."
            )
        case false?:
            return FirebaseCheckResult(
                title: "Realtime Database",
                status: .failed,
                detail: "Not connected — the database reported an offline socket. Check network access and the database URL in GoogleService-Info.plist."
            )
        case nil:
            return FirebaseCheckResult(
                title: "Realtime Database",
                status: .failed,
                detail: "No connection state after \(Int(checkDatabaseTimeout)) seconds (timed out)."
            )
        }
    }

    // MARK: - Cloud Firestore

    private static func firestoreResult() async -> FirebaseCheckResult {
        enum Outcome: Sendable {
            case readable(exists: Bool)
            case denied
            case unavailable(String)
            case timedOut
        }

        let outcome = await withTaskGroup(of: Outcome.self) { group -> Outcome in
            group.addTask {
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
                    let message = error.localizedDescription
                    return .unavailable(message)
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(checkFirestoreTimeout))
                return .timedOut
            }
            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }

        switch outcome {
        case .readable(let exists):
            return FirebaseCheckResult(
                title: "Cloud Firestore",
                status: .passed,
                detail: exists
                    ? "Read succeeded (\(checkHealthCollection)/\(checkHealthDocument) exists)."
                    : "Read succeeded (no \(checkHealthCollection)/\(checkHealthDocument) document yet)."
            )
        case .denied:
            return FirebaseCheckResult(
                title: "Cloud Firestore",
                status: .failed,
                detail: "Permission denied. Deploy firestore.rules so the read-only \(checkHealthCollection) rule is active, and sign in if the rule requires it."
            )
        case .unavailable(let message):
            return FirebaseCheckResult(
                title: "Cloud Firestore",
                status: .failed,
                detail: "Read failed: \(message)"
            )
        case .timedOut:
            return FirebaseCheckResult(
                title: "Cloud Firestore",
                status: .failed,
                detail: "No response after \(Int(checkFirestoreTimeout)) seconds (timed out)."
            )
        }
    }
}

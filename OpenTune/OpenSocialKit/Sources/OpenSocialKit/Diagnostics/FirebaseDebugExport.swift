import Foundation
#if canImport(FirebaseAuth)
@preconcurrency import FirebaseAuth
#endif
#if canImport(FirebaseCore)
@preconcurrency import FirebaseCore
#endif
#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers
#endif

/// A self-contained, shareable report of the Firebase connectivity run.
///
/// It contains everything the debug screen shows plus the runtime counters and
/// raw SDK error domains/codes for failed probes, never credentials, tokens or
/// full account identifiers.
public struct FirebaseDebugExport: Codable, Sendable {
    public struct Environment: Codable, Sendable {
        public var appName: String
        public var bundleIdentifier: String
        public var appVersion: String
        public var appBuild: String
        public var platform: String
        public var osVersion: String
        public var firebaseConfigured: Bool
        public var firebaseProjectID: String?
        public var authentication: String
        public var uidSuffix: String?
    }

    public struct Check: Codable, Sendable {
        public var title: String
        public var group: String
        public var status: String
        public var detail: String
        public var durationMs: Int?
    }

    public struct Runtime: Codable, Sendable {
        public var configurationState: String
        public var firestoreReads: Int64
        public var firestoreWrites: Int64
        public var realtimeReads: Int64
        public var realtimeWrites: Int64
        public var activeListeners: Int
        public var activeListenerScopes: [String: Int]
        public var lastSyncDriftMs: Double?
        public var maxObservedSyncDriftMs: Double
        public var averageSyncDriftMs: Double?
        public var syncDriftSamples: Int
        public var capturedAt: Date
    }

    public var schemaVersion: Int
    public var exportedAt: Date
    public var environment: Environment
    public var checks: [Check]
    /// Failed probes only, repeated at the top so API issues are easy to find.
    public var issues: [Check]
    public var runtime: Runtime?

    public init(
        results: [FirebaseCheckResult],
        diagnostics: SocialDiagnosticsSnapshot?,
        bundle: Bundle = .main
    ) {
        self.schemaVersion = 1
        self.exportedAt = Date()

        let info = ProcessInfo.processInfo
        let configured = FirebaseApp.app() != nil
        let currentUser = Auth.auth().currentUser
        let authentication: String
        if let currentUser {
            authentication = currentUser.isAnonymous ? "anonymous" : "signed-in"
        } else {
            authentication = "signed-out"
        }

        self.environment = Environment(
            appName: (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "OpenTune",
            bundleIdentifier: bundle.bundleIdentifier ?? "unknown",
            appVersion: (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "unknown",
            appBuild: (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown",
            platform: Self.platformName,
            osVersion: info.operatingSystemVersionString,
            firebaseConfigured: configured,
            firebaseProjectID: FirebaseApp.app()?.options.projectID,
            authentication: authentication,
            uidSuffix: currentUser.map { String($0.uid.suffix(4)) }
        )

        self.checks = results.map {
            Check(
                title: $0.title,
                group: $0.group.rawValue,
                status: $0.status.rawValue,
                detail: $0.detail,
                durationMs: $0.durationMs
            )
        }
        self.issues = checks.filter { $0.status == FirebaseCheckStatus.failed.rawValue }

        self.runtime = diagnostics.map {
            Runtime(
                configurationState: $0.configurationStateDescription,
                firestoreReads: $0.firestoreReads,
                firestoreWrites: $0.firestoreWrites,
                realtimeReads: $0.rtdbReads,
                realtimeWrites: $0.rtdbWrites,
                activeListeners: $0.activeListenerCount,
                activeListenerScopes: $0.activeListenerScopes,
                lastSyncDriftMs: $0.lastSyncDriftMs,
                maxObservedSyncDriftMs: $0.maxObservedSyncDriftMs,
                averageSyncDriftMs: $0.averageSyncDriftMs,
                syncDriftSamples: $0.syncDriftSampleCount,
                capturedAt: $0.capturedAt
            )
        }
    }

    /// Pretty-printed JSON, stable enough to attach to a bug report.
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public var suggestedFileName: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "OpenTune-Firebase-Debug-\(formatter.string(from: exportedAt))"
    }

    private static var platformName: String {
        #if os(macOS)
        return "macOS"
        #elseif os(visionOS)
        return "visionOS"
        #elseif os(iOS)
        return "iOS"
        #else
        return "unknown"
        #endif
    }
}

#if canImport(SwiftUI)
/// File wrapper used by both apps' “Export” buttons.
public struct FirebaseDebugReportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json] }
    public static var writableContentTypes: [UTType] { [.json] }

    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

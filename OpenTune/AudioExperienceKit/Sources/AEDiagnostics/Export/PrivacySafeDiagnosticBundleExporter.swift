import Foundation
import AEFoundation

// Diagnostics are exported as a **directory bundle**, not a ZIP archive. Foundation's public API
// on all supported platforms has no archive writer, and writing a "zip" that is really a directory
// would be misleading. Every file inside is JSON or JSON Lines, so the bundle is inspectable with
// any text editor and can be compressed by the host if it wishes.

public struct AEDiagnosticBundleFile: Codable, Sendable, Hashable {
    public var name: String
    public var byteCount: Int
    public var sha256: String

    public init(name: String, byteCount: Int, sha256: String) {
        self.name = name
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

public struct AEDiagnosticBundleManifest: Codable, Sendable, Hashable {
    public var formatVersion: Int
    public var createdAt: Date
    public var sdkVersion: String
    public var containerSpecVersion: String
    public var codecSpecVersion: String
    public var redaction: String
    public var eventCount: Int
    public var files: [AEDiagnosticBundleFile]
    public var note: String

    public init(
        formatVersion: Int = 1,
        createdAt: Date,
        sdkVersion: String,
        containerSpecVersion: String,
        codecSpecVersion: String,
        redaction: String,
        eventCount: Int,
        files: [AEDiagnosticBundleFile],
        note: String = "Directory bundle of JSON diagnostics. Contains no audio, stems, lyrics or user identifiers."
    ) {
        self.formatVersion = formatVersion
        self.createdAt = createdAt
        self.sdkVersion = sdkVersion
        self.containerSpecVersion = containerSpecVersion
        self.codecSpecVersion = codecSpecVersion
        self.redaction = redaction
        self.eventCount = eventCount
        self.files = files
        self.note = note
    }
}

public struct AEDiagnosticBundle: Sendable, Hashable {
    public var directory: URL
    public var manifest: AEDiagnosticBundleManifest

    public init(directory: URL, manifest: AEDiagnosticBundleManifest) {
        self.directory = directory
        self.manifest = manifest
    }
}

/// Writes a privacy-safe diagnostic bundle.
public enum PrivacySafeDiagnosticBundleExporter {
    /// Writes the bundle to `directory`, which must not already exist.
    public static func export(
        to directory: URL,
        events: [AEDiagnosticEvent],
        telemetry: AERealtimeTelemetry? = nil,
        watchdog: AETelemetryDrain? = nil,
        latency: AELatencyHistogram? = nil,
        capabilities: AECapabilityMatrix? = nil,
        storage: AEStorageReport? = nil,
        graph: AEDiagnosticGraphSnapshot? = nil,
        system: AEDiagnosticSystemInfo = .current(),
        redaction: AEDiagnosticRedactionPolicy = .default,
        now: Date = Date()
    ) throws(AEError) -> AEDiagnosticBundle {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: directory.path) else {
            throw AEError(
                code: .invalidArgument,
                message: "The diagnostic bundle destination already exists; refusing to overwrite it.",
                context: ["destination": "<path>"]
            )
        }

        let parent = directory.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(
            ".ae-diagnostics-\(UUID().uuidString)",
            isDirectory: true
        )
        do {
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            throw AEError(code: .ioFailure, message: "Unable to create the diagnostic staging directory.")
        }

        do {
            let redactedEvents = events.map { redaction.redact($0) }
            var files: [AEDiagnosticBundleFile] = []

            files.append(
                try write(
                    name: "events.jsonl",
                    data: try jsonLines(redactedEvents),
                    in: staging
                )
            )
            files.append(
                try write(
                    name: "system.json",
                    data: try prettyJSON(system),
                    in: staging
                )
            )
            files.append(
                try write(
                    name: "storage.json",
                    data: try prettyJSON(storage ?? AEStorageReport()),
                    in: staging
                )
            )
            files.append(
                try write(
                    name: "telemetry.json",
                    data: try prettyJSON(TelemetryDocument(telemetry: telemetry, watchdog: watchdog)),
                    in: staging
                )
            )
            files.append(
                try write(
                    name: "latency.json",
                    data: try prettyJSON(LatencyDocument(histogram: latency)),
                    in: staging
                )
            )
            let audit = AECapabilityAuditFormatter.audit(capabilities ?? AECapabilityMatrix())
            files.append(
                try write(
                    name: "capabilities.json",
                    data: try prettyJSON(audit),
                    in: staging
                )
            )
            if let graph {
                files.append(
                    try write(
                        name: "graph.json",
                        data: try prettyJSON(graph),
                        in: staging
                    )
                )
            }

            let manifest = AEDiagnosticBundleManifest(
                createdAt: now,
                sdkVersion: AEVersionInfo.sdkVersion,
                containerSpecVersion: AEVersionInfo.containerSpecVersion,
                codecSpecVersion: AEVersionInfo.codecSpecVersion,
                redaction: redaction.summary,
                eventCount: redactedEvents.count,
                files: files.sorted { $0.name < $1.name }
            )
            files.append(try write(name: "manifest.json", data: try prettyJSON(manifest), in: staging))

            try manager.moveItem(at: staging, to: directory)
            return AEDiagnosticBundle(directory: directory, manifest: manifest)
        } catch let error as AEError {
            try? manager.removeItem(at: staging)
            throw error
        } catch {
            try? manager.removeItem(at: staging)
            throw AEError(
                code: .ioFailure,
                message: "Unable to write the diagnostic bundle.",
                context: ["reason": "\(error)"]
            )
        }
    }

    // MARK: Documents

    private struct TelemetryDocument: Codable {
        var telemetry: AERealtimeTelemetry?
        var watchdog: AETelemetryDrain?
    }

    private struct LatencyDocument: Codable {
        var histogram: AELatencyHistogram?
        var summary: String?
    }

    // MARK: Encoding

    private static func write(name: String, data: Data, in directory: URL) throws(AEError) -> AEDiagnosticBundleFile {
        let url = directory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            throw AEError(code: .ioFailure, message: "Unable to write \(name) into the diagnostic bundle.")
        }
        return AEDiagnosticBundleFile(
            name: name,
            byteCount: data.count,
            sha256: AESHA256.hexDigest(data)
        )
    }

    private static func prettyJSON<T: Encodable>(_ value: T) throws(AEError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            return try encoder.encode(value)
        } catch {
            throw AEError(
                code: .internalFailure,
                message: "Unable to encode a diagnostics document.",
                context: ["reason": "\(error)"]
            )
        }
    }

    private static func jsonLines(_ events: [AEDiagnosticEvent]) throws(AEError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var output = Data()
        for event in events {
            do {
                let line = try encoder.encode(event)
                output.append(line)
                output.append(0x0A)
            } catch {
                throw AEError(
                    code: .internalFailure,
                    message: "Unable to encode a diagnostic event.",
                    context: ["reason": "\(error)"]
                )
            }
        }
        return output
    }
}

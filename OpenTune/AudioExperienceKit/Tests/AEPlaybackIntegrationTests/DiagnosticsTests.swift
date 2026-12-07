import XCTest
import Foundation

// `AEDiagnostics` is a separate library target. The integration test target only declares this
// dependency once the package manifest lists it; until then the suite compiles to nothing so the
// rest of the integration tests still run.
#if canImport(AEDiagnostics)
import AEDiagnostics
import AEFoundation

final class DiagnosticsTests: XCTestCase {

    func testLatencyHistogramPercentiles() {
        var histogram = AELatencyHistogram()
        for value in 1...100 { histogram.record(Double(value)) }
        XCTAssertEqual(histogram.totalCount, 100)
        XCTAssertEqual(histogram.maximumObserved, 100, accuracy: 0.0001)
        XCTAssertEqual(histogram.mean ?? 0, 50.5, accuracy: 0.0001)

        let p50 = try! XCTUnwrap(histogram.percentile(0.50))
        let p95 = try! XCTUnwrap(histogram.percentile(0.95))
        XCTAssertEqual(p50, 50, accuracy: 2)
        XCTAssertEqual(p95, 95, accuracy: 3)
        XCTAssertLessThanOrEqual(p95, histogram.maximumObserved)
    }

    func testEmptyHistogramHasNoPercentiles() {
        let histogram = AELatencyHistogram()
        XCTAssertNil(histogram.percentile(0.5))
        XCTAssertNil(histogram.mean)
        XCTAssertEqual(histogram.summary(), "no render samples")
    }

    func testRedactionRemovesHomeDirectoryAndFileNames() {
        let policy = AEDiagnosticRedactionPolicy(userHomeDirectory: "/Users/alice")
        let event = AEDiagnosticEvent(
            level: .error,
            subsystem: "test",
            message: "Failed to open /Users/alice/Music/Private Song.flac",
            fields: ["filePath": "/Users/alice/Music/Private Song.wav", "count": "3"]
        )
        let redacted = policy.redact(event)
        XCTAssertFalse(redacted.message.contains("alice"))
        XCTAssertFalse(redacted.message.contains("Private Song"))
        XCTAssertFalse(redacted.message.lowercased().contains(".flac"))
        XCTAssertEqual(redacted.fields["filePath"], "<redacted>")
        XCTAssertEqual(redacted.fields["count"], "3")
    }

    func testRedactionOnLinuxStylePath() {
        let policy = AEDiagnosticRedactionPolicy(userHomeDirectory: nil)
        let text = policy.redact("Loading /home/bob/Audio/track.aiff")
        XCTAssertFalse(text.contains("bob"))
        XCTAssertFalse(text.lowercased().contains("track.aiff"))
    }

    func testEventBufferIsBoundedAndOrdered() async {
        let center = AEDiagnosticsCenter(eventCapacity: 4)
        for index in 0..<10 {
            await center.record(level: .info, subsystem: "test", message: "event-\(index)")
        }
        let count = await center.eventCount()
        XCTAssertEqual(count, 4)
        let events = await center.recentEvents(limit: 10)
        XCTAssertEqual(events.map(\.message), ["event-6", "event-7", "event-8", "event-9"])
    }

    func testCapabilityAuditNeverClaimsUnsupportedCapabilities() {
        var matrix = AECapabilityMatrix()
        matrix.decodeAELC = true
        matrix.decodeFLAC = false
        matrix.headTracking = false
        matrix.nativeStems = false
        matrix.limitations = ["No bundled HRTF dataset."]

        let audit = AECapabilityAuditFormatter.audit(matrix)
        XCTAssertTrue(audit.supported.contains("AELC decode"))
        XCTAssertTrue(audit.unsupported.contains("FLAC decode"))
        XCTAssertTrue(audit.unsupported.contains("Head tracking"))
        XCTAssertEqual(audit.entries.count, 21)
        XCTAssertEqual(audit.limitations, ["No bundled HRTF dataset."])
        XCTAssertTrue(audit.text.contains("✗ FLAC decode"))
        XCTAssertFalse(audit.text.contains("✓ FLAC decode"))
    }

    func testTelemetryDrainStoresBoundedSnapshots() async {
        let center = AEDiagnosticsCenter(eventCapacity: 8, snapshotCapacity: 3)
        for value in [100.0, 200.0, 300.0, 400.0] {
            await center.record(snapshot: AERealtimeTelemetry(renderTimeMicroseconds: value, budgetMicroseconds: 1_000))
        }
        let latest = await center.telemetry()
        XCTAssertEqual(latest?.renderTimeMicroseconds, 400)
        let histogram = await center.latencyHistogram()
        XCTAssertEqual(histogram.totalCount, 3)
        let drain = await center.drainTelemetry()
        XCTAssertGreaterThanOrEqual(drain.watchdogViolations, 0)
    }

    func testActiveGraphDumper() throws {
        let snapshot = AEDiagnosticGraphSnapshot(
            sampleRate: 48_000,
            maximumBlockFrames: 256,
            nodes: [
                AEDiagnosticGraphNode(id: "in", name: "Source", kind: "source"),
                AEDiagnosticGraphNode(id: "eq", name: "Parametric EQ", kind: "biquad", latencyFrames: 12),
                AEDiagnosticGraphNode(id: "lim", name: "Limiter", kind: "limiter", latencyFrames: 144),
            ],
            edges: [AEDiagnosticGraphEdge(from: "in", to: "eq"), AEDiagnosticGraphEdge(from: "eq", to: "lim")]
        )
        XCTAssertEqual(snapshot.totalLatencyFrames, 156)
        let text = AEActiveGraphDumper.humanReadable(snapshot)
        XCTAssertTrue(text.contains("Parametric EQ"))
        XCTAssertTrue(text.contains("in → eq"))

        let data = try AEActiveGraphDumper.json(snapshot)
        let decoded = try JSONDecoder().decode(AEDiagnosticGraphSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
    }

    func testPrivacySafeBundleContainsOnlyJSONAndRedacts() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ae-diagnostics-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let policy = AEDiagnosticRedactionPolicy(userHomeDirectory: "/Users/alice")
        let exportDirectory = directory.appendingPathComponent("bundle", isDirectory: true)
        let bundle = try PrivacySafeDiagnosticBundleExporter.export(
            to: exportDirectory,
            events: [
                AEDiagnosticEvent(
                    level: .warning,
                    subsystem: "playback",
                    message: "Could not open /Users/alice/Music/Secret Take.wav",
                    fields: ["file": "Secret Take.wav"]
                )
            ],
            telemetry: AERealtimeTelemetry(renderTimeMicroseconds: 120, budgetMicroseconds: 5_333),
            capabilities: AECapabilityMatrix(),
            storage: AEStorageReport(analysisBytes: 1_024),
            redaction: policy
        )

        let contents = try FileManager.default.contentsOfDirectory(
            at: bundle.directory,
            includingPropertiesForKeys: nil
        )
        let names = Set(contents.map(\.lastPathComponent))
        XCTAssertTrue(names.contains("manifest.json"))
        XCTAssertTrue(names.contains("events.jsonl"))
        XCTAssertTrue(names.contains("system.json"))

        for url in contents {
            let ext = url.pathExtension.lowercased()
            XCTAssertTrue(ext == "json" || ext == "jsonl", "Unexpected file in bundle: \(url.lastPathComponent)")
        }

        for url in contents {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains("alice"), "Home path leaked into \(url.lastPathComponent)")
            XCTAssertFalse(text.contains("Secret Take"), "File name leaked into \(url.lastPathComponent)")
        }

        XCTAssertEqual(bundle.manifest.eventCount, 1)
        XCTAssertGreaterThan(bundle.manifest.files.count, 3)
        for file in bundle.manifest.files where file.name != "manifest.json" {
            let data = try Data(contentsOf: bundle.directory.appendingPathComponent(file.name))
            XCTAssertEqual(data.count, file.byteCount)
            XCTAssertEqual(AESHA256.hexDigest(data), file.sha256)
        }

        // Refuses to overwrite an existing destination.
        XCTAssertThrowsError(
            try PrivacySafeDiagnosticBundleExporter.export(to: bundle.directory, events: [])
        )
    }
}
#endif

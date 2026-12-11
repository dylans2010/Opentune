import XCTest
@testable import MusicIntelligenceKit

/// Static audit of the package sources. This is evidence, not a claim: the test
/// reads the files on disk and fails if a networking or cloud SDK appears.
final class PrivacyAuditTests: XCTestCase {
    private static let forbidden = [
        "URLSession", "URLRequest", "NWConnection", "Network.framework",
        "FirebaseAnalytics", "Firestore", "CloudKit", "CKContainer",
        "TelemetryDeck", "Supabase", "Mixpanel", "Amplitude", "Sentry",
        "dispatch_async",  // networking callbacks are not expected here
    ]

    func testSourcesContainNoNetworkingOrCloudAPI() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Tests/MusicIntelligenceKitTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // package root
            .appendingPathComponent("Sources")

        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return XCTFail("cannot enumerate \(root.path)")
        }
        var scanned = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true else { continue }
            guard ["swift", "c", "cpp", "h", "hpp", "mm"].contains(url.pathExtension) else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            scanned += 1
            for token in Self.forbidden {
                XCTAssertFalse(
                    text.contains(token),
                    "\(url.lastPathComponent) contains \(token); the intelligence kit must stay offline"
                )
            }
        }
        XCTAssertGreaterThan(scanned, 10, "expected to scan the whole package")
    }

    func testPrivacyPolicyDropsPrivateAndPausedEvents() {
        var policy = IntelligencePrivacyPolicy()
        let event = MIEvent.interaction(.liked, item: MIMusicItem(id: "1", title: "T", artist: "A"))
        XCTAssertTrue(policy.admits(event))

        policy.isLearningPaused = true
        XCTAssertFalse(policy.admits(event))

        policy = IntelligencePrivacyPolicy()
        policy.isPrivateSession = true
        XCTAssertFalse(policy.admits(event))

        policy = IntelligencePrivacyPolicy()
        var privateEvent = event
        privateEvent.context.isPrivateSession = true
        XCTAssertFalse(policy.admits(privateEvent))
    }

    func testRedactionRejectsPersonalLookingText() {
        XCTAssertNil(MIRedaction.sanitizeQuery("me@example.com"))
        XCTAssertNil(MIRedaction.sanitizeQuery("https://example.com"))
        XCTAssertNil(MIRedaction.sanitizeQuery("+44 7911 123456"))
        XCTAssertNil(MIRedaction.sanitizeQuery("\n"))
        XCTAssertEqual(MIRedaction.sanitizeQuery("  radiohead   ok computer "), "radiohead ok computer")
        XCTAssertEqual(MIRedaction.sanitizeQuery(String(repeating: "a", count: 400))?.count, 120)
    }
}

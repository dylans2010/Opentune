import XCTest
@testable import OpenTunesCloudKit

final class AccountIdentityTests: XCTestCase {
    func testOpenTunesUserIDValidatesPrefixAndUUID() throws {
        let raw = "otu_" + UUID().uuidString.lowercased()
        XCTAssertTrue(OpenTunesUserID.isValid(raw))
        XCTAssertNoThrow(try OpenTunesUserID(validating: raw))
        XCTAssertFalse(OpenTunesUserID.isValid("user@example.com"))
        XCTAssertThrowsError(try OpenTunesUserID(validating: "otu_not-a-uuid"))
    }

    func testIdentifierRoundTripsThroughJSONWithoutChanging() throws {
        let id = try OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())
        let data = try CloudCoding.encode(["id": id.rawValue])
        _ = data
        let encoded = try CloudCoding.encode(id)
        let decoded = try CloudCoding.decode(OpenTunesUserID.self, from: encoded)
        XCTAssertEqual(id, decoded)
        XCTAssertEqual(id.rawValue, decoded.rawValue)
    }

    func testGeneratedDeviceIDsAreUniqueAndValid() {
        let one = DeviceID.generate()
        let two = DeviceID.generate()
        XCTAssertNotEqual(one, two)
        XCTAssertTrue(DeviceID.isValid(one.rawValue))
    }

    func testFirebaseUIDRejectsForbiddenCharacters() throws {
        XCTAssertThrowsError(try FirebaseUID(validating: "a/b"))
        XCTAssertThrowsError(try FirebaseUID(validating: ""))
        XCTAssertNoThrow(try FirebaseUID(validating: "abc123XYZ"))
    }

    func testSessionIDRequiresPrefix() {
        XCTAssertTrue(SessionID.isValid("ses_" + UUID().uuidString.lowercased()))
        XCTAssertFalse(SessionID.isValid(UUID().uuidString))
    }

    func testIdentityNormalizesEmailButKeepsItOutOfIdentityKeys() throws {
        let identity = AccountIdentity(
            openTunesUserID: try OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased()),
            auth0SubjectID: try Auth0SubjectID(validating: "auth0|123"),
            firebaseUID: try FirebaseUID(validating: "firebase-uid"),
            email: "  Listener@Example.COM ",
            emailVerified: true
        )
        XCTAssertEqual(identity.email, "listener@example.com")
        // The permanent identity is unaffected by the contact address.
        XCTAssertTrue(identity.openTunesUserID.rawValue.hasPrefix("otu_"))
    }

    func testEmailIsNotAValidAccountIdentifier() {
        XCTAssertThrowsError(try OpenTunesUserID(validating: "listener@example.com"))
        XCTAssertEqual(AccountIdentity.normalizedEmail("not-an-email"), nil)
    }
}

final class SettingsMergeTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())
    private let deviceA = DeviceID.generate()
    private let deviceB = DeviceID.generate()
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    func testUnrelatedChangesOnTwoDevicesBothSurvive() {
        var local = SettingsDocument()
        local.setValue(.bool(true), for: "player.keepPitch", deviceID: deviceA, at: base)

        var remote = SettingsDocument()
        remote.setValue(.string("dark"), for: "appearance.colorScheme", deviceID: deviceB, at: base.addingTimeInterval(1))

        let merged = SettingsMergeEngine.merge(local: local, remote: remote)
        XCTAssertEqual(merged.values["player.keepPitch"], .bool(true))
        XCTAssertEqual(merged.values["appearance.colorScheme"], .string("dark"))
    }

    func testNewerFieldRevisionWins() {
        var local = SettingsDocument()
        local.setValue(.double(1.25), for: "player.speed", deviceID: deviceA, at: base)
        local.setValue(.double(1.5), for: "player.speed", deviceID: deviceA, at: base.addingTimeInterval(2))

        var remote = SettingsDocument()
        remote.setValue(.double(0.75), for: "player.speed", deviceID: deviceB, at: base.addingTimeInterval(1))

        let merged = SettingsMergeEngine.merge(local: local, remote: remote)
        XCTAssertEqual(merged.values["player.speed"], .double(1.5))
    }

    func testEqualRevisionsAreDeterministicAcrossDevices() {
        var a = SettingsDocument()
        a.setValue(.string("first"), for: "appearance.font", deviceID: deviceA, at: base)
        var b = SettingsDocument()
        b.setValue(.string("second"), for: "appearance.font", deviceID: deviceB, at: base)

        let ab = SettingsMergeEngine.merge(local: a, remote: b)
        let ba = SettingsMergeEngine.merge(local: b, remote: a)
        XCTAssertEqual(ab.values["appearance.font"], ba.values["appearance.font"])
    }

    func testTombstonePreventsResurrection() {
        var local = SettingsDocument()
        local.setValue(.string("old"), for: "appearance.accent", deviceID: deviceA, at: base)
        local.deleteValue(for: "appearance.accent", deviceID: deviceA, at: base.addingTimeInterval(5))

        // A stale device still carries the old value with a lower revision.
        var stale = SettingsDocument()
        stale.values["appearance.accent"] = .string("old")
        stale.fieldRevisions["appearance.accent"] = 1
        stale.fieldUpdatedAt["appearance.accent"] = base

        let merged = SettingsMergeEngine.merge(local: local, remote: stale)
        XCTAssertNil(merged.values["appearance.accent"])
        XCTAssertNotNil(merged.tombstones["appearance.accent"])
    }

    func testUnknownSettingsFromNewerVersionArePreserved() {
        var local = SettingsDocument()
        local.unknownValues["future.setting"] = .string("kept")

        var remote = SettingsDocument()
        remote.unknownValues["future.other"] = .bool(true)

        let merged = SettingsMergeEngine.merge(local: local, remote: remote)
        XCTAssertEqual(merged.unknownValues["future.setting"], .string("kept"))
        XCTAssertEqual(merged.unknownValues["future.other"], .bool(true))
    }

    func testDeviceScopedAndInvalidValuesAreNeverUploaded() {
        var document = SettingsDocument()
        document.setValue(.string("device-output"), for: "audio.outputDeviceID", deviceID: deviceA)
        document.setValue(.double(3.0), for: "player.speed", deviceID: deviceA) // outside 0.5...2.0
        document.setValue(.bool(true), for: "player.keepPitch", deviceID: deviceA)

        let sanitized = SettingsMergeEngine.sanitizeForCloud(
            document,
            registry: SettingsRegistry(),
            platform: .iOS
        )
        XCTAssertNil(sanitized.values["audio.outputDeviceID"])
        XCTAssertNil(sanitized.values["player.speed"])
        XCTAssertEqual(sanitized.values["player.keepPitch"], .bool(true))
    }

    func testClassificationSeparatesKnownAndUnknownKeys() {
        let registry = SettingsRegistry()
        let (known, unknown) = SettingsMergeEngine.classify(
            values: ["player.speed": .double(1), "future.key": .bool(true)],
            registry: registry
        )
        XCTAssertEqual(known["player.speed"], .double(1))
        XCTAssertEqual(unknown["future.key"], .bool(true))
    }

    func testSettingsDocumentRoundTripsUnknownKeys() throws {
        var document = SettingsDocument()
        document.unknownValues["future.key"] = .string("value")
        document.setValue(.int(3), for: "player.defaultSleepMinutes", deviceID: deviceA)

        let data = try CloudCoding.encode(document)
        let decoded = try CloudCoding.decode(SettingsDocument.self, from: data)
        XCTAssertEqual(decoded.unknownValues["future.key"], .string("value"))
        XCTAssertEqual(decoded.values["player.defaultSleepMinutes"], .int(3))
    }
}

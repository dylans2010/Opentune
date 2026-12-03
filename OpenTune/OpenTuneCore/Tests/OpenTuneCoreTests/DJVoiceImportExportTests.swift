import Foundation
import Testing
@testable import OpenTuneCore

// DJVoice import/export tests (slice E, 2026-12-03; reconciled to the landed
// DJVoiceProfileManager.swift the same day).
//
// Landed API (verified by reading the source):
// - `exportProfile(_ id: UUID) throws -> Data` — the envelope is NESTED:
//   {"schemaVersion": 1, "kind": "opentune.djvoice.profile",
//    "profile": {…DJVoiceProfile…}}.
// - `importProfile(_ data: Data) throws -> DJVoiceProfile` (no `from:`
//   label). Strict validation: schemaVersion must be 1, kind must match,
//   the nested profile must carry a non-empty name and a known voiceId.
// - `DJVoiceProfileImportError` is NOT Equatable, so these tests catch and
//   pattern-match the error instead of `#expect(throws: <value>)`.
//   Cases: .invalidData, .unsupportedSchemaVersion(Int), .wrongKind(String?),
//   .missingField(String), .unknownVoice(id:fallbackVoiceId:).
// - Out-of-range numbers are CLAMPED by the profile decoder on import.
// - An imported profile whose id already exists gets a FRESH id, and its
//   updatedAt is stamped at import time — round-trip comparisons below
//   compare fields, not whole-profile equality.
// - The manager is @MainActor and persists to disk, so every test here is
//   @MainActor + .serialized (shared on-disk store).

@Suite(.serialized)
@MainActor
struct DJVoiceImportExportTests {
    private func exportedJSON(_ data: Data) throws -> [String: Any] {
        let raw = try JSONSerialization.jsonObject(with: data)
        return try #require(raw as? [String: Any])
    }

    private func profileJSON(_ object: [String: Any]) throws -> [String: Any] {
        try #require(object["profile"] as? [String: Any])
    }

    private func importError(from data: Data, using manager: DJVoiceProfileManager) -> DJVoiceProfileImportError? {
        do {
            _ = try manager.importProfile(data)
            return nil
        } catch let error as DJVoiceProfileImportError {
            return error
        } catch {
            Issue.record("Expected a DJVoiceProfileImportError, got \(error)")
            return nil
        }
    }

    private func importJSON(_ json: String) -> Data { Data(json.utf8) }

    @Test func djVoiceExportProducesVersionedEnvelope() throws {
        let manager = DJVoiceProfileManager()
        let profile = manager.createProfile(named: "Exported", basedOn: DJVoiceProfile(name: "Base", voiceId: "bf_emma"))
        let object = try exportedJSON(manager.exportProfile(profile.id))
        #expect(object["schemaVersion"] as? Int == 1)
        #expect(object["kind"] as? String == "opentune.djvoice.profile")
        let exported = try profileJSON(object)
        #expect(exported["name"] as? String == "Exported")
        #expect(exported["voiceId"] as? String == "bf_emma")
        #expect(exported["id"] as? String == profile.id.uuidString)
    }

    @Test func djVoiceImportRoundTripsAProfile() throws {
        let manager = DJVoiceProfileManager()
        let profile = DJVoiceProfile(
            name: "Round Trip", voiceId: "am_fenrir", speechRate: 1.25,
            customInstructions: "Keep it warm."
        )
        let stored = manager.createProfile(named: "Round Trip", basedOn: profile)
        let imported = try manager.importProfile(manager.exportProfile(stored.id))
        #expect(imported.name == "Round Trip")
        #expect(imported.voiceId == "am_fenrir")
        #expect(imported.speechRate == 1.25)
        #expect(imported.customInstructions == "Keep it warm.")
        #expect(imported.id != stored.id, "An imported profile whose id already exists gets a fresh id")
        #expect(manager.profiles.contains { $0.id == imported.id }, "Import stores the profile")
    }

    @Test func djVoiceImportRejectsWrongSchemaVersion() throws {
        let manager = DJVoiceProfileManager()
        let body = #""profile":{"id":"\#(UUID().uuidString)","name":"V2","voiceId":"af_heart"}"#
        let v2 = importJSON(#"{"schemaVersion":2,"kind":"opentune.djvoice.profile",\#(body)}"#)
        let error = try #require(importError(from: v2, using: manager))
        guard case .unsupportedSchemaVersion(let version) = error else {
            Issue.record("Expected .unsupportedSchemaVersion, got \(error)")
            return
        }
        #expect(version == 2)
        let v0 = importJSON(#"{"schemaVersion":0,"kind":"opentune.djvoice.profile",\#(body)}"#)
        let oldError = try #require(importError(from: v0, using: manager))
        guard case .unsupportedSchemaVersion(let oldVersion) = oldError else {
            Issue.record("Expected .unsupportedSchemaVersion, got \(oldError)")
            return
        }
        #expect(oldVersion == 0)
    }

    @Test func djVoiceImportRejectsMissingRequiredFields() throws {
        let manager = DJVoiceProfileManager()
        let cases: [(String, String)] = [
            (#"{"kind":"opentune.djvoice.profile","profile":{"name":"No Version","voiceId":"af_heart"}}"#, "schemaVersion"),
            (#"{"schemaVersion":1,"kind":"opentune.djvoice.profile"}"#, "profile"),
            (#"{"schemaVersion":1,"kind":"opentune.djvoice.profile","profile":{"voiceId":"af_heart"}}"#, "name"),
            (#"{"schemaVersion":1,"kind":"opentune.djvoice.profile","profile":{"name":"No Voice"}}"#, "voiceId"),
            (#"{"schemaVersion":1,"kind":"opentune.djvoice.profile","profile":{"name":"","voiceId":"af_heart"}}"#, "name"),
        ]
        for (json, field) in cases {
            let error = try #require(importError(from: importJSON(json), using: manager))
            guard case .missingField(let missing) = error else {
                Issue.record("Expected .missingField for \(json), got \(error)")
                continue
            }
            #expect(missing == field)
        }
    }

    @Test func djVoiceImportRejectsUnknownVoiceIdWithATypedErrorNamingTheVoice() throws {
        let manager = DJVoiceProfileManager()
        let data = importJSON(#"{"schemaVersion":1,"kind":"opentune.djvoice.profile","profile":{"id":"\#(UUID().uuidString)","name":"Bad Voice","voiceId":"xx_nope"}}"#)
        let error = try #require(importError(from: data, using: manager))
        guard case .unknownVoice(let id, let fallback) = error else {
            Issue.record("Expected .unknownVoice, got \(error)")
            return
        }
        #expect(id == "xx_nope")
        #expect(fallback == "af_heart")
        #expect(String(describing: error).contains("xx_nope"), "The import error must name the rejected voice id")
    }

    @Test func djVoiceImportRejectsWrongKind() throws {
        let manager = DJVoiceProfileManager()
        let data = importJSON(#"{"schemaVersion":1,"kind":"opentune.djvoice.playlist","profile":{"name":"Wrong Kind","voiceId":"af_heart"}}"#)
        let error = try #require(importError(from: data, using: manager))
        guard case .wrongKind(let kind) = error else {
            Issue.record("Expected .wrongKind, got \(error)")
            return
        }
        #expect(kind == "opentune.djvoice.playlist")
    }

    @Test func djVoiceImportClampsOutOfRangeValues() throws {
        let manager = DJVoiceProfileManager()
        let data = importJSON(
            #"{"schemaVersion":1,"kind":"opentune.djvoice.profile","profile":{"id":"\#(UUID().uuidString)","name":"Wild","voiceId":"af_heart","speechRate":9,"voiceVolume":5,"processing":{"pitchSemitones":-40,"gainDb":40}}}"#
        )
        let imported = try manager.importProfile(data)
        #expect(imported.speechRate == 2.0)
        #expect(imported.voiceVolume == 1)
        #expect(imported.processing.pitchSemitones == -12)
        #expect(imported.processing.gainDb == 12)
    }

    @Test func djVoiceImportThrowsOnCorruptData() throws {
        let manager = DJVoiceProfileManager()
        for data in [Data("not json".utf8), Data(), Data("[]".utf8)] {
            let error = try #require(importError(from: data, using: manager))
            guard case .invalidData = error else {
                Issue.record("Expected .invalidData, got \(error)")
                continue
            }
        }
    }

    @Test func djVoiceExportNeverCarriesListeningHistoryOrCredentials() throws {
        let manager = DJVoiceProfileManager()
        let profile = manager.createProfile(named: "Clean", basedOn: DJVoiceProfile(name: "Base", voiceId: "af_heart"))
        let exported = String(decoding: try manager.exportProfile(profile.id), as: UTF8.self).lowercased()
        for forbidden in ["password", "token", "apikey", "api_key", "secret", "credential", "history", "listeninghistory", "bearer"] {
            #expect(!exported.contains(forbidden), "Exported profile must never contain \(forbidden)")
        }
    }

    @Test func djVoiceImportIgnoresInjectedHistoryAndCredentialKeys() throws {
        let manager = DJVoiceProfileManager()
        let data = importJSON(
            #"{"schemaVersion":1,"kind":"opentune.djvoice.profile","listeningHistory":[{"song":"x"}],"apiKey":"sk-secret","profile":{"id":"\#(UUID().uuidString)","name":"Injected","voiceId":"af_heart","listeningHistory":[{"song":"x"}],"token":"abc"}}"#
        )
        let imported = try manager.importProfile(data)
        #expect(imported.name == "Injected")
        #expect(imported.voiceId == "af_heart")
        let reExported = String(decoding: try manager.exportProfile(imported.id), as: UTF8.self).lowercased()
        #expect(!reExported.contains("listeninghistory"))
        #expect(!reExported.contains("sk-secret"))
        #expect(!reExported.contains("apikey"))
        #expect(!reExported.contains("abc"))
    }
}

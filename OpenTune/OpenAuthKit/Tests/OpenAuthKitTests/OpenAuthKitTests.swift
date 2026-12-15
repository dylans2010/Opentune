import Foundation
import Testing
@testable import OpenAuthKit

@Suite("OpenAuthConfiguration")
struct OpenAuthConfigurationTests {
    @Test("Accepts valid Domain and ClientId dictionary")
    func acceptsValidDictionary() {
        let dict: [String: Any] = [
            "Domain": "opentunes.us.auth0.com",
            "ClientId": "abc123XYZclientId"
        ]
        #expect(OpenAuthConfiguration.isConfigured(plistDictionary: dict))
    }

    @Test("Rejects missing or empty keys")
    func rejectsMissingOrEmptyKeys() {
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: [:]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: ["Domain": "opentunes.us.auth0.com"]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: ["ClientId": "abc123"]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: ["Domain": "   ", "ClientId": "abc123"]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: ["Domain": "opentunes.us.auth0.com", "ClientId": ""]))
    }

    @Test("Rejects placeholder values and malformed domains")
    func rejectsPlaceholdersAndMalformedDomains() {
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: [
            "Domain": "YOUR_AUTH0_DOMAIN",
            "ClientId": "abc123"
        ]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: [
            "Domain": "opentunes.us.auth0.com",
            "ClientId": "YOUR_AUTH0_CLIENT_ID"
        ]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: [
            "Domain": "<domain>",
            "ClientId": "abc123"
        ]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: [
            "Domain": "https://opentunes.us.auth0.com",
            "ClientId": "abc123"
        ]))
        #expect(!OpenAuthConfiguration.isConfigured(plistDictionary: [
            "Domain": "example.auth0.com",
            "ClientId": "abc123"
        ]))
    }

    @Test("Masks domain without exposing full tenant prefix")
    func masksDomain() {
        #expect(OpenAuthConfiguration.maskedDomain(from: "opentunes.us.auth0.com") == "op***.us.auth0.com")
        #expect(OpenAuthConfiguration.maskedDomain(from: "ab.auth0.com") == "**.auth0.com")
        #expect(OpenAuthConfiguration.maskedDomain(from: "YOUR_AUTH0_DOMAIN") == nil)
    }

    @Test("Unconfigured test bundle returns false and nil masked domain")
    func unconfiguredBundle() {
        #expect(!OpenAuthConfiguration.isConfigured(in: .main))
        #expect(OpenAuthConfiguration.maskedDomain(in: .main) == nil)
    }

    @Test("Social providers default to Apple, Google and GitHub")
    func socialProvidersDefault() {
        #expect(OpenAuthConfiguration.socialProviders(plistDictionary: [:]) == [.apple, .google, .github])
    }

    @Test("Social providers parse identifiers and connection names, skip unknown values")
    func socialProvidersParsing() {
        let dict: [String: Any] = [
            "SocialProviders": ["google", "windowslive", "GITHUB", "  ", "not-a-provider"]
        ]
        #expect(OpenAuthConfiguration.socialProviders(plistDictionary: dict) == [.google, .microsoft, .github])
    }

    @Test("Empty SocialProviders array hides all provider buttons")
    func socialProvidersEmpty() {
        #expect(OpenAuthConfiguration.socialProviders(plistDictionary: ["SocialProviders": []]).isEmpty)
    }
}

@Suite("OpenAuthJWTDecoder")
struct OpenAuthJWTDecoderTests {
    private static func makeJWT(payload: [String: Any]) throws -> String {
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "RS256", "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let header = base64URL(headerData)
        let body = base64URL(payloadData)
        return "\(header).\(body).signature"
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    @Test("Decodes full OpenID Connect user claims")
    func decodesFullClaims() throws {
        let token = try Self.makeJWT(payload: [
            "sub": "auth0|user_12345",
            "email": "listener@opentunes.app",
            "name": "Dylan Listener",
            "nickname": "dylan",
            "picture": "https://cdn.opentunes.app/avatars/dylan.png",
            "email_verified": true
        ])

        let user = try #require(OpenAuthJWTDecoder.decodeUser(from: token))
        #expect(user.id == "auth0|user_12345")
        #expect(user.email == "listener@opentunes.app")
        #expect(user.name == "Dylan Listener")
        #expect(user.nickname == "dylan")
        #expect(user.pictureURL == URL(string: "https://cdn.opentunes.app/avatars/dylan.png"))
        #expect(user.emailVerified == true)
        #expect(user.displayName == "Dylan Listener")
    }

    @Test("Display name falls back through nickname, email prefix, and generic label")
    func displayNameFallbacks() throws {
        let nicknameOnly = OpenAuthUser(id: "auth0|1", email: "user@example.com", name: nil, nickname: "dj_wave")
        #expect(nicknameOnly.displayName == "dj_wave")

        let emailOnly = OpenAuthUser(id: "auth0|2", email: "melody@example.com", name: "  ", nickname: nil)
        #expect(emailOnly.displayName == "melody")

        let idOnly = OpenAuthUser(id: "auth0|3")
        #expect(idOnly.displayName == "Listenify Listener")
    }

    @Test("Provider is read from the sub connection prefix")
    func providerFromSubPrefix() {
        #expect(OpenAuthUser(id: "google-oauth2|108").provider == "google-oauth2")
        #expect(OpenAuthUser(id: "apple|001122").provider == "apple")
        #expect(OpenAuthUser(id: "github|42").provider == "github")
        #expect(OpenAuthUser(id: "auth0|user_1").provider == "auth0")
        #expect(OpenAuthUser(id: "orphan-id").provider == "orphan-id")
    }

    @Test("Rejects malformed JWTs and tokens without sub")
    func rejectsMalformedJWTs() throws {
        #expect(OpenAuthJWTDecoder.decodeUser(from: "") == nil)
        #expect(OpenAuthJWTDecoder.decodeUser(from: "not-a-jwt") == nil)
        #expect(OpenAuthJWTDecoder.decodeUser(from: "only.two") == nil)
        #expect(OpenAuthJWTDecoder.decodeUser(from: "a.!!!invalid_base64!!!.c") == nil)

        let missingSub = try Self.makeJWT(payload: [
            "email": "nosub@opentunes.app",
            "name": "No Sub"
        ])
        #expect(OpenAuthJWTDecoder.decodeUser(from: missingSub) == nil)
    }
}

@Suite("OpenAuthManager")
@MainActor
struct OpenAuthManagerTests {
    @Test("Starts signed out and handles unconfigured bundle without crashing")
    func initialStateAndUnconfiguredHandling() async {
        let manager = OpenAuthManager(bundle: .main)

        #expect(manager.state == .signedOut)
        #expect(manager.currentUser == nil)
        #expect(!manager.isAuthenticated)
        #expect(!manager.isConfigured)
        #expect(manager.lastErrorMessage == nil)

        await manager.restoreSession()
        #expect(manager.state == .signedOut)
        #expect(!manager.isAuthenticated)

        await manager.signIn()
        #expect(manager.state == .signedOut)
        #expect(manager.lastErrorMessage == OpenAuthError.missingConfiguration.localizedDescription)

        manager.lastErrorMessage = nil
        await manager.createAccount()
        #expect(manager.state == .signedOut)
        #expect(manager.lastErrorMessage == OpenAuthError.missingConfiguration.localizedDescription)

        do {
            _ = try await manager.freshIDToken()
            Issue.record("Expected freshIDToken() to throw OpenAuthError.missingConfiguration")
        } catch let error as OpenAuthError {
            #expect(error == .missingConfiguration)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Sign out runs cleanup callback and resets state")
    func signOutRunsCleanupCallback() async {
        let manager = OpenAuthManager(bundle: .main)
        let cleanupRecorder = CleanupRecorder()

        manager.onSignOutCleanup = {
            await cleanupRecorder.markCalled()
        }

        await manager.signOut()

        #expect(await cleanupRecorder.wasCalled)
        #expect(manager.state == .signedOut)
        #expect(manager.currentUser == nil)
        #expect(manager.lastErrorMessage == nil)
    }
}

private actor CleanupRecorder {
    private(set) var wasCalled = false

    func markCalled() {
        wasCalled = true
    }
}

#if canImport(SwiftUI)
@Suite("FeatureNeedsAccountView")
struct FeatureNeedsAccountViewTests {
    @Test("Produces exact required title copy for account-gated features")
    func exactTitleFormatting() {
        #expect(
            FeatureNeedsAccountView.title(for: "Messages")
                == "Messages needs you to have a Listenify account."
        )
        #expect(
            FeatureNeedsAccountView.title(for: "Shared Playlists")
                == "Shared Playlists needs you to have a Listenify account."
        )
        #expect(
            FeatureNeedsAccountView.title(for: "Music Rooms")
                == "Music Rooms needs you to have a Listenify account."
        )
        #expect(
            FeatureNeedsAccountView.title(for: "Blend")
                == "Blend needs you to have a Listenify account."
        )
    }
}
#endif

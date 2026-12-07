import Foundation
import Testing
@testable import OpenTuneCore

@Suite("Download failure classification")
struct DownloadFailureClassificationTests {
    @Test func ageRestrictionIsContentRestrictedAndPermanent() {
        let verdict = DownloadErrorClassifier.classify(message: "This video may be inappropriate for some users.")
        #expect(verdict?.category == .contentRestricted)
        #expect(verdict?.isRetryable == false)
        #expect(DownloadFailureCategory.contentRestricted.isPermanent)
        #expect(verdict?.message == DownloadFailureCategory.contentRestricted.userMessage)
    }

    @Test func signInPromptIsAuthenticationRequired() {
        let verdict = DownloadErrorClassifier.classify(message: "Sign in to confirm you're not a bot")
        #expect(verdict?.category == .authenticationRequired)
        #expect(verdict?.isRetryable == false)
        #expect(DownloadFailureCategory.authenticationRequired.isPermanent == false)
    }

    @Test func regionalBlockIsContentUnavailable() {
        let verdict = DownloadErrorClassifier.classify(message: "This video is not available in your country")
        #expect(verdict?.category == .contentUnavailable)
        #expect(verdict?.isRetryable == false)
    }

    @Test func downloadPermissionIsPermanent() {
        let verdict = DownloadErrorClassifier.classify(message: "Downloads are not permitted for this video")
        #expect(verdict?.category == .downloadNotPermitted)
        #expect(verdict?.isRetryable == false)
        #expect(DownloadFailureCategory.downloadNotPermitted.isPermanent)
    }

    @Test func missingRecordingIsRecordingNotFound() {
        let verdict = DownloadErrorClassifier.classify(message: "Video not found")
        #expect(verdict?.category == .recordingNotFound)
        #expect(verdict?.isRetryable == false)
    }

    @Test func rateLimitIsRetryable() {
        let verdict = DownloadErrorClassifier.classify(status: 429)
        #expect(verdict?.category == .rateLimited)
        #expect(verdict?.isRetryable == true)

        let messageVerdict = DownloadErrorClassifier.classify(message: "Too many requests")
        #expect(messageVerdict?.category == .rateLimited)
        #expect(messageVerdict?.isRetryable == true)
    }

    @Test func expiredMediaIsRecoverable() {
        let forbidden = DownloadErrorClassifier.classify(status: 403)
        #expect(forbidden?.category == .expiredStream)
        #expect(forbidden?.isRetryable == true)

        let gone = DownloadErrorClassifier.classify(status: 410)
        #expect(gone?.category == .expiredAuthorization)
        #expect(gone?.isRetryable == true)

        let signature = DownloadErrorClassifier.classify(message: "URL signature expired")
        #expect(signature?.category == .expiredAuthorization)
        #expect(signature?.isRetryable == true)
    }

    @Test func serverAndFormatStatusesMapToDistinctCategories() {
        let unsupported = DownloadErrorClassifier.classify(status: 415)
        #expect(unsupported?.category == .unsupportedFormat)
        #expect(unsupported?.isRetryable == false)

        let invalid = DownloadErrorClassifier.classify(status: 422)
        #expect(invalid?.category == .invalidMedia)
        #expect(invalid?.isRetryable == true)

        #expect(DownloadErrorClassifier.classify(status: 500) == nil)
    }

    @Test func unknownMessageIsNotGuessed() {
        #expect(DownloadErrorClassifier.classify(message: "Something odd happened") == nil)
        #expect(DownloadErrorClassifier.classify(message: "") == nil)
    }

    @Test func recoveryManagerUsesTheClassifierForProviderReasons() {
        let restricted = DownloadRecoveryManager.classify(
            Innertube.Failure.unplayable("This video may be inappropriate for some users.")
        )
        #expect(restricted.category == .contentRestricted)
        #expect(restricted.isRetryable == false)

        let auth = DownloadRecoveryManager.classify(
            Innertube.Failure.unplayable("Please sign in to continue")
        )
        #expect(auth.category == .authenticationRequired)
    }

    @Test func existingRawValuesStayStableForPersistedJobs() throws {
        let raw = #""expiredStream""#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(DownloadFailureCategory.self, from: raw)
        #expect(decoded == .expiredStream)

        let newRaw = #""contentRestricted""#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(DownloadFailureCategory.self, from: newRaw) == .contentRestricted)
        #expect(DownloadFailureCategory.cancelled.displayTitle == "Download Cancelled")
    }

    @Test func permanentCategoriesCarryAUserFacingMessage() {
        for category in [DownloadFailureCategory.contentRestricted, .downloadNotPermitted, .recordingNotFound, .unsupportedFormat] {
            #expect(category.isPermanent)
            #expect(!category.userMessage.isEmpty)
            #expect(!category.displayTitle.isEmpty)
        }
    }
}

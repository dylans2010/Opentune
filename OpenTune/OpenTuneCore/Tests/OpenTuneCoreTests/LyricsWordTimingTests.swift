import Foundation
import Testing
@testable import OpenTuneCore

@Suite("Lyrics word timing")
struct LyricsWordTimingTests {
    @Test func alignsAuthoritativeWordsToMeasuredTranscriptTiming() {
        let lines = [
            LWTAuthoritativeLine(index: 0, text: "I never really knew", startMs: 1_000, endMs: 3_000),
            LWTAuthoritativeLine(index: 1, text: "what I had to do", startMs: 3_000, endMs: 5_000)
        ]
        let recognized = [
            LyricWord(startMs: 1_000, endMs: 1_350, text: "I"),
            LyricWord(startMs: 1_350, endMs: 1_800, text: "never"),
            LyricWord(startMs: 1_800, endMs: 2_250, text: "really"),
            LyricWord(startMs: 2_250, endMs: 2_700, text: "knew"),
            LyricWord(startMs: 3_050, endMs: 3_300, text: "what"),
            LyricWord(startMs: 3_300, endMs: 3_600, text: "I"),
            LyricWord(startMs: 3_600, endMs: 4_000, text: "had"),
            LyricWord(startMs: 4_000, endMs: 4_500, text: "to"),
            LyricWord(startMs: 4_500, endMs: 4_900, text: "do")
        ]

        let result = LWTAlignmentEngine().align(
            authoritativeLines: lines,
            recognizedWords: recognized,
            durationMs: 6_000,
            languageCode: "en",
            recordingID: "recording-a"
        )

        #expect(result.publishable)
        #expect(result.validationStatus == .validated || result.validationStatus == .corrected)
        #expect(result.acousticCoverage == 1)
        #expect(result.lines.count == 2)
        #expect(result.lines[0].words.map(\.originalText) == ["I", "never", "really", "knew"])
        #expect(result.lines[0].words[1].startMs == 1_350)
        #expect(result.lines[1].words.last?.endMs == 4_900)
        #expect(result.lines.allSatisfy { $0.words.allSatisfy { $0.endMs > $0.startMs } })
    }

    @Test func interpolatedWordsAreExplicitlyEstimatedAndDoNotBecomeMeasuredTiming() {
        let lines = [LWTAuthoritativeLine(index: 0, text: "one two three four", startMs: 1_000, endMs: 3_000)]
        let recognized = [
            LyricWord(startMs: 1_000, endMs: 1_400, text: "one"),
            LyricWord(startMs: 2_000, endMs: 2_400, text: "three"),
            LyricWord(startMs: 2_500, endMs: 2_900, text: "four")
        ]

        let result = LWTAlignmentEngine().align(
            authoritativeLines: lines,
            recognizedWords: recognized,
            durationMs: 4_000,
            languageCode: "en",
            recordingID: "recording-b"
        )

        #expect(result.publishable)
        let words = result.lines[0].words
        #expect(words.count == 4)
        #expect(words[0].acousticallyAligned)
        #expect(!words[1].acousticallyAligned)
        #expect(words[1].validationStatus == .estimated)
        #expect(words[1].startMs >= words[0].endMs)
        #expect(words[1].endMs <= words[2].startMs + 120)
    }

    @Test func mismatchedTranscriptFailsInsteadOfFabricatingSynchronization() {
        let lines = [LWTAuthoritativeLine(index: 0, text: "yellow submarine under water", startMs: 0, endMs: 4_000)]
        let recognized = [
            LyricWord(startMs: 100, endMs: 500, text: "completely"),
            LyricWord(startMs: 500, endMs: 900, text: "different"),
            LyricWord(startMs: 900, endMs: 1_300, text: "words"),
            LyricWord(startMs: 1_300, endMs: 1_700, text: "spoken")
        ]

        let result = LWTAlignmentEngine().align(
            authoritativeLines: lines,
            recognizedWords: recognized,
            durationMs: 4_000,
            languageCode: "en",
            recordingID: "recording-c"
        )

        #expect(!result.publishable)
        #expect(result.validationStatus == .failed)
        #expect(result.failureReason != nil)
    }

    @Test func cacheRoundTripsAndRejectsChangedLyricsOrAudio() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lwt-tests-\(UUID().uuidString)", isDirectory: true)
        let cache = LWTTimingCache(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        let line = LWTAlignedLine(
            id: "line", index: 0, originalText: "hello world", startMs: 0, endMs: 1_000,
            words: [
                LWTAlignedWord(
                    id: "w0", originalText: "hello", normalizedText: "hello", startMs: 0, endMs: 500,
                    lineIndex: 0, lineID: "line", confidence: 0.9, source: .generatedOnDevice,
                    validationStatus: .validated, acousticallyAligned: true
                ),
                LWTAlignedWord(
                    id: "w1", originalText: "world", normalizedText: "world", startMs: 500, endMs: 1_000,
                    lineIndex: 0, lineID: "line", confidence: 0.9, source: .generatedOnDevice,
                    validationStatus: .validated, acousticallyAligned: true
                )
            ],
            confidence: 0.9, validationStatus: .validated
        )
        let record = LWTTimingRecord(
            recordingID: "recording", lyricsHash: "lyrics-a", durationMs: 2_000, audioFingerprint: "audio-a",
            source: .generatedOnDevice, granularity: .word, confidence: 0.9, acousticCoverage: 1,
            validationStatus: .validated, languageCode: "en", lines: [line]
        )

        try await cache.store(record)
        let hit = await cache.record(recordingID: "recording", lyricsHash: "lyrics-a", durationMs: 2_000, audioFingerprint: "audio-a")
        #expect(hit?.lines.first?.words.count == 2)

        let wrongLyrics = await cache.record(recordingID: "recording", lyricsHash: "lyrics-b", durationMs: 2_000, audioFingerprint: "audio-a")
        let wrongAudio = await cache.record(recordingID: "recording", lyricsHash: "lyrics-a", durationMs: 2_000, audioFingerprint: "audio-b")
        #expect(wrongLyrics == nil)
        #expect(wrongAudio == nil)
    }

    @Test func generatedRecordInjectsIntoProductionLyricsWithoutChangingDisplayText() {
        let alignedWord = LWTAlignedWord(
            id: "w0", originalText: "hello", normalizedText: "hello", startMs: 100, endMs: 500,
            lineIndex: 0, lineID: "line", confidence: 0.9, source: .generatedOnDevice,
            validationStatus: .validated, acousticallyAligned: true
        )
        let alignedLine = LWTAlignedLine(
            id: "line", index: 0, originalText: "hello", startMs: 100, endMs: 500,
            words: [alignedWord], confidence: 0.9, validationStatus: .validated
        )
        let record = LWTTimingRecord(
            recordingID: "recording", lyricsHash: "hash", durationMs: 1_000, audioFingerprint: "audio",
            source: .generatedOnDevice, granularity: .word, confidence: 0.9, acousticCoverage: 1,
            validationStatus: .validated, lines: [alignedLine]
        )
        let original = Lyrics.synced([LyricLine(startMs: 100, endMs: 500, text: "hello")], source: "LRCLIB")

        guard case let .synced(lines, _) = LWTTimingValidator.applying(record: record, to: original) else {
            Issue.record("Expected synced lyrics")
            return
        }
        #expect(lines.first?.text == "hello")
        #expect(lines.first?.words?.first?.startMs == 100)
        #expect(lines.first?.words?.first?.text == "hello")
    }
    @Test func damagedPersistedTimingIsRepairedOrRejectedNeverPublishedCorrupted() {
        let words = [
            LWTAlignedWord(
                id: "w0", originalText: "hello", normalizedText: "hello", startMs: 100, endMs: 500,
                lineIndex: 0, lineID: "line", confidence: 0.9, source: .generatedOnDevice,
                validationStatus: .validated, acousticallyAligned: true
            ),
            LWTAlignedWord(
                id: "w1", originalText: "world", normalizedText: "world", startMs: 50, endMs: 700,
                lineIndex: 0, lineID: "line", confidence: 0.9, source: .generatedOnDevice,
                validationStatus: .validated, acousticallyAligned: true
            )
        ]
        let line = LWTAlignedLine(
            id: "line", index: 0, originalText: "hello world", startMs: 100, endMs: 700,
            words: words, confidence: 0.9, validationStatus: .validated
        )
        let record = LWTTimingRecord(
            recordingID: "recording", lyricsHash: "lyrics", durationMs: 1_000, audioFingerprint: "audio",
            source: .generatedOnDevice, granularity: .word, confidence: 0.9, acousticCoverage: 1,
            validationStatus: .validated, lines: [line]
        )
        let lyrics = Lyrics.synced([LyricLine(startMs: 100, endMs: 700, text: "hello world")], source: "test")

        guard case let .synced(repairedLines, _) = LWTTimingValidator.applying(record: record, to: lyrics, repairInvalid: true),
              case let .synced(rejectedLines, _) = LWTTimingValidator.applying(record: record, to: lyrics, repairInvalid: false) else {
            Issue.record("Expected synced lyrics")
            return
        }
        #expect(repairedLines.first?.words?.count == 2)
        #expect(LWTTimingValidator.isValidWordSequence(repairedLines.first?.words ?? [], durationMs: 1_000, lineStart: 100, lineEnd: 700))
        #expect(rejectedLines.first?.words == nil)
    }

    @Test func generatedRecordCanUpgradePlainLyricsToSyncedWithoutChangingText() {
        let word = LWTAlignedWord(
            id: "w0", originalText: "hello", normalizedText: "hello", startMs: 100, endMs: 400,
            lineIndex: 0, lineID: "line", confidence: 0.9, source: .generatedOnDevice,
            validationStatus: .validated, acousticallyAligned: true
        )
        let alignedLine = LWTAlignedLine(
            id: "line", index: 0, originalText: "hello", startMs: 100, endMs: 400,
            words: [word], confidence: 0.9, validationStatus: .validated
        )
        let record = LWTTimingRecord(
            recordingID: "recording", lyricsHash: "lyrics", durationMs: 1_000, audioFingerprint: "audio",
            source: .generatedOnDevice, granularity: .word, confidence: 0.9, acousticCoverage: 1,
            validationStatus: .validated, lines: [alignedLine]
        )
        let plain = Lyrics.plain("hello", source: "test")
        guard case let .synced(lines, source) = LWTTimingValidator.applying(record: record, to: plain) else {
            Issue.record("Expected plain lyrics to become synchronized")
            return
        }
        #expect(lines.count == 1)
        #expect(lines.first?.text == "hello")
        #expect(lines.first?.words?.first?.startMs == 100)
        #expect(lines.first?.words?.first?.confidence == 0.9)
        #expect(lines.first?.words?.first?.acousticallyMeasured == true)
        #expect(source == "test")
    }

    @Test func intentionalOverlappingVocalsRemainValidWhenWordStartsAreOrdered() {
        let words = [
            LyricWord(startMs: 100, endMs: 900, text: "lead"),
            LyricWord(startMs: 350, endMs: 700, text: "harmony")
        ]
        #expect(LWTTimingValidator.isValidWordSequence(words, durationMs: 1_000, lineStart: 100, lineEnd: 900))
    }

    @Test func recognizerPseudoWordSegmentsWithIdenticalIntervalsAreNotPublishedAsMeasuredTiming() {
        let lines = [LWTAuthoritativeLine(index: 0, text: "one two three four five six seven eight")]
        let recognized = [
            LyricWord(startMs: 100, endMs: 130, text: "one"),
            LyricWord(startMs: 100, endMs: 130, text: "two"),
            LyricWord(startMs: 100, endMs: 130, text: "three"),
            LyricWord(startMs: 100, endMs: 130, text: "four"),
            LyricWord(startMs: 500, endMs: 530, text: "five"),
            LyricWord(startMs: 500, endMs: 530, text: "six"),
            LyricWord(startMs: 500, endMs: 530, text: "seven"),
            LyricWord(startMs: 500, endMs: 530, text: "eight")
        ]

        let result = LWTAlignmentEngine().align(
            authoritativeLines: lines,
            recognizedWords: recognized,
            durationMs: 2_000,
            languageCode: "en",
            recordingID: "recording-duplicates"
        )

        #expect(result.validationStatus == .failed)
        #expect(!result.publishable)
    }

    @Test func providerTimingThatMateriallyOverrunsTheRecordingIsRejectedAsWrongAssociation() {
        let lines = [
            LyricLine(startMs: 0, endMs: 2_000, text: "first", words: [
                LyricWord(startMs: 0, endMs: 500, text: "first")
            ]),
            LyricLine(startMs: 18_000, endMs: 22_000, text: "last", words: [
                LyricWord(startMs: 18_000, endMs: 18_500, text: "last")
            ])
        ]
        #expect(!LWTTimingValidator.lineTimingMatchesRecordingDuration(lines: lines, durationMs: 15_000))
        #expect(!LWTTimingValidator.validatedProviderWordTiming(in: lines, durationMs: 15_000))
        #expect(LWTTimingValidator.lineTimingMatchesRecordingDuration(lines: lines, durationMs: 20_000))
    }

}

import Foundation
import Testing
@testable import OpenTuneCore

@Suite struct LyricsExplainerTests {
    private func request(lines: [String], translated: [String]? = nil) -> LyricsExplanationRequest {
        LyricsExplanationRequest(
            videoId: "abc", title: "Title", artist: "Artist", lines: lines, translatedLines: translated, responseLanguage: "English"
        )
    }

    @Test func promptDropsRepeatedLinesAndPairsTranslations() throws {
        let prepared = try #require(LyricsExplanationPrompt.prepare(request(
            lines: ["Hola mundo", "Hola mundo", "Adiós", ""], translated: ["Hello world", "Hello world", "Goodbye", ""]
        )))
        #expect(prepared.usedTranslation)
        #expect(prepared.coveredWholeSong)
        #expect(prepared.text.components(separatedBy: "Hola mundo").count == 2)
        #expect(prepared.text.contains("Hola mundo (Hello world)"))
        #expect(prepared.text.contains("Adiós (Goodbye)"))
    }

    @Test func promptStaysInsideTheBudgetAndReportsTruncation() throws {
        let lines = (0..<400).map { "Line number \($0) of a very long song" }
        let prepared = try #require(LyricsExplanationPrompt.prepare(request(lines: lines)))
        #expect(!prepared.coveredWholeSong)
        #expect(prepared.text.count < LyricsExplanationPrompt.characterBudget + 200)
    }

    @Test func tooFewLinesAreNotExplained() {
        #expect(LyricsExplanationPrompt.prepare(request(lines: ["Only one"])) == nil)
    }

    @Test func parseKeepsOnlyNotesThatQuoteTheLyrics() throws {
        let response = """
        SUMMARY: The singer says goodbye to someone they still care about.
        MOOD: wistful, tender
        THEME: Parting
        THEME: Memory
        STORY: It starts with regret and ends with acceptance.
        VOICE: Someone speaking to a friend who is leaving.
        MESSAGE: Letting go can be an act of care.
        IMAGE: the closing door => the end of the friendship
        LANGUAGE: Nothing is lost.
        LINE: "Goodbye my friend" => The singer accepts that the relationship is ending.
        LINE: "A line that is not in the song" => Invented.
        """
        let parsed = try #require(LyricsExplanationPrompt.parse(response, sourceLines: ["Goodbye my friend", "We had our time"]))
        #expect(parsed.summary.hasPrefix("The singer says goodbye"))
        #expect(parsed.mood == "wistful, tender")
        #expect(parsed.themes == ["Parting", "Memory"])
        #expect(parsed.story == "It starts with regret and ends with acceptance.")
        #expect(parsed.perspective == "Someone speaking to a friend who is leaving.")
        #expect(parsed.message == "Letting go can be an act of care.")
        #expect(parsed.imagery.map(\.line) == ["the closing door"])
        #expect(parsed.notes.map(\.line) == ["Goodbye my friend"])
    }

    @Test func parseRemovesAngleBracketsTheModelCopiedFromTheTemplate() throws {
        let response = """
        TAGLINE: <A quiet goodbye>
        SUMMARY: <The singer says goodbye to someone they still care about.>
        MOOD — <wistful, tender>
        ARC: <regret> => <acceptance>
        KEYWORDS: <parting>, <memory>
        LINE: <Goodbye my friend> => <The singer accepts the ending.>
        """
        let parsed = try #require(LyricsExplanationPrompt.parse(response, sourceLines: ["Goodbye my friend", "We had our time"]))
        #expect(parsed.tagline == "A quiet goodbye")
        #expect(parsed.summary == "The singer says goodbye to someone they still care about.")
        #expect(parsed.mood == "wistful, tender")
        #expect(parsed.arcStart == "regret")
        #expect(parsed.arcEnd == "acceptance")
        #expect(parsed.keywords == ["parting", "memory"])
        #expect(parsed.notes.first?.line == "Goodbye my friend")
        #expect(parsed.notes.first?.meaning == "The singer accepts the ending.")
        #expect(!LyricsExplanationPrompt.instructions(responseLanguage: "English").contains("<"))
    }

    @Test func parseRejectsAResponseWithoutASummary() {
        #expect(LyricsExplanationPrompt.parse("MOOD: happy", sourceLines: ["a", "b"]) == nil)
    }
}

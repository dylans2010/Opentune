import Foundation
import Testing
@testable import OpenTuneCore

@Test func builtInLyricStylesHaveUniqueStableIdsAndSanitize() {
    let ids = LyricStyleLibrary.builtIns.map(\.id)
    #expect(ids.count >= 52)
    #expect(Set(ids).count == ids.count)

    for definition in LyricStyleLibrary.builtIns {
        #expect(definition.style.activeStyleId == definition.id)
        let sanitized = definition.style.sanitized()
        #expect(sanitized.unsungBrightness >= 0.15)
        #expect(sanitized.textStates.currentLine.opacity >= 0.45)
        #expect(sanitized.textStates.currentLine.scale >= 0.85)
        #expect(sanitized.colors.sungWord.opacity >= 0.15)
    }
}

@Test func legacyLyricCustomizationWithoutTextStatesDecodes() throws {
    let legacy = Data(#"{"activeStyleId":"terminal","preset":"default","textSize":1.1,"glow":0.4}"#.utf8)
    let decoded = try JSONDecoder().decode(LyricCustomization.self, from: legacy)

    #expect(decoded.activeStyleId == "terminal")
    #expect(decoded.textSize == 1.1)
    #expect(decoded.textStates == LyricTextStates())
}

@Test func lyricTextStatesUseIndependentUpcomingLinesUnlessLinked() {
    var states = LyricTextStates()
    states.previousLine.opacity = 0.4
    states.nextLine.opacity = 0.7
    states.distantUpcomingLine.opacity = 0.5

    #expect(states.lineVisual(isActive: false, isPast: false, distanceFromActive: 1).opacity == 0.7)
    #expect(states.lineVisual(isActive: false, isPast: false, distanceFromActive: 3).opacity == 0.5)

    states.linkInactiveLines = true
    #expect(states.lineVisual(isActive: false, isPast: false, distanceFromActive: 1).opacity == 0.4)
    #expect(states.lineVisual(isActive: false, isPast: false, distanceFromActive: 3).opacity == 0.4)
}

@Test func lyricTextStateSanitizationKeepsTheCurrentLineReadable() {
    var style = LyricCustomization()
    style.textStates.currentLine.opacity = 0
    style.textStates.currentLine.scale = 0
    style.textStates.words.activeOpacity = 0
    style.textStates.words.upcomingScale = 99

    let sanitized = style.sanitized()
    #expect(sanitized.textStates.currentLine.opacity == 0.45)
    #expect(sanitized.textStates.currentLine.scale == 0.85)
    #expect(sanitized.textStates.words.activeOpacity == 0.35)
    #expect(sanitized.textStates.words.upcomingScale == 1.3)
}

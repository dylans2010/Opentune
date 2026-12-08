// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import Foundation
import Testing
@testable import GlassIntroKit

@Suite struct SymbolRestrictionTests {
    nonisolated private static let restrictionsURL = URL(
        fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/symbol_restrictions.strings"
    )

    @Test(.enabled(if: FileManager.default.fileExists(atPath: restrictionsURL.path)))
    func defaultSymbolsAreUnrestricted() throws {
        let data = try Data(contentsOf: Self.restrictionsURL)
        let restrictions = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        )
        #expect(restrictions["apple.logo"] != nil, "The restriction list was read.")
        var defaults = GlassIntroPage.defaultScatterSymbols + GlassIntroPage.defaultNodeSymbols
        defaults += ["shippingbox.fill", "checkmark", "sparkles"]
        for symbol in defaults {
            #expect(restrictions[symbol] == nil, "\(symbol) is restricted")
        }
    }
}

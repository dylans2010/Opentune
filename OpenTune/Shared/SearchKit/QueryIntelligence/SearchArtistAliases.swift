import Foundation

/// A known equivalence between a romanized artist name and a native-script form.
struct SearchArtistAlias: Hashable, Sendable {
    var romanized: String
    var native: String
}

/// Bridges romanized queries to native-script artist names (and back) for
/// well-known acts whose library entries may be filed under either form.
enum SearchArtistAliasBridge {
    private static let pairs: [(romanized: String, native: String)] = [
        ("bts", "방탄소년단"),
        ("bangtan sonyeondan", "방탄소년단"),
        ("bangtan boys", "방탄소년단"),
        ("blackpink", "블랙핑크"),
        ("exo", "엑소"),
        ("twice", "트와이스"),
        ("stray kids", "스트레이 키즈"),
        ("seventeen", "세븐틴"),
        ("iu", "아이유"),
        ("bigbang", "빅뱅"),
        ("girls generation", "소녀시대"),
        ("snsd", "소녀시대"),
        ("psy", "싸이"),
        ("newjeans", "뉴진스"),
        ("aespa", "에스파"),
        ("shinee", "샤이니"),
        ("hikaru utada", "\u{5B87}\u{591A}\u{7530}\u{30D2}\u{30AB}\u{30EB}"),
        ("utada hikaru", "\u{5B87}\u{591A}\u{7530}\u{30D2}\u{30AB}\u{30EB}"),
        ("kenshi yonezu", "\u{7C73}\u{6D25}\u{7384}\u{5E2B}"),
        ("yoasobi", "\u{30E8}\u{30A2}\u{30BD}\u{30D3}"),
        ("one ok rock", "\u{30EF}\u{30F3}\u{30AA}\u{30AF}\u{30ED}\u{30C3}\u{30AF}"),
        ("kyary pamyu pamyu", "\u{304D}\u{3083}\u{308A}\u{30FC}\u{3071}\u{307F}\u{3085}\u{3071}\u{307F}\u{3085}"),
        ("babymetal", "\u{30D9}\u{30D3}\u{30FC}\u{30E1}\u{30BF}\u{30EB}"),
        ("ryuichi sakamoto", "\u{5742}\u{672C}\u{9F8D}\u{4E00}"),
        ("radwimps", "\u{30E9}\u{30C3}\u{30C9}\u{30A6}\u{30A3}\u{30F3}\u{30D7}\u{30B9}"),
        ("miyavi", "\u{96C5}"),
        ("jay chou", "\u{5468}\u{6770}\u{502B}"),
        ("teresa teng", "\u{9127}\u{9E97}\u{541B}"),
        ("g e m", "\u{9093}\u{7D2B}\u{68CB}"),
        ("jj lin", "\u{6797}\u{4FCA}\u{6770}"),
        ("jolin tsai", "\u{8521}\u{4F9D}\u{6797}"),
        ("eason chan", "\u{9648}\u{5955}\u{8FC5}"),
        ("t a t u", "\u{442}\u{430}\u{442}\u{443}"),
        ("tatu", "\u{442}\u{430}\u{442}\u{443}"),
        ("molchat doma", "\u{41C}\u{43E}\u{43B}\u{447}\u{430}\u{442}\u{20}\u{414}\u{43E}\u{43C}\u{430}"),
        ("leningrad", "\u{41B}\u{435}\u{43D}\u{438}\u{43D}\u{433}\u{440}\u{430}\u{434}"),
        ("zemfira", "\u{417}\u{435}\u{43C}\u{444}\u{438}\u{440}\u{430}"),
        ("vitas", "\u{412}\u{438}\u{442}\u{430}\u{441}"),
        ("dimash kudaibergen", "\u{414}\u{438}\u{43C}\u{430}\u{448}\u{20}\u{49A}\u{4B1}\u{434}\u{430}\u{439}\u{431}\u{435}\u{440}\u{433}\u{435}\u{43D}"),
        ("dmitri shostakovich", "\u{414}\u{43C}\u{438}\u{442}\u{440}\u{438}\u{439}\u{20}\u{428}\u{43E}\u{441}\u{442}\u{430}\u{43A}\u{43E}\u{432}\u{438}\u{447}"),
        ("pyotr tchaikovsky", "\u{41F}\u{451}\u{442}\u{440}\u{20}\u{427}\u{430}\u{439}\u{43A}\u{43E}\u{432}\u{441}\u{43A}\u{438}\u{439}"),
        ("rachmaninoff", "\u{420}\u{430}\u{445}\u{43C}\u{430}\u{43D}\u{438}\u{43D}\u{43E}\u{432}"),
        ("fairuz", "فيروز"),
        ("fairouz", "فيروز"),
        ("umm kulthum", "أم كلثوم"),
        ("amr diab", "عمرو دياب"),
        ("nancy ajram", "نانسي عجرم"),
        ("nusrat fateh ali khan", "نصرت فتح علی خان"),
        ("lata mangeshkar", "लता मंगेशकर"),
        ("a r rahman", "ए. आर. रहमान"),
        ("kishore kumar", "किशोर कुमार"),
        ("asha bhosle", "आशा भोंसले")
    ]

    /// Normalized-romanized key → native forms.
    private static let nativeByRomanized: [String: [String]] = {
        var table: [String: [String]] = [:]
        for pair in pairs {
            let key = SearchText.normalizedKey(pair.romanized)
            guard !key.isEmpty else { continue }
            if table[key]?.contains(pair.native) != true {
                table[key, default: []].append(pair.native)
            }
        }
        return table
    }()

    /// Normalized native key → romanized forms.
    private static let romanizedByNative: [String: [String]] = {
        var table: [String: [String]] = [:]
        for pair in pairs {
            let key = SearchText.normalizedKey(pair.native)
            guard !key.isEmpty else { continue }
            if table[key]?.contains(pair.romanized) != true {
                table[key, default: []].append(pair.romanized)
            }
        }
        return table
    }()

    /// The counterpart name forms for a query that is itself an alias.
    static func counterparts(for query: String) -> [SearchArtistAlias] {
        let key = SearchText.normalizedKey(query)
        guard !key.isEmpty else { return [] }
        var aliases: [SearchArtistAlias] = []
        for (romanized, natives) in nativeByRomanized where key == romanized {
            for native in natives {
                aliases.append(SearchArtistAlias(romanized: romanized, native: native))
            }
        }
        for (native, romanizeds) in romanizedByNative where key == native {
            for romanized in romanizeds {
                aliases.append(SearchArtistAlias(romanized: romanized, native: native))
            }
        }
        return aliases
    }

    /// Rewrites of the query where an embedded known alias is swapped for each
    /// of its counterpart forms ("bts butter" → "방탄소년단 butter"), so
    /// catalogues filed in either script can match.
    static func bridgedQueries(for raw: String, limit: Int = 4) -> [String] {
        let tokens = SearchText.tokens(raw)
        guard !tokens.isEmpty else { return [] }
        var results: [String] = []
        var seen: Set<String> = []
        let normalizedAliases = aliasTokenTable()
        var start = 0
        while start < tokens.count, results.count < limit {
            defer { start += 1 }
            guard let entries = normalizedAliases[tokens[start]] else { continue }
            for entry in entries {
                let length = entry.tokens.count
                guard start + length <= tokens.count,
                      Array(tokens[start..<(start + length)]) == entry.tokens else { continue }
                for replacement in entry.replacements {
                    guard results.count < limit else { break }
                    let swapped = tokens[..<start] + [replacement] + tokens[(start + length)...]
                    let text = swapped.joined(separator: " ")
                    if seen.insert(text).inserted { results.append(text) }
                }
                break
            }
        }
        return results
    }

    private struct AliasTokens {
        var tokens: [String]
        var replacements: [String]
    }

    private static let aliasTokenTableCache: [String: [AliasTokens]] = {
        var table: [String: [AliasTokens]] = [:]
        for pair in pairs {
            let romanTokens = SearchText.tokens(pair.romanized)
            if let first = romanTokens.first {
                table[first, default: []].append(
                    AliasTokens(tokens: romanTokens, replacements: [SearchText.normalizedKey(pair.native)])
                )
            }
            let nativeTokens = SearchText.tokens(pair.native)
            if let first = nativeTokens.first {
                table[first, default: []].append(
                    AliasTokens(tokens: nativeTokens, replacements: [SearchText.normalizedKey(pair.romanized)])
                )
            }
        }
        return table.mapValues { $0.sorted { $0.tokens.count > $1.tokens.count } }
    }()

    private static func aliasTokenTable() -> [String: [AliasTokens]] {
        aliasTokenTableCache
    }
}

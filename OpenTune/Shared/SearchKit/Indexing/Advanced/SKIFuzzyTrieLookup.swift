import Foundation

/// Walks a `SKIPrefixTrie` document and returns keys within a bounded edit
/// distance of a query. The budget shrinks as the walk descends, so only
/// branches that can still match are visited.
enum SKIFuzzyTrieLookup {
    static func matches(
        in trie: SKIPrefixTrie,
        query: String,
        maximumDistance: Int,
        limit: Int = 10
    ) -> [String] {
        guard !query.isEmpty, maximumDistance >= 0 else { return [] }
        let lowered = query.lowercased()
        var results: [(key: String, distance: Int)] = []
        walk(
            node: trie.root,
            prefix: "",
            query: Array(lowered),
            budget: maximumDistance,
            results: &results,
            limit: limit
        )
        return results
            .sorted { lhs, rhs in
                lhs.distance == rhs.distance ? lhs.key < rhs.key : lhs.distance < rhs.distance
            }
            .prefix(limit)
            .map(\.key)
    }

    private static func walk(
        node: SKIPrefixTrie.Node,
        prefix: String,
        query: [Character],
        budget: Int,
        results: inout [(key: String, distance: Int)],
        limit: Int
    ) {
        guard results.count < limit || results.count < limit * 4 else { return }
        if !node.values.isEmpty {
            let distance = SKUDamerauLevenshtein.distance(Array(prefix), query)
            if distance <= budget {
                results.append((prefix, distance))
            }
        }
        guard !node.children.isEmpty, results.count < limit * 4 else { return }
        for (character, child) in node.children {
            walk(
                node: child,
                prefix: prefix + String(character),
                query: query,
                budget: budget,
                results: &results,
                limit: limit
            )
        }
    }
}

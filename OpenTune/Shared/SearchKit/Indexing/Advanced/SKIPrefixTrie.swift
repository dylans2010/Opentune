import Foundation

/// Character trie for prefix completion. Values are stored at terminal nodes;
/// a node with no values only exists as a path to a longer key.
struct SKIPrefixTrie: Sendable {
    struct Node: Sendable {
        var children: [Character: Node] = [:]
        var values: Set<Int> = []
    }

    private(set) var root = Node()
    private(set) var count = 0

    init() {}

    mutating func insert(_ key: String, value: Int) {
        let characters = Array(key.lowercased())
        guard !characters.isEmpty else { return }
        var added = false
        Self.insert(&root, characters, 0, value, &added)
        if added { count += 1 }
    }

    private static func insert(
        _ node: inout Node,
        _ characters: [Character],
        _ index: Int,
        _ value: Int,
        _ added: inout Bool
    ) {
        if index == characters.count {
            added = node.values.insert(value).inserted
            return
        }
        let character = characters[index]
        var child = node.children[character] ?? Node()
        insert(&child, characters, index + 1, value, &added)
        node.children[character] = child
    }

    /// All values stored under `prefix`, ascending.
    func values(withPrefix prefix: String) -> [Int] {
        var node = root
        for character in prefix.lowercased() {
            guard let next = node.children[character] else { return [] }
            node = next
        }
        var results: Set<Int> = []
        collect(node, into: &results, limit: 512)
        return results.sorted()
    }

    /// True when `key` itself (or a longer key starting with it) exists.
    func containsPrefix(_ prefix: String) -> Bool {
        var node = root
        for character in prefix.lowercased() {
            guard let next = node.children[character] else { return false }
            node = next
        }
        return true
    }

    private func collect(_ node: Node, into results: inout Set<Int>, limit: Int) {
        guard results.count < limit else { return }
        results.formUnion(node.values)
        for child in node.children.values {
            collect(child, into: &results, limit: limit)
        }
    }
}

// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

nonisolated public struct GlassIntroGraph: Hashable, Sendable {
    public struct Link: Hashable, Sendable {
        public let from: Int
        public let to: Int

        public init(_ from: Int, _ to: Int) {
            self.from = from
            self.to = to
        }
    }

    public static let maximumNodeCount = 8

    public let nodes: [String]
    public let links: [Link]

    public init(nodes: [String], links: [Link]) {
        let nodes = Array(nodes.prefix(Self.maximumNodeCount))
        self.nodes = nodes
        var seen = Set<Link>()
        self.links = links.filter { link in
            link.from >= 0 && link.from < link.to && link.to < nodes.count && seen.insert(link).inserted
        }
    }

    public static func branch(_ root: String, into branches: [String]) -> GlassIntroGraph {
        GlassIntroGraph(
            nodes: [root] + branches,
            links: branches.indices.map { Link(0, $0 + 1) }
        )
    }

    public static func chain(_ nodes: [String]) -> GlassIntroGraph {
        GlassIntroGraph(nodes: nodes, links: nodes.indices.dropFirst().map { Link($0 - 1, $0) })
    }

    public static func diamond(_ first: String, through middle: [String], into last: String) -> GlassIntroGraph {
        let lastIndex = middle.count + 1
        return GlassIntroGraph(
            nodes: [first] + middle + [last],
            links: middle.indices.flatMap { [Link(0, $0 + 1), Link($0 + 1, lastIndex)] }
        )
    }

    public static func branching(_ nodes: [String]) -> GlassIntroGraph {
        guard let root = nodes.first else {
            return GlassIntroGraph(nodes: [], links: [])
        }
        return .branch(root, into: Array(nodes.dropFirst()))
    }
}

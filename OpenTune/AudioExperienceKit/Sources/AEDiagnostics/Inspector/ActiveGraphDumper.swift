import Foundation
import AEFoundation

/// A toolkit-neutral snapshot of a compiled render graph.
///
/// The diagnostics tier deliberately does not import the DSP compiler: any tier can map its graph
/// into this shape, which keeps the dependency direction acyclic and the formatter testable.
public struct AEDiagnosticGraphNode: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    public var latencyFrames: Int
    public var gainDB: Double
    public var isBypassed: Bool
    public var detail: String

    public init(
        id: String,
        name: String,
        kind: String,
        latencyFrames: Int = 0,
        gainDB: Double = 0,
        isBypassed: Bool = false,
        detail: String = ""
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.latencyFrames = latencyFrames
        self.gainDB = gainDB
        self.isBypassed = isBypassed
        self.detail = detail
    }
}

public struct AEDiagnosticGraphEdge: Codable, Sendable, Hashable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

public struct AEDiagnosticGraphSnapshot: Codable, Sendable, Hashable {
    public var sampleRate: Double
    public var maximumBlockFrames: Int
    public var nodes: [AEDiagnosticGraphNode]
    public var edges: [AEDiagnosticGraphEdge]

    public init(
        sampleRate: Double,
        maximumBlockFrames: Int,
        nodes: [AEDiagnosticGraphNode],
        edges: [AEDiagnosticGraphEdge] = []
    ) {
        self.sampleRate = sampleRate
        self.maximumBlockFrames = maximumBlockFrames
        self.nodes = nodes
        self.edges = edges
    }

    /// Latency of the active path, computed from the nodes themselves.
    public var totalLatencyFrames: Int {
        nodes.reduce(0) { $0 + ($1.isBypassed ? 0 : max(0, $1.latencyFrames)) }
    }

    public var activeNodeCount: Int {
        nodes.reduce(0) { $0 + ($1.isBypassed ? 0 : 1) }
    }
}

/// Renders a graph snapshot for humans and for machine-readable exports.
public enum AEActiveGraphDumper {
    public static func humanReadable(_ snapshot: AEDiagnosticGraphSnapshot) -> String {
        var lines: [String] = []
        lines.append(
            "Render graph · \(Int(snapshot.sampleRate)) Hz · \(snapshot.maximumBlockFrames) frames/quantum"
        )
        lines.append(
            "\(snapshot.activeNodeCount)/\(snapshot.nodes.count) active · "
                + "\(snapshot.totalLatencyFrames) frames latency"
        )
        lines.append("")
        for node in snapshot.nodes {
            let state = node.isBypassed ? "bypassed" : "active"
            var line = "• \(node.name) [\(node.kind)] — \(state)"
            if node.latencyFrames != 0 {
                line += ", \(node.latencyFrames) frames"
            }
            if node.gainDB != 0 {
                line += String(format: ", %+.1f dB", node.gainDB)
            }
            lines.append(line)
            if !node.detail.isEmpty {
                lines.append("    \(node.detail)")
            }
        }
        if !snapshot.edges.isEmpty {
            lines.append("")
            lines.append("Connections:")
            for edge in snapshot.edges {
                lines.append("  \(edge.from) → \(edge.to)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func json(_ snapshot: AEDiagnosticGraphSnapshot) throws(AEError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(snapshot)
        } catch {
            throw AEError(
                code: .internalFailure,
                message: "Unable to encode the render graph snapshot.",
                context: ["reason": "\(error)"]
            )
        }
    }
}

import AEFoundation
import Foundation

// MARK: - PDC plan

/// The result of latency analysis for a render graph.
public struct AEPDCPlan: Sendable, Hashable {
    /// Sample delay inserted on each edge so converging branches arrive together.
    public var edgeDelays: [AEGraphEdge: Int]
    /// Intrinsic latency reported by each node's kernel.
    public var nodeLatency: [Int: Int]
    /// Arrival time at the graph output, in frames.
    public var totalLatency: Int

    public init(
        edgeDelays: [AEGraphEdge: Int] = [:],
        nodeLatency: [Int: Int] = [:],
        totalLatency: Int = 0
    ) {
        self.edgeDelays = edgeDelays
        self.nodeLatency = nodeLatency
        self.totalLatency = totalLatency
    }

    public func delay(for edge: AEGraphEdge) -> Int { edgeDelays[edge] ?? 0 }
}

// MARK: - Solver

/// Computes automatic plugin-delay compensation for an acyclic graph.
///
/// Arrival(`v`) is the number of frames between a sample entering the graph input and it appearing
/// at node `v`'s output. For every node with several incoming edges the solver inserts exactly
/// enough delay on the shorter branches that every input sample arrives at the same frame.
public enum PDCSolver {

    public static func solve(_ description: AERenderGraphDescription) throws(AEError) -> AEPDCPlan {
        let graph = try description.validated()
        let order = try graph.topologicalOrder()

        var arrival: [Int: Int] = [:]
        var nodeLatency: [Int: Int] = [:]
        var edgeDelays: [AEGraphEdge: Int] = [:]
        var outputArrival = 0

        for id in order {
            guard let node = graph.node(id: id) else { continue }
            let latency = max(0, intrinsicLatency(of: node, sampleRate: graph.sampleRate))
            nodeLatency[id] = latency

            var arrivals: [(edge: AEGraphEdge, arrivalAtSource: Int)] = []
            for edge in graph.incomingEdges(to: .node(id)) {
                let sourceArrival: Int
                switch edge.from {
                case .input: sourceArrival = 0
                case .node(let sourceID): sourceArrival = arrival[sourceID] ?? 0
                case .output: sourceArrival = 0
                }
                arrivals.append((edge, sourceArrival))
            }

            guard !arrivals.isEmpty else {
                throw .invalid("Node \(id) has no incoming edge after compilation.")
            }

            let target = arrivals.map(\.arrivalAtSource).max() ?? 0
            for item in arrivals {
                edgeDelays[item.edge] = target - item.arrivalAtSource
            }
            arrival[id] = target + latency
        }

        // The output is a sink: compensate its incoming branches too.
        var outputArrivals: [AEGraphEdge] = []
        for edge in graph.incomingEdges(to: .output) { outputArrivals.append(edge) }
        guard !outputArrivals.isEmpty else {
            throw .invalid("The graph output has no incoming edge.")
        }
        let outputTarget = outputArrivals.map { edge -> Int in
            if case .node(let sourceID) = edge.from { return arrival[sourceID] ?? 0 }
            return 0
        }.max() ?? 0
        for edge in outputArrivals {
            let sourceArrival: Int
            if case .node(let sourceID) = edge.from { sourceArrival = arrival[sourceID] ?? 0 } else { sourceArrival = 0 }
            edgeDelays[edge] = outputTarget - sourceArrival
        }
        outputArrival = outputTarget

        return AEPDCPlan(edgeDelays: edgeDelays, nodeLatency: nodeLatency, totalLatency: outputArrival)
    }

    /// Latency a node's kernel adds, as reported by the node itself.
    public static func intrinsicLatency(of node: AENodeDescriptor, sampleRate: Double) -> Int {
        if node.isBypassed { return 0 }
        switch node.kind {
        case .limiter:
            guard node.limiter.isEnabled else { return 0 }
            // Mirrors CAEDSP: lookahead is clamped to 1.5...5 ms and rounded to samples.
            let milliseconds = min(max(node.limiter.lookaheadMilliseconds, 1.5), 5)
            return Int((milliseconds / 1_000 * sampleRate).rounded())
        case .resampler:
            return node.declaredLatencyFrames
        case .convolver:
            return 0
        default:
            return max(0, node.declaredLatencyFrames)
        }
    }
}

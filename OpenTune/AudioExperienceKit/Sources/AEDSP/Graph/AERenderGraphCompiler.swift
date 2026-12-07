import AEFoundation
import CAEDSP
import Foundation

// MARK: - Compiled graph

/// An executable render graph with all memory allocated up front.
///
/// `process` performs no allocation, takes no locks and never touches the file system. It is the
/// only entry point safe to call from a real-time thread.
public final class CompiledRenderGraph: @unchecked Sendable {
    public let description: AERenderGraphDescription
    public let plan: AEPDCPlan
    public let executionOrder: [Int]

    private var runtimes: [Int: AENodeRuntime] = [:]
    private var nodeOutputs: [Int: AEPlanarBuffer] = [:]
    private var edgeDelays: [AEGraphEdge: AEEdgeDelayLine] = [:]
    private let incomingByNode: [Int: [AEGraphEdge]]
    private let outputEdges: [AEGraphEdge]
    private let mixBuffer: AEPlanarBuffer
    private let outputBuffer: AEPlanarBuffer
    private let maximumInputChannels: Int
    private let requiresFixedBlock: Bool

    public var maximumBlockFrames: Int { description.maximumBlockFrames }
    public var totalLatency: Int { plan.totalLatency }
    public var activeNodeCount: Int { runtimes.values.filter { !$0.isBypassed }.count }
    public var nodeLatencies: [Int: Int] { plan.nodeLatency }
    public var isFixedBlockOnly: Bool { requiresFixedBlock }

    init(description: AERenderGraphDescription) throws(AEError) {
        let graph = try description.validated()
        self.description = graph
        self.plan = try PDCSolver.solve(graph)
        self.executionOrder = try graph.topologicalOrder()

        maximumInputChannels = max(graph.inputChannelCount, graph.nodes.map(\.inputChannelCount).max() ?? 0)
        mixBuffer = AEPlanarBuffer(
            channelCount: max(maximumInputChannels, graph.outputChannelCount),
            capacity: graph.maximumBlockFrames
        )
        outputBuffer = AEPlanarBuffer(channelCount: graph.outputChannelCount, capacity: graph.maximumBlockFrames)

        var fixedBlock = false
        for node in graph.nodes {
            let runtime: AENodeRuntime
            switch node.kind {
            case .source, .splitter, .merger:
                runtime = try AEPassThroughRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .gain:
                runtime = try AEGainRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .biquadCascade:
                runtime = try AEBiquadRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .dynamicEQ, .compressor:
                guard node.compressor.isEffective else {
                    runtime = try AEPassThroughRuntime(
                        node: node,
                        sampleRate: graph.sampleRate,
                        maximumBlockFrames: graph.maximumBlockFrames
                    )
                    break
                }
                runtime = try AECompressorRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .limiter:
                if node.limiter.isEnabled {
                    runtime = try AELimiterRuntime(
                        node: node,
                        sampleRate: graph.sampleRate,
                        maximumBlockFrames: graph.maximumBlockFrames
                    )
                } else {
                    runtime = try AEPassThroughRuntime(
                        node: node,
                        sampleRate: graph.sampleRate,
                        maximumBlockFrames: graph.maximumBlockFrames
                    )
                }
            case .convolver:
                runtime = try AEConvolverRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .crossover4:
                runtime = try AECrossoverRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .spatializer:
                runtime = try AESpatializerRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .stemMixer:
                runtime = try AEStemMixerRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .dither:
                runtime = try AEDitherRuntime(
                    node: node,
                    sampleRate: graph.sampleRate,
                    maximumBlockFrames: graph.maximumBlockFrames
                )
            case .resampler:
                throw .capability(
                    "Node \(node.id) is a resampler. Sample-rate conversion runs at the renderer boundary; "
                        + "use AESampleRateConverter instead of placing it inside a graph."
                )
            }
            runtimes[node.id] = runtime
            nodeOutputs[node.id] = AEPlanarBuffer(
                channelCount: node.outputChannelCount,
                capacity: graph.maximumBlockFrames
            )
            fixedBlock = fixedBlock || runtime.requiresFixedBlock
        }
        requiresFixedBlock = fixedBlock

        var incoming: [Int: [AEGraphEdge]] = [:]
        for node in graph.nodes {
            incoming[node.id] = graph.incomingEdges(to: .node(node.id))
        }
        incomingByNode = incoming
        outputEdges = graph.incomingEdges(to: .output)

        for edge in graph.edges {
            let delay = plan.delay(for: edge)
            guard delay > 0 else { continue }
            let channels: Int
            if case .node(let id) = edge.from, let node = graph.node(id: id) {
                channels = node.outputChannelCount
            } else {
                channels = graph.inputChannelCount
            }
            edgeDelays[edge] = AEEdgeDelayLine(
                channelCount: channels,
                delayFrames: delay,
                maximumBlockFrames: graph.maximumBlockFrames
            )
        }
    }

    // MARK: Processing

    /// Toggles one node's bypass. Control thread only; republish a compiled graph when audio is
    /// running so the render thread observes a consistent snapshot.
    public func setBypass(_ bypassed: Bool, nodeID: Int) {
        runtimes[nodeID]?.isBypassed = bypassed
    }

    public func isBypassed(nodeID: Int) -> Bool {
        runtimes[nodeID]?.isBypassed ?? false
    }

    /// Processes one quantum. Returns `false` when the block size is unsupported (a convolver is
    /// present and `frames` is not `maximumBlockFrames`).
    @discardableResult
    public func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) -> Bool {
        guard frames > 0, frames <= description.maximumBlockFrames else { return false }
        if requiresFixedBlock, frames != description.maximumBlockFrames { return false }

        for id in executionOrder {
            guard let runtime = runtimes[id], let nodeOutput = nodeOutputs[id] else { continue }
            let node = runtime.node
            mixBuffer.clear(frames: frames)

            if let nodeEdges = incomingByNode[id] {
                for edge in nodeEdges {
                    accumulate(edge: edge, input: input, frames: frames, into: mixBuffer, channelCount: node.inputChannelCount)
                }
            }

            if runtime.isBypassed {
                for channel in 0..<node.outputChannelCount {
                    guard let source = mixBuffer.pointers[channel],
                          let destination = nodeOutput.pointers[channel]
                    else { continue }
                    destination.update(from: source, count: frames)
                }
            } else {
                runtime.process(input: mixBuffer.constPointers, output: nodeOutput.pointers, frames: frames)
            }
        }

        outputBuffer.clear(frames: frames)
        for edge in outputEdges {
            accumulate(
                edge: edge,
                input: input,
                frames: frames,
                into: outputBuffer,
                channelCount: description.outputChannelCount
            )
        }
        for channel in 0..<description.outputChannelCount {
            guard let source = outputBuffer.pointers[channel], let destination = output[channel] else { continue }
            destination.update(from: source, count: frames)
        }
        return true
    }

    private func accumulate(
        edge: AEGraphEdge,
        input: UnsafePointer<UnsafePointer<Double>?>,
        frames: Int,
        into destination: AEPlanarBuffer,
        channelCount: Int
    ) {
        let sourcePointers: UnsafePointer<UnsafePointer<Double>?>
        switch edge.from {
        case .input:
            sourcePointers = input
        case .node(let id):
            guard let buffer = nodeOutputs[id] else { return }
            sourcePointers = buffer.constPointers
        case .output:
            return
        }

        if let delayLine = edgeDelays[edge] {
            delayLine.add(
                source: sourcePointers,
                frames: frames,
                destination: destination,
                destinationChannelCount: channelCount
            )
        } else {
            for channel in 0..<min(channelCount, destination.channelCount) {
                guard let source = sourcePointers[channel], let sink = destination.pointers[channel] else { continue }
                for frame in 0..<frames { sink[frame] += source[frame] }
            }
        }
    }
}

// MARK: - Compiler

/// Public entry point for compiling a graph description.
public enum AERenderGraphCompiler {
    public static func compile(_ description: AERenderGraphDescription) throws(AEError) -> CompiledRenderGraph {
        try CompiledRenderGraph(description: description)
    }
}

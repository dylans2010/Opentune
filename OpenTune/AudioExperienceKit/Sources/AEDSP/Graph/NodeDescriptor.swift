import AEFoundation
import Foundation

// MARK: - Node kinds

/// Every node kind the render-graph compiler understands.
///
/// A kind is executable only when its kernel exists in this build; `AERenderGraphCompiler` reports
/// a typed error for anything it cannot honestly run.
public enum AENodeKind: String, Codable, Sendable, CaseIterable, Hashable {
    case source
    case gain
    case biquadCascade
    case dynamicEQ
    case convolver
    case crossover4
    case compressor
    case limiter
    case spatializer
    case stemMixer
    case splitter
    case merger
    case dither
    case resampler

    public var displayName: String {
        switch self {
        case .source: "Source"
        case .gain: "Gain"
        case .biquadCascade: "Parametric EQ"
        case .dynamicEQ: "Dynamic EQ"
        case .convolver: "Convolution"
        case .crossover4: "4-Band Crossover"
        case .compressor: "Compressor"
        case .limiter: "True-Peak Limiter"
        case .spatializer: "Spatializer"
        case .stemMixer: "Stem Mixer"
        case .splitter: "Splitter"
        case .merger: "Merger"
        case .dither: "Dither"
        case .resampler: "Resampler"
        }
    }

    /// Kinds that alter samples. Structural kinds never do.
    public var isProcessing: Bool {
        switch self {
        case .source, .splitter, .merger, .gain: false
        default: true
        }
    }
}

// MARK: - Node parameters

/// Stereo-linked compressor settings.
public struct AECompressorParameters: Codable, Sendable, Hashable {
    public var thresholdDB: Double
    public var ratio: Double
    public var attackMilliseconds: Double
    public var releaseMilliseconds: Double
    public var kneeDB: Double
    public var makeupDB: Double

    public init(
        thresholdDB: Double = -18,
        ratio: Double = 3,
        attackMilliseconds: Double = 15,
        releaseMilliseconds: Double = 180,
        kneeDB: Double = 6,
        makeupDB: Double = 0
    ) {
        self.thresholdDB = thresholdDB
        self.ratio = ratio
        self.attackMilliseconds = attackMilliseconds
        self.releaseMilliseconds = releaseMilliseconds
        self.kneeDB = kneeDB
        self.makeupDB = makeupDB
    }

    public func sanitized() -> AECompressorParameters {
        var copy = self
        copy.thresholdDB = min(max(thresholdDB, -60), 0)
        copy.ratio = min(max(ratio, 1), 20)
        copy.attackMilliseconds = min(max(attackMilliseconds, 0.1), 200)
        copy.releaseMilliseconds = min(max(releaseMilliseconds, 5), 2_000)
        copy.kneeDB = min(max(kneeDB, 0), 24)
        copy.makeupDB = min(max(makeupDB, -12), 24)
        return copy
    }

    public var isEffective: Bool { thresholdDB < 0 && ratio > 1.001 }
}

/// Four-band Linkwitz-Riley crossover with per-band make-up gains.
public struct AECrossoverParameters: Codable, Sendable, Hashable {
    public var lowFrequency: Double
    public var midFrequency: Double
    public var highFrequency: Double
    public var order: Int
    public var bandGainsDB: [Double]

    public init(
        lowFrequency: Double = 180,
        midFrequency: Double = 1_200,
        highFrequency: Double = 6_000,
        order: Int = 4,
        bandGainsDB: [Double] = [0, 0, 0, 0]
    ) {
        self.lowFrequency = lowFrequency
        self.midFrequency = midFrequency
        self.highFrequency = highFrequency
        self.order = order
        self.bandGainsDB = bandGainsDB
    }

    public func sanitized() -> AECrossoverParameters {
        var copy = self
        copy.lowFrequency = min(max(lowFrequency, 20), 800)
        copy.midFrequency = max(midFrequency, copy.lowFrequency * 1.5)
        copy.highFrequency = max(highFrequency, copy.midFrequency * 1.5)
        copy.order = order == 8 ? 8 : 4
        var gains = bandGainsDB.prefix(4).map { min(max($0, -24), 24) }
        while gains.count < 4 { gains.append(0) }
        copy.bandGainsDB = gains
        return copy
    }
}

/// Stereo object spatialisation: two virtual objects are encoded into an HOA soundfield and
/// decoded to the configured speaker layout. This is speaker decoding, not HRTF binaural
/// rendering; `AESpatial` owns measured-HRTF rendering.
public struct AESpatialNodeParameters: Codable, Sendable, Hashable {
    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var spreadDegrees: Double
    public var order: Int
    public var speakerAzimuths: [Double]
    public var speakerElevations: [Double]

    public init(
        azimuthDegrees: Double = 0,
        elevationDegrees: Double = 0,
        spreadDegrees: Double = 0,
        order: Int = 1,
        speakerAzimuths: [Double] = [-30, 30],
        speakerElevations: [Double] = [0, 0]
    ) {
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.spreadDegrees = spreadDegrees
        self.order = order
        self.speakerAzimuths = speakerAzimuths
        self.speakerElevations = speakerElevations
    }

    public func sanitized() -> AESpatialNodeParameters {
        var copy = self
        copy.azimuthDegrees = min(max(azimuthDegrees, -180), 180)
        copy.elevationDegrees = min(max(elevationDegrees, -90), 90)
        copy.spreadDegrees = min(max(spreadDegrees, 0), 360)
        copy.order = min(max(order, 1), 3)
        if copy.speakerAzimuths.count != copy.speakerElevations.count || copy.speakerAzimuths.isEmpty {
            copy.speakerAzimuths = [-30, 30]
            copy.speakerElevations = [0, 0]
        }
        return copy
    }
}

/// One stem inside a `stemMixer` node.
public struct AEStemMix: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var gainDB: Double
    /// -1 hard left ... +1 hard right.
    public var pan: Double
    public var isMuted: Bool
    public var isSoloed: Bool

    public init(
        id: String,
        name: String,
        gainDB: Double = 0,
        pan: Double = 0,
        isMuted: Bool = false,
        isSoloed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.gainDB = gainDB
        self.pan = pan
        self.isMuted = isMuted
        self.isSoloed = isSoloed
    }

    public var linearGain: Double { isMuted ? 0 : pow(10, min(max(gainDB, -60), 6) / 20) }
}

// MARK: - Node descriptor

/// A single immutable node in a render graph description.
public struct AENodeDescriptor: Sendable, Hashable, Identifiable {
    public var id: Int
    public var name: String
    public var kind: AENodeKind
    public var inputChannelCount: Int
    public var outputChannelCount: Int
    public var isBypassed: Bool
    public var gainDB: Double
    public var eqBands: [AEEQBand]
    public var filterOrder: Int
    public var limiter: AELimiterConfiguration
    public var compressor: AECompressorParameters
    public var crossover: AECrossoverParameters
    public var spatial: AESpatialNodeParameters
    public var stems: [AEStemMix]
    public var impulseResponse: [Double]
    public var ditherBits: Int
    public var ditherMode: AEDSPConfiguration.DitherMode
    public var delayMilliseconds: Double
    public var resampleInputRate: Double
    public var resampleOutputRate: Double
    /// Latency the kernel adds beyond what the compiler can query directly.
    public var declaredLatencyFrames: Int

    public init(
        id: Int,
        name: String,
        kind: AENodeKind,
        inputChannelCount: Int = 2,
        outputChannelCount: Int = 2,
        isBypassed: Bool = false,
        gainDB: Double = 0,
        eqBands: [AEEQBand] = [],
        filterOrder: Int = 4,
        limiter: AELimiterConfiguration = AELimiterConfiguration(),
        compressor: AECompressorParameters = AECompressorParameters(),
        crossover: AECrossoverParameters = AECrossoverParameters(),
        spatial: AESpatialNodeParameters = AESpatialNodeParameters(),
        stems: [AEStemMix] = [],
        impulseResponse: [Double] = [],
        ditherBits: Int = 24,
        ditherMode: AEDSPConfiguration.DitherMode = .tpdf,
        delayMilliseconds: Double = 0,
        resampleInputRate: Double = 0,
        resampleOutputRate: Double = 0,
        declaredLatencyFrames: Int = 0
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.inputChannelCount = inputChannelCount
        self.outputChannelCount = outputChannelCount
        self.isBypassed = isBypassed
        self.gainDB = gainDB
        self.eqBands = eqBands
        self.filterOrder = filterOrder
        self.limiter = limiter
        self.compressor = compressor
        self.crossover = crossover
        self.spatial = spatial
        self.stems = stems
        self.impulseResponse = impulseResponse
        self.ditherBits = ditherBits
        self.ditherMode = ditherMode
        self.delayMilliseconds = delayMilliseconds
        self.resampleInputRate = resampleInputRate
        self.resampleOutputRate = resampleOutputRate
        self.declaredLatencyFrames = declaredLatencyFrames
    }
}

// MARK: - Endpoints and edges

/// One end of a graph edge.
public enum AEGraphEndpoint: Hashable, Sendable {
    case input
    case node(Int)
    case output
}

public struct AEGraphEdge: Hashable, Sendable {
    public var from: AEGraphEndpoint
    public var to: AEGraphEndpoint

    public init(from: AEGraphEndpoint, to: AEGraphEndpoint) {
        self.from = from
        self.to = to
    }
}

// MARK: - Description

/// A complete, immutable render-graph description.
public struct AERenderGraphDescription: Sendable, Hashable {
    public var sampleRate: Double
    public var maximumBlockFrames: Int
    public var inputChannelCount: Int
    public var outputChannelCount: Int
    public var nodes: [AENodeDescriptor]
    public var edges: [AEGraphEdge]

    public init(
        sampleRate: Double,
        maximumBlockFrames: Int = 256,
        inputChannelCount: Int = 2,
        outputChannelCount: Int = 2,
        nodes: [AENodeDescriptor] = [],
        edges: [AEGraphEdge] = []
    ) {
        self.sampleRate = sampleRate
        self.maximumBlockFrames = maximumBlockFrames
        self.inputChannelCount = inputChannelCount
        self.outputChannelCount = outputChannelCount
        self.nodes = nodes
        self.edges = edges
    }

    public func node(id: Int) -> AENodeDescriptor? {
        nodes.first { $0.id == id }
    }

    public var outputNode: AENodeDescriptor? {
        guard let last = edges.last(where: { $0.to == .output }) else { return nil }
        if case .node(let id) = last.from { return node(id: id) }
        return nil
    }

    public func incomingEdges(to endpoint: AEGraphEndpoint) -> [AEGraphEdge] {
        edges.filter { $0.to == endpoint }
    }

    public func outgoingEdges(from endpoint: AEGraphEndpoint) -> [AEGraphEdge] {
        edges.filter { $0.from == endpoint }
    }

    /// Validates identity, endpoint shape, channel agreement, connectivity and acyclicity.
    public func validated() throws(AEError) -> AERenderGraphDescription {
        guard sampleRate >= 8_000, sampleRate <= 768_000 else {
            throw .invalid("Sample rate \(sampleRate) Hz is outside the supported range.")
        }
        guard (16...AELimits.maximumBlockSize).contains(maximumBlockFrames) else {
            throw .invalid("Block size \(maximumBlockFrames) is outside 16...\(AELimits.maximumBlockSize).")
        }
        guard (1...AELimits.maximumChannels).contains(inputChannelCount),
              (1...AELimits.maximumChannels).contains(outputChannelCount)
        else {
            throw .invalid("Channel counts must be between 1 and \(AELimits.maximumChannels).")
        }
        guard !nodes.isEmpty else {
            throw .invalid("A render graph needs at least one node.")
        }

        var seen = Set<Int>()
        for node in nodes {
            guard seen.insert(node.id).inserted else {
                throw .invalid("Duplicate node id \(node.id).")
            }
            guard node.id >= 0 else {
                throw .invalid("Node ids must be non-negative (got \(node.id)).")
            }
            guard (1...AELimits.maximumChannels).contains(node.inputChannelCount),
                  (1...AELimits.maximumChannels).contains(node.outputChannelCount)
            else {
                throw .invalid("Node \(node.id) has an invalid channel count.")
            }
            if node.kind == .stemMixer {
                guard !node.stems.isEmpty else {
                    throw .invalid("Stem mixer \(node.id) needs at least one stem.")
                }
                guard node.inputChannelCount == node.stems.count * 2, node.outputChannelCount == 2 else {
                    throw .invalid("Stem mixer \(node.id) expects \(node.stems.count * 2) input and 2 output channels.")
                }
            }
            if node.kind == .convolver, node.impulseResponse.isEmpty {
                throw .invalid("Convolver \(node.id) has no impulse response.")
            }
            if node.kind == .spatializer, node.inputChannelCount != 2 || node.outputChannelCount != 2 {
                throw .invalid("Spatializer \(node.id) currently accepts stereo in and stereo out.")
            }
        }

        var outputCount = 0
        var inputEdges = 0
        for edge in edges {
            switch edge.from {
            case .output:
                throw .invalid("The graph output cannot be an edge source.")
            case .node(let id):
                guard seen.contains(id) else { throw .invalid("Edge references unknown node \(id).") }
            case .input:
                break
            }
            switch edge.to {
            case .input:
                throw .invalid("The graph input cannot be an edge destination.")
            case .node(let id):
                guard seen.contains(id) else { throw .invalid("Edge references unknown node \(id).") }
            case .output:
                outputCount += 1
            }
            if case .input = edge.from { inputEdges += 1 }
        }
        guard inputEdges > 0 else {
            throw .invalid("No edge leaves the graph input.")
        }
        guard outputCount == 1 else {
            throw .invalid("A render graph must have exactly one edge to the output (found \(outputCount)).")
        }

        // Channel agreement per edge.
        for edge in edges {
            let destinationChannels: Int?
            switch edge.to {
            case .input:
                destinationChannels = inputChannelCount
            case .node(let id):
                destinationChannels = node(id: id)?.inputChannelCount
            case .output:
                destinationChannels = outputChannelCount
            }
            let sourceChannels: Int?
            switch edge.from {
            case .input:
                sourceChannels = inputChannelCount
            case .node(let id):
                sourceChannels = node(id: id)?.outputChannelCount
            case .output:
                sourceChannels = nil
            }
            if let sourceChannels, let destinationChannels, sourceChannels != destinationChannels {
                throw .invalid(
                    "Channel mismatch on edge \(edge.from) → \(edge.to): \(sourceChannels) vs \(destinationChannels)."
                )
            }
        }

        // Reachability from the input.
        var reached = Set<Int>()
        var frontier: [AEGraphEndpoint] = [.input]
        while let endpoint = frontier.popLast() {
            for edge in outgoingEdges(from: endpoint) {
                if case .node(let id) = edge.to, reached.insert(id).inserted {
                    frontier.append(.node(id))
                }
            }
        }
        for node in nodes where !reached.contains(node.id) {
            throw .invalid("Node \(node.id) is not reachable from the graph input.")
        }

        // Acyclicity via Kahn's algorithm.
        var indegree: [Int: Int] = [:]
        for node in nodes { indegree[node.id] = 0 }
        for edge in edges {
            guard case .node(let id) = edge.to, case .node = edge.from else { continue }
            indegree[id, default: 0] += 1
        }
        var queue = nodes.map(\.id).filter { indegree[$0] == 0 }
        var visited = 0
        while let id = queue.popLast() {
            visited += 1
            for edge in outgoingEdges(from: .node(id)) {
                if case .node(let next) = edge.to, let degree = indegree[next] {
                    let updated = degree - 1
                    indegree[next] = updated
                    if updated == 0 { queue.append(next) }
                }
            }
        }
        guard visited == nodes.count else {
            throw .invalid("The render graph contains a cycle.")
        }

        return self
    }

    /// Topological order of node ids (stable for equal indegrees).
    public func topologicalOrder() throws(AEError) -> [Int] {
        var indegree: [Int: Int] = [:]
        for node in nodes { indegree[node.id] = 0 }
        for edge in edges {
            guard case .node(let id) = edge.to, case .node = edge.from else { continue }
            indegree[id, default: 0] += 1
        }
        var ready = nodes.map(\.id).filter { indegree[$0] == 0 }.sorted()
        var order: [Int] = []
        while !ready.isEmpty {
            let id = ready.removeFirst()
            order.append(id)
            for edge in outgoingEdges(from: .node(id)) {
                if case .node(let next) = edge.to, let degree = indegree[next] {
                    let updated = degree - 1
                    indegree[next] = updated
                    if updated == 0 { ready.append(next); ready.sort() }
                }
            }
        }
        guard order.count == nodes.count else {
            throw .invalid("The render graph contains a cycle.")
        }
        return order
    }

    // MARK: Builder conveniences

    public static func linearChain(
        sampleRate: Double,
        blockFrames: Int = 256,
        channels: Int = 2,
        nodes: [AENodeDescriptor]
    ) -> AERenderGraphDescription {
        var edges: [AEGraphEdge] = []
        var previous: AEGraphEndpoint = .input
        for node in nodes {
            edges.append(AEGraphEdge(from: previous, to: .node(node.id)))
            previous = .node(node.id)
        }
        edges.append(AEGraphEdge(from: previous, to: .output))
        return AERenderGraphDescription(
            sampleRate: sampleRate,
            maximumBlockFrames: blockFrames,
            inputChannelCount: channels,
            outputChannelCount: channels,
            nodes: nodes,
            edges: edges
        )
    }
}

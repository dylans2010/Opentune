import Foundation
import AEFoundation

// MARK: - Assembler input

/// Everything the signal-path inspector is allowed to state, supplied by the playback host.
public struct AESignalPathInput: Sendable {
    public var source: AESourceProvenance?
    public var decoderName: String
    public var processingMode: AEProcessingMode
    /// Active DSP stages in execution order. Bypassed stages are ignored.
    public var stages: [AESignalPathNode]
    public var sourceSampleRate: Double
    public var outputSampleRate: Double
    public var sourceBitDepth: Int
    public var outputBitDepth: Int?
    public var route: AEHardwareRoute?
    public var isSoftwareVolumeActive: Bool
    public var isRateMatched: Bool
    public var isExclusive: Bool
    /// Extra truthful limitations reported by the host (e.g. an HLS transport).
    public var notes: [String]

    public init(
        source: AESourceProvenance? = nil,
        decoderName: String,
        processingMode: AEProcessingMode,
        stages: [AESignalPathNode] = [],
        sourceSampleRate: Double,
        outputSampleRate: Double,
        sourceBitDepth: Int = 16,
        outputBitDepth: Int? = nil,
        route: AEHardwareRoute? = nil,
        isSoftwareVolumeActive: Bool = false,
        isRateMatched: Bool = false,
        isExclusive: Bool = false,
        notes: [String] = []
    ) {
        self.source = source
        self.decoderName = decoderName
        self.processingMode = processingMode
        self.stages = stages
        self.sourceSampleRate = sourceSampleRate
        self.outputSampleRate = outputSampleRate
        self.sourceBitDepth = sourceBitDepth
        self.outputBitDepth = outputBitDepth
        self.route = route
        self.isSoftwareVolumeActive = isSoftwareVolumeActive
        self.isRateMatched = isRateMatched
        self.isExclusive = isExclusive
        self.notes = notes
    }
}

// MARK: - Assembler

/// Builds the honest, verifiable account of one playback session.
///
/// The classifying rules are intentionally conservative: `bitPerfectHardwarePath` requires Original
/// Audio, no active processing, no software volume scaling, a rate-matched exclusive wired DAC and
/// no application resampling. Anything less is reported as unprocessed output or an enhanced path.
public struct RealTimeSignalPathAssembler: Sendable {
    public init() {}

    public func assemble(_ input: AESignalPathInput) -> AESignalPathReport {
        let activeStages = input.stages.filter { !$0.isBypassed }
        let isOriginal = input.processingMode == .originalAudio
        let resampleDelta = abs(input.sourceSampleRate - input.outputSampleRate)
        let isResampling = resampleDelta > 0.5
        let route = input.route
        let isWireless = route?.transport.isWireless ?? false
        let isWiredDigital = route.map { $0.transport == .usbDAC || $0.transport == .thunderbolt } ?? false
        let bitDepthChanged = input.outputBitDepth.map { $0 != input.sourceBitDepth } ?? false

        var nodes: [AESignalPathNode] = []
        let container = input.source?.sourceContainer ?? "unknown"
        let codec = input.source?.sourceCodec ?? "unknown"
        nodes.append(
            AESignalPathNode(
                id: "source",
                title: "Source",
                detail: "\(container.uppercased()) · \(codec) · \(Int(input.sourceSampleRate)) Hz · \(input.sourceBitDepth)-bit",
                role: .source
            )
        )
        if let digest = input.source?.sourceDigest, !digest.isEmpty {
            nodes.append(
                AESignalPathNode(
                    id: "integrity",
                    title: "Integrity",
                    detail: "SHA-256 \(String(digest.prefix(16)))… verified",
                    role: .integrity
                )
            )
        }
        nodes.append(
            AESignalPathNode(
                id: "decoder",
                title: "Decoder",
                detail: input.decoderName,
                role: .decoder
            )
        )

        if isOriginal {
            nodes.append(
                AESignalPathNode(
                    id: "processing-bypass",
                    title: "Processing",
                    detail: "Bypassed (Original Audio Mode)",
                    role: .processing,
                    isBypassed: true
                )
            )
        } else if activeStages.isEmpty {
            nodes.append(
                AESignalPathNode(
                    id: "processing-none",
                    title: "Processing",
                    detail: "No active stages",
                    role: .processing,
                    isBypassed: true
                )
            )
        } else {
            nodes.append(contentsOf: activeStages)
        }

        if isResampling {
            nodes.append(
                AESignalPathNode(
                    id: "resampling",
                    title: "Resampling",
                    detail: "\(String(format: "%.0f", input.sourceSampleRate)) Hz → \(String(format: "%.0f", input.outputSampleRate)) Hz",
                    role: .resampling
                )
            )
        }
        if bitDepthChanged, let outputBitDepth = input.outputBitDepth {
            nodes.append(
                AESignalPathNode(
                    id: "dithering",
                    title: "Dithering / Quantization",
                    detail: "\(input.sourceBitDepth)-bit → \(outputBitDepth)-bit",
                    role: .dithering
                )
            )
        }
        if input.isSoftwareVolumeActive {
            nodes.append(
                AESignalPathNode(
                    id: "volume",
                    title: "Volume",
                    detail: "Software scaling active",
                    role: .volume
                )
            )
        }
        if let route {
            nodes.append(
                AESignalPathNode(
                    id: "transport",
                    title: "Output Route",
                    detail: route.displayName + (input.isExclusive ? " [Exclusive]" : ""),
                    role: .transport
                )
            )
            nodes.append(
                AESignalPathNode(
                    id: "hardware",
                    title: "Hardware",
                    detail: "\(route.transport.displayName) · \(Int(route.nominalSampleRate)) Hz",
                    role: .hardware
                )
            )
        }

        var limitations = input.notes
        if let route, route.transport.isWireless {
            limitations.append(
                "\(route.transport.displayName) compresses or re-encodes the stream; bit-perfect delivery to the headphones is not possible."
            )
        }
        if let codec = route?.transportCodec, !codec.isEmpty {
            limitations.append("Transport codec reported by the system: \(codec).")
        }
        if isResampling {
            limitations.append(
                "Sample rate is converted from \(String(format: "%.0f", input.sourceSampleRate)) Hz to \(String(format: "%.0f", input.outputSampleRate)) Hz."
            )
        }
        if input.isSoftwareVolumeActive {
            if route?.supportsHardwareVolume == true {
                limitations.append("Software volume scaling is active even though the device supports hardware volume.")
            } else {
                limitations.append("Software volume scaling is active.")
            }
        }
        if route == nil {
            limitations.append("Output hardware was not identified, so the hardware path cannot be verified.")
        }
        if isOriginal, isWiredDigital, !input.isExclusive {
            limitations.append("Exclusive device access is off; the operating system mixer may alter samples.")
        }
        if isOriginal, isWiredDigital, input.isExclusive, !input.isRateMatched {
            limitations.append("The output device is not running at the source sample rate.")
        }
        if let source = input.source, source.isLossyOrigin {
            limitations.append("The source is lossy; processing does not restore information that was never encoded.")
        }

        let fidelity: AEFidelityClass
        if !isOriginal || !activeStages.isEmpty {
            fidelity = .enhancedAudioExperience
        } else if route == nil {
            fidelity = isResampling ? .unprocessedApplicationOutput : .bitPerfectDecoding
        } else if isWiredDigital, input.isExclusive, input.isRateMatched,
                  !isResampling, !input.isSoftwareVolumeActive, !isWireless,
                  input.outputBitDepth.map({ $0 == input.sourceBitDepth }) ?? true {
            fidelity = .bitPerfectHardwarePath
        } else {
            fidelity = .unprocessedApplicationOutput
        }

        return AESignalPathReport(
            nodes: nodes,
            fidelity: fidelity,
            source: input.source,
            decoderName: input.decoderName,
            outputSampleRate: input.outputSampleRate,
            hardwareRoute: route.map { "\($0.name) · \($0.transport.displayName)" },
            limitations: limitations
        )
    }
}

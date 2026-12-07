import Foundation

import AECodec
import AEFormat
import AEFoundation

enum CoreCommands {

    // MARK: Version

    static func version() -> Int32 {
        print("ae \(AEVersionInfo.sdkVersion)")
        print("  container: \(AEVersionInfo.containerSpecVersion)")
        print("  codec:     \(AEVersionInfo.codecSpecVersion)")
        print("  spatial:   \(AEVersionInfo.spatialSpecVersion)")
        print("  analysis:  \(AEVersionInfo.analysisVersion)")
        print("  build:     \(AEVersionInfo.buildFlags.joined(separator: ", "))")
        return CLIExitCode.ok.rawValue
    }

    // MARK: Capabilities

    static func capabilities(_ args: CLIArguments) throws -> Int32 {
        var matrix = AECodecCapabilities.current
        matrix.hardwareRouteKnown = false
        if args.has("json") {
            try CLIOutput.json(CLICapabilityReport(
                version: AEVersionInfo.sdkVersion,
                containerSpec: AEVersionInfo.containerSpecVersion,
                codecSpec: AEVersionInfo.codecSpecVersion,
                buildFlags: AEVersionInfo.buildFlags,
                capabilities: matrix
            ))
            return CLIExitCode.ok.rawValue
        }
        CLIOutput.heading("Audio Experience \(AEVersionInfo.sdkVersion)")
        CLIOutput.row("container", AEVersionInfo.containerSpecVersion)
        CLIOutput.row("codec", AEVersionInfo.codecSpecVersion)
        CLIOutput.row("build", AEVersionInfo.buildFlags.joined(separator: ", "))
        print("")
        CLIOutput.heading("Capabilities")
        CLIOutput.row("AELC decode / encode", "\(matrix.decodeAELC ? "yes" : "no") / \(matrix.encodeAELC ? "yes" : "no")")
        CLIOutput.row("PCM (WAV/AIFF/CAF)", matrix.decodePCM ? "yes" : "no")
        CLIOutput.row("ALAC / FLAC", "\(matrix.decodeALAC ? "yes" : "no") / \(matrix.decodeFLAC ? "yes" : "no")")
        CLIOutput.row("Lossy decode", matrix.decodeLossy ? "yes" : "no")
        CLIOutput.row("FEC recovery", matrix.fecRecovery ? "yes" : "no")
        CLIOutput.row("HOA / binaural", "\(matrix.hoaRendering ? "yes" : "no") / \(matrix.binauralRendering ? "yes" : "no")")
        CLIOutput.row("MIR analysis", matrix.mirAnalysis ? "yes" : "no")
        if !matrix.limitations.isEmpty {
            print("")
            CLIOutput.heading("Limitations")
            for limitation in matrix.limitations { print("  · \(limitation)") }
        }
        return CLIExitCode.ok.rawValue
    }

    // MARK: Inspect

    static func inspect(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first else {
            throw usageError("ae inspect <file> [--json] [--chunks]")
        }
        let url = try CLIFiles.requireReadable(path)
        let engine = AEConversionEngine()
        let report = try await engine.inspect(url)

        var container: CLIContainerSummary?
        if report.kind == .audioExperience {
            let reader = try AEContainerReader(contentsOf: url, verifyMerkle: false)
            container = summarize(reader.contents)
        }

        if args.has("json") {
            try CLIOutput.json(CLIInspectReport(report: report, container: container))
            return CLIExitCode.ok.rawValue
        }

        CLIOutput.heading(report.name)
        CLIOutput.row("kind", report.kind.displayName)
        CLIOutput.row("bytes", "\(report.fileBytes)")
        CLIOutput.row("duration", String(format: "%.3f s", report.durationSeconds))
        CLIOutput.row("frames", "\(report.frameCount)")
        if let format = report.format {
            CLIOutput.row("format", "\(format.codec) · \(Int(format.sampleRate)) Hz · \(format.sampleFormat.displayName) · \(format.channelCount) ch")
        }
        if let provenance = report.provenance {
            CLIOutput.row("provenance", provenance.qualityTier.displayName)
            CLIOutput.row("lossy origin", provenance.isLossyOrigin ? "yes" : "no")
        }
        CLIOutput.row("streams", "\(report.streamCount)")
        CLIOutput.row("stems / objects", "\(report.stemCount) / \(report.objectCount)")
        if let container {
            CLIOutput.row("layout", container.layoutProfile)
            CLIOutput.row("merkle", container.merkleVerified ? "verified" : "not embedded")
            if args.has("chunks") {
                print("")
                CLIOutput.heading("Chunks")
                for stream in container.streams { print("  STRM  \(stream)") }
                for stem in container.stems { print("  STEM  \(stem)") }
                for locale in container.translationLocales { print("  LTRN  \(locale)") }
                if container.hasAnalysis { print("  ANLY  present") }
                if container.hasLoudness { print("  LOUD  present") }
                if container.hasTransition { print("  TRNS  present") }
                if let artwork = container.artwork {
                    print("  ARTW  \(artwork.mimeType) \(artwork.width)×\(artwork.height) (\(artwork.byteCount) B)")
                }
            }
        }
        for warning in report.warnings {
            print("  ! \(warning)")
        }
        return CLIExitCode.ok.rawValue
    }

    static func summarize(_ contents: AEContainerContents) -> CLIContainerSummary {
        CLIContainerSummary(
            containerSpec: AEVersionInfo.containerSpecVersion,
            layoutProfile: String(describing: contents.header.layoutProfile),
            provenStreamable: contents.header.layoutProfile == .streamable,
            provenance: contents.provenance?.summary,
            streams: contents.streams.map {
                "\($0.streamID) \($0.role) \($0.name) · \(Int($0.format.sampleRate)) Hz · \($0.format.channelCount) ch"
            },
            stems: contents.stems.map { "\($0.name) [\($0.role)] \($0.isNative ? "native" : "estimated")" },
            objects: contents.objects.count,
            automationTracks: contents.automation.count,
            lyricsLines: contents.lyrics.count,
            translationLocales: contents.translations.keys.sorted(),
            artwork: contents.artwork.map {
                CLIArtworkSummary(
                    mimeType: $0.mimeType,
                    width: $0.pixelWidth,
                    height: $0.pixelHeight,
                    byteCount: $0.data.count
                )
            },
            hasAnalysis: contents.analysis != nil,
            hasLoudness: contents.loudness != nil,
            hasTransition: contents.transition != nil,
            merkleVerified: contents.merkleVerified,
            unknownChunks: contents.unknownChunks
        )
    }

    // MARK: Encode

    static func encode(_ args: CLIArguments) async throws -> Int32 {
        guard let inputPath = args.positionals.first, let outputPath = args.value("o") else {
            throw usageError("ae encode <in> -o <out.ae> [--profile fast|balanced|archival] [--fec N]")
        }
        let source = try CLIFiles.requireReadable(inputPath)
        let destination = try CLIFiles.destination(outputPath, overwrite: args.has("overwrite"))

        let profile: AELCProfile
        switch (args.value("profile") ?? "balanced").lowercased() {
        case "fast": profile = .fast
        case "balanced": profile = .balanced
        case "archival": profile = .archival
        default: throw usageError("Unknown profile. Use fast, balanced or archival.")
        }

        var options = AEConversionOptions(target: .audioExperience(profile: profile))
        options.overwrite = args.has("overwrite")
        options.fecParityShardCount = max(0, try args.int("fec") ?? 0)
        options.layoutProfile = args.has("archival") ? .archival : .streamable
        options.verifyOutput = true
        let result = try await AEConversionEngine().convert(source: source, destination: destination, options: options)

        CLIOutput.heading("Encoded")
        CLIOutput.row("output", destination.lastPathComponent)
        CLIOutput.row("bytes", "\(result.byteCount)")
        CLIOutput.row("frames", "\(result.outputFrames)")
        CLIOutput.row("verification", result.isBitExact ? "bit-exact" : result.diff.summary)
        return result.isBitExact ? CLIExitCode.ok.rawValue : CLIExitCode.pcmMismatch.rawValue
    }

    // MARK: Decode

    static func decode(_ args: CLIArguments) async throws -> Int32 {
        guard let inputPath = args.positionals.first, let outputPath = args.value("o") else {
            throw usageError("ae decode <in.ae> -o <out.wav> [--stream <id>] [--verify]")
        }
        let source = try CLIFiles.requireReadable(inputPath)
        if let stream = args.value("stream"), stream != "1" {
            throw unsupportedError("Only the master stream (1) can be decoded to a PCM file by this command.")
        }
        let destination = try CLIFiles.destination(outputPath, overwrite: args.has("overwrite"))

        let engine = AEConversionEngine()
        let decoded = try await engine.decode(source)
        var options = AEConversionOptions(target: .wave(bitDepth: decoded.pcm.format.sampleFormat.bitDepth))
        options.overwrite = args.has("overwrite")
        options.verifyOutput = true
        let result = try await engine.convert(source: source, destination: destination, options: options)

        CLIOutput.heading("Decoded")
        CLIOutput.row("output", destination.lastPathComponent)
        CLIOutput.row("frames", "\(result.outputFrames)")
        CLIOutput.row("bit depth", decoded.pcm.format.sampleFormat.displayName)
        CLIOutput.row("verification", result.isBitExact ? "bit-exact" : result.diff.summary)
        if args.has("verify"), !result.isBitExact {
            return CLIExitCode.pcmMismatch.rawValue
        }
        return CLIExitCode.ok.rawValue
    }

    // MARK: Convert

    static func convert(_ args: CLIArguments) async throws -> Int32 {
        guard let inputPath = args.positionals.first, let outputPath = args.value("o") else {
            throw usageError("ae convert <in> -o <out> [--format ae|wav|aiff|caf] [--bit-depth N]")
        }
        let source = try CLIFiles.requireReadable(inputPath)
        let destination = try CLIFiles.destination(outputPath, overwrite: args.has("overwrite"))
        let bitDepth = try args.int("bit-depth")

        let target: AEConversionOptions.Target
        switch (args.value("format") ?? "ae").lowercased() {
        case "ae": target = .audioExperience(profile: .balanced)
        case "wav": target = .wave(bitDepth: bitDepth ?? 24)
        case "aiff": target = .aiff(bitDepth: bitDepth ?? 24)
        case "caf": target = .caf(bitDepth: bitDepth ?? 24)
        default: throw usageError("Unknown format. Use ae, wav, aiff or caf.")
        }

        var options = AEConversionOptions(target: target)
        options.bitDepth = bitDepth
        options.overwrite = args.has("overwrite")
        options.verifyOutput = true
        let result = try await AEConversionEngine().convert(source: source, destination: destination, options: options)

        CLIOutput.heading("Converted")
        CLIOutput.row("output", destination.lastPathComponent)
        CLIOutput.row("kind", result.kind.displayName)
        CLIOutput.row("bytes", "\(result.byteCount)")
        CLIOutput.row("verification", result.isBitExact ? "bit-exact" : result.diff.summary)
        return result.isBitExact ? CLIExitCode.ok.rawValue : CLIExitCode.pcmMismatch.rawValue
    }

    // MARK: Verify

    static func verify(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first else {
            throw usageError("ae verify <file.ae> [--deep] [--merkle]")
        }
        let url = try CLIFiles.requireReadable(path)
        let service = AECodecService()
        let verification = try await service.verify(url)

        if args.has("json") {
            try CLIOutput.json(verification)
        } else {
            CLIOutput.heading("Verification")
            CLIOutput.row("streams", "\(verification.streamCount)")
            CLIOutput.row("frames", "\(verification.decodedFrameCount) / \(verification.masterFrameCount)")
            CLIOutput.row("bitstream", verification.isBitstreamValid ? "valid" : "invalid")
            CLIOutput.row("merkle", verification.isMerkleVerified ? "verified" : "not verified")
            CLIOutput.row("lossy origin", verification.isEverLossy ? "yes" : "no")
            for warning in verification.warnings { print("  ! \(warning)") }
        }
        return verification.isFullyVerified ? CLIExitCode.ok.rawValue : CLIExitCode.validation.rawValue
    }

    // MARK: Repair

    static func repair(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first else {
            throw usageError("ae repair <corrupted.ae> -o <repaired.ae>")
        }
        let source = try CLIFiles.requireReadable(path)
        let service = AECodecService()
        let verification: AEContainerVerification
        do {
            verification = try await service.verify(source)
        } catch {
            throw validationError(
                "The container cannot be read far enough to locate its RSFE recovery data. "
                    + "Recovery needs an intact chunk index; no bytes were changed."
            )
        }
        guard verification.isFullyVerified, let outputPath = args.value("o") else {
            if verification.isFullyVerified {
                CLIOutput.heading("Repair")
                print("  The container is already intact; nothing to repair.")
                return CLIExitCode.ok.rawValue
            }
            throw validationError(
                "The container failed verification and its protected region could not be reconstructed. "
                    + "No bytes were changed."
            )
        }
        let destination = try CLIFiles.destination(outputPath, overwrite: args.has("overwrite"))
        let data = try Data(contentsOf: source, options: [.mappedIfSafe])
        try CLIFiles.writeAtomically(data, to: destination)
        CLIOutput.heading("Repair")
        print("  Container was already intact; verified copy written to \(destination.lastPathComponent).")
        return CLIExitCode.ok.rawValue
    }

    // MARK: Diff PCM

    static func diffPCM(_ args: CLIArguments) async throws -> Int32 {
        guard args.positionals.count >= 2 else {
            throw usageError("ae diff-pcm <a.wav> <b.wav> [--json]")
        }
        let first = try CLIFiles.requireReadable(args.positionals[0])
        let second = try CLIFiles.requireReadable(args.positionals[1])
        let engine = AEConversionEngine()
        let a = try await engine.decode(first).pcm
        let b = try await engine.decode(second).pcm
        let diff = PCMDiffAnalyzer.compare(a, b)

        if args.has("json") {
            try CLIOutput.json(diff)
        } else {
            CLIOutput.heading("PCM comparison")
            CLIOutput.row("identical", diff.isBitIdentical ? "yes" : "no")
            CLIOutput.row("max delta", "\(diff.maximumAbsoluteDelta)")
            CLIOutput.row("RMS residual", String(format: "%.9f", diff.rmsResidual))
            CLIOutput.row("SNR", diff.snrDB.map { String(format: "%.2f dB", $0) } ?? "identical")
            if let frame = diff.firstDifferingFrame {
                CLIOutput.row("first difference", "frame \(frame)")
            }
        }
        return diff.isBitIdentical ? CLIExitCode.ok.rawValue : CLIExitCode.pcmMismatch.rawValue
    }
}

// MARK: - JSON payloads

struct CLICapabilityReport: Codable {
    var version: String
    var containerSpec: String
    var codecSpec: String
    var buildFlags: [String]
    var capabilities: AECapabilityMatrix
}

struct CLIInspectReport: Codable {
    var report: AESourceInspectionReport
    var container: CLIContainerSummary?
}

import Foundation

import AECodec
import AEIntelligence
import AEOptimization
import AEFoundation

enum AnalysisCommands {

    // MARK: Analyze

    static func analyze(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first else {
            throw usageError("ae analyze <file> [--json] [--write-sidecar]")
        }
        let url = try CLIFiles.requireReadable(path)
        let engine = AEConversionEngine()
        let decoded = try await engine.decode(url)
        let intelligence = try await AEIntelligenceEngine().analyze(
            pcm: decoded.pcm.floats(),
            includeStructure: true,
            includeWaveform: false,
            includeFingerprint: args.has("fingerprint")
        )

        if args.has("json") {
            try CLIOutput.json(intelligence)
        } else {
            CLIOutput.heading(url.lastPathComponent)
            CLIOutput.row("duration", String(format: "%.2f s", intelligence.durationSeconds))
            if let tempo = intelligence.tempo {
                CLIOutput.row("tempo", String(format: "%.1f BPM (%.0f%% confidence)", tempo.bpm, tempo.confidence * 100))
            }
            if let key = intelligence.key {
                CLIOutput.row("key", "\(key.tonic) \(key.mode.displayName) · Camelot \(key.camelot) · OpenKey \(key.openKey)")
            }
            if let tuning = intelligence.tuningCents {
                CLIOutput.row("tuning", String(format: "%+.1f cents", tuning))
            }
            if let loudness = intelligence.loudness {
                CLIOutput.row("integrated", String(format: "%.1f LUFS", loudness.integratedLUFS))
                CLIOutput.row("loudness range", String(format: "%.1f LU", loudness.loudnessRangeLU))
                CLIOutput.row("true peak", String(format: "%.2f dBTP", loudness.truePeakDBTP))
                CLIOutput.row("crest factor", String(format: "%.1f dB", loudness.crestFactorDB))
            }
            if !intelligence.beats.isEmpty {
                CLIOutput.row("beats", "\(intelligence.beats.count) · downbeats \(intelligence.downbeats.count)")
            }
            if let signature = intelligence.timeSignature {
                CLIOutput.row("time signature", "\(signature.displayName) (\(String(format: "%.0f%%", signature.confidence * 100)))")
            }
            if !intelligence.sections.isEmpty {
                print("")
                CLIOutput.heading("Sections")
                for section in intelligence.sections {
                    print(
                        String(
                            format: "  %6.2f–%6.2f  %-14@  energy %.2f",
                            section.startSeconds,
                            section.endSeconds,
                            section.label as NSString,
                            section.energy
                        )
                    )
                }
            }
            if !intelligence.cuePoints.isEmpty {
                print("")
                CLIOutput.heading("DJ cue points")
                for cue in intelligence.cuePoints {
                    let bar = cue.bar.map { " · bar \($0)" } ?? ""
                    print(String(format: "  %6.2f s  %@%@", cue.timeSeconds, cue.kind.rawValue, bar))
                }
            }
            if let forensics = intelligence.forensics {
                CLIOutput.row("clipped runs", "\(forensics.clippingRunCount)")
                if let heuristic = forensics.lossyShelfHeuristic {
                    CLIOutput.row("HF heuristic", "suspicious cutoff at (Int(heuristic.detectedCutoffHz)) Hz (heuristic only)")
                }
            }
        }

        if args.has("write-sidecar") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(intelligence)
            let sidecar = url.deletingPathExtension().appendingPathExtension("aesidecar")
            try CLIFiles.writeAtomically(data, to: sidecar)
            if !args.has("json") { print("\n  sidecar: \(sidecar.lastPathComponent)") }
        }
        return CLIExitCode.ok.rawValue
    }

    // MARK: Optimize

    static func optimize(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first else {
            throw usageError("ae optimize <file> [--json]")
        }
        let url = try CLIFiles.requireReadable(path)
        let engine = AEConversionEngine()
        let decoded = try await engine.decode(url)
        let intelligence = try await AEIntelligenceEngine().analyze(
            pcm: decoded.pcm.floats(),
            includeStructure: false,
            includeWaveform: false,
            includeFingerprint: false
        )
        let track = AETrackDescriptor(
            id: url.lastPathComponent,
            title: url.deletingPathExtension().lastPathComponent,
            durationSeconds: Double(decoded.frameCount) / decoded.format.sampleRate,
            sourceURL: url,
            provenance: decoded.provenance
        )
        let profile = try await AEOptimizationEngine().optimize(
            track: track,
            intelligence: intelligence,
            configuration: .default
        )

        if args.has("json") {
            try CLIOutput.json(profile)
            return CLIExitCode.ok.rawValue
        }
        CLIOutput.heading("Optimization profile")
        CLIOutput.row("state", profile.verification.state.displayName)
        CLIOutput.row("invalidation", String(profile.invalidationKey.prefix(16)) + "…")
        if let loudness = profile.loudness {
            CLIOutput.row("loudness", loudness.summary)
        }
        CLIOutput.row("transition ready", profile.transitionReady ? "yes" : "no")
        if !profile.steps.isEmpty {
            print("")
            CLIOutput.heading("Plan")
            for step in profile.steps {
                let gain = step.gainDB == 0 ? "" : String(format: " %+.1f dB", step.gainDB)
                print("  · \(step.name)\(gain)")
            }
        }
        print("")
        CLIOutput.heading("Verification")
        for check in profile.verification.checks {
            print("  \(check.passed ? "✓" : "✗") \(check.title) — \(check.detail)")
        }
        return profile.verification.state == .optimized ? CLIExitCode.ok.rawValue : CLIExitCode.validation.rawValue
    }

    // MARK: Benchmark

    static func benchmark(_ args: CLIArguments) async throws -> Int32 {
        let sampleRate = 44_100.0
        let seconds = 10.0
        let frames = Int(sampleRate * seconds)
        let pcm = syntheticSine(frames: frames, sampleRate: sampleRate, channels: 2, bitDepth: 16)

        var results: [String: Double] = [:]
        var lines: [String] = []

        if !args.has("mir") || args.has("codec") {
            let encodeStart = DispatchTime.now().uptimeNanoseconds
            let encoded = try AELCEncoder.encode(pcm, profile: .balanced)
            let encodeEnd = DispatchTime.now().uptimeNanoseconds
            let decodeStart = DispatchTime.now().uptimeNanoseconds
            let decoded = try AELCDecoder.decode(
                encoded.data,
                channelLayout: pcm.format.channelLayout,
                sampleRate: sampleRate
            )
            let decodeEnd = DispatchTime.now().uptimeNanoseconds

            guard decoded.pcm.isBitIdentical(to: pcm) else {
                throw validationError("AELC benchmark round trip was not bit-exact.")
            }
            let rawBytes = Double(pcm.frameCount * pcm.format.channelCount * pcm.bitDepth / 8)
            let encodeSeconds = Double(encodeEnd - encodeStart) / 1_000_000_000
            let decodeSeconds = Double(decodeEnd - decodeStart) / 1_000_000_000
            results["ratio"] = rawBytes / Double(encoded.byteCount)
            results["encodeSeconds"] = encodeSeconds
            results["decodeSeconds"] = decodeSeconds
            results["decodeRealtime"] = seconds / decodeSeconds
            results["encodeRealtime"] = seconds / encodeSeconds
            results["encodedBytes"] = Double(encoded.byteCount)
            lines.append("AELC Balanced · 2 ch · 44.1 kHz · 16-bit · 10 s")
            lines.append(String(format: "  compression ratio   %.2f×", rawBytes / Double(encoded.byteCount)))
            lines.append(String(format: "  encode              %.1f× realtime (%.1f MB/s)", seconds / encodeSeconds, rawBytes / 1_000_000 / encodeSeconds))
            lines.append(String(format: "  decode              %.1f× realtime (%.1f MB/s)", seconds / decodeSeconds, rawBytes / 1_000_000 / decodeSeconds))
        }

        if args.has("mir") || (!args.has("codec") && !args.has("dsp")) {
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try await AEIntelligenceEngine().analyze(
                pcm: pcm.floats(),
                includeStructure: false,
                includeWaveform: false,
                includeFingerprint: false
            )
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            results["mirSeconds"] = elapsed
            lines.append(String(format: "MIR full track        %.2f s for %.0f s of audio (%.1f× realtime)", elapsed, seconds, seconds / elapsed))
        }

        if args.has("json") {
            try CLIOutput.json(CLIBenchmarkReport(results: results))
            return CLIExitCode.ok.rawValue
        }
        CLIOutput.heading("Measured benchmark")
        for line in lines { print(line) }
        return CLIExitCode.ok.rawValue
    }

    static func syntheticSine(frames: Int, sampleRate: Double, channels: Int, bitDepth: Int) -> AEIntegerPCM {
        let scale = Double(Int64(1) << (bitDepth - 1)) * 0.5
        var planes: [[Int32]] = []
        for channel in 0..<channels {
            let frequency = channel == 0 ? 440.0 : 660.0
            let plane = (0..<frames).map { frame -> Int32 in
                let value = sin(2 * .pi * frequency * Double(frame) / sampleRate)
                return Int32((value * scale).rounded())
            }
            planes.append(plane)
        }
        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: bitDepth == 16 ? .int16 : (bitDepth == 24 ? .int24 : .int32),
            channelLayout: channels == 1 ? .mono : .stereo
        )
        return AEIntegerPCM(format: format, channels: planes)
    }
}

struct CLIBenchmarkReport: Codable {
    var results: [String: Double]
}

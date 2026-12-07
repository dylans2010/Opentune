import Foundation

import AECodec
import AEFormat
import AEFoundation
import AESpatial

#if canImport(AEHardware)
import AEHardware
#endif

enum MediaCommands {

    // MARK: Extract metadata

    static func extractMetadata(_ args: CLIArguments) throws -> Int32 {
        guard let path = args.positionals.first else {
            throw usageError("ae extract-metadata <in.ae> [--lyrics] [--artwork <path>] [--analysis]")
        }
        let url = try CLIFiles.requireReadable(path)
        let reader = try AEContainerReader(contentsOf: url, verifyMerkle: false)
        let contents = reader.contents

        CLIOutput.heading("Metadata — \(url.lastPathComponent)")
        if let provenance = contents.provenance {
            CLIOutput.row("source", provenance.summary)
            CLIOutput.row("lossy origin", provenance.isLossyOrigin ? "yes" : "no")
            CLIOutput.row("native container", provenance.isNativeContainer ? "yes" : "no")
        }
        if let loudness = contents.loudness {
            if let integrated = loudness.integratedLUFS {
                CLIOutput.row("integrated", String(format: "%.1f LUFS", integrated))
            }
            if let range = loudness.loudnessRangeLU {
                CLIOutput.row("range", String(format: "%.1f LU", range))
            }
            if let peak = loudness.truePeakDBTP {
                CLIOutput.row("true peak", String(format: "%.2f dBTP", peak))
            }
        }
        if let analysis = contents.analysis {
            CLIOutput.row("analysis", analysis.analysisVersion)
            if let bpm = analysis.bpm { CLIOutput.row("tempo", String(format: "%.1f BPM", bpm)) }
            if let key = analysis.musicalKey {
                CLIOutput.row("key", "\(key) \(analysis.camelotCode.map { "· \($0)" } ?? "")")
            }
        }
        CLIOutput.row("lyrics", "\(contents.lyrics.count) lines · \(contents.translations.count) translations")

        if args.has("lyrics") {
            let directory = try args.value("o").map { try CLIFiles.directory($0) } ?? url.deletingLastPathComponent()
            let target = directory.appendingPathComponent("\(CLIFiles.sanitizedName(url.deletingPathExtension().lastPathComponent)).lrc")
            let lines = contents.lyrics.map { line -> String in
                let seconds = Double(line.startTicks) / Double(AESuperclock.rate)
                let minutes = Int(seconds) / 60
                let rest = seconds - Double(minutes * 60)
                return String(format: "[%02d:%05.2f] %@", minutes, rest, line.text)
            }
            try CLIFiles.writeAtomically(Data(lines.joined(separator: "\n").utf8), to: target)
            print("  lyrics written: \(target.lastPathComponent)")
        }

        if let artworkPath = args.value("artwork") {
            guard let artwork = contents.artwork else {
                throw validationError("This container has no artwork chunk.")
            }
            let target = URL(fileURLWithPath: artworkPath).standardizedFileURL
            try CLIFiles.writeAtomically(artwork.data, to: target)
            print("  artwork written: \(target.lastPathComponent) (\(artwork.mimeType))")
        }

        if args.has("analysis") {
            guard let analysis = contents.analysis else {
                throw validationError("This container has no analysis chunk.")
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(analysis)
            let target = url.deletingPathExtension().appendingPathExtension("analysis.json")
            try CLIFiles.writeAtomically(data, to: target)
            print("  analysis written: \(target.lastPathComponent)")
        }
        return CLIExitCode.ok.rawValue
    }

    // MARK: Extract stems

    static func extractStems(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first, let outputPath = args.value("o") else {
            throw usageError("ae extract-stems <in.ae> -o <dir>")
        }
        let url = try CLIFiles.requireReadable(path)
        let directory = try CLIFiles.directory(outputPath)
        let reader = try AEContainerReader(contentsOf: url, verifyMerkle: false)
        let contents = reader.contents
        guard !contents.stems.isEmpty else {
            throw validationError("This container has no stem manifest.")
        }

        var written = 0
        for stem in contents.stems {
            guard let stream = contents.streams.first(where: { $0.streamID == stem.streamID }) else { continue }
            let packets = reader.packets(forStream: stem.streamID)
            guard !packets.isEmpty else { continue }
            var bitstream = Data()
            for packet in packets { bitstream.append(packet.data) }
            let decoded = try AELCDecoder.decode(
                bitstream,
                channelLayout: stream.format.channelLayout,
                sampleRate: stream.format.sampleRate
            )
            let provenance = contents.provenance ?? AESourceProvenance(
                sourceContainer: "ae",
                sourceCodec: "AELC",
                sampleRate: stream.format.sampleRate,
                bitDepth: stream.format.sampleFormat.bitDepth,
                channelCount: stream.format.channelCount,
                isNativeContainer: true,
                stemsAreEstimated: !stem.isNative
            )
            let audio = AEDecodedAudio(
                pcm: decoded.pcm,
                provenance: provenance,
                kind: .wave
            )
            let data = try RIFFWaveCodec.encode(audio)
            let name = CLIFiles.sanitizedName("\(stem.role)-\(stem.name)")
            let target = directory.appendingPathComponent("\(name).wav")
            try CLIFiles.writeAtomically(data, to: target)
            written += 1
            print("  \(target.lastPathComponent) · \(decoded.pcm.frameCount) frames · \(decoded.pcm.format.sampleFormat.displayName)")
        }
        guard written > 0 else {
            throw validationError("No stem packets could be decoded.")
        }
        print("Extracted \(written) stem(s).")
        return CLIExitCode.ok.rawValue
    }

    // MARK: Pack immersive

    static func packImmersive(_ args: CLIArguments) async throws -> Int32 {
        guard let manifestPath = args.value("manifest"), let outputPath = args.value("o") else {
            throw usageError("ae pack-immersive --manifest <scene.json> -o <out.ae>")
        }
        let manifestURL = try CLIFiles.requireReadable(manifestPath)
        let decoder = JSONDecoder()
        let manifest: ImmersiveManifest
        do {
            manifest = try decoder.decode(ImmersiveManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            throw validationError("The manifest is not valid JSON for scene packing: \(error)")
        }
        guard !manifest.sources.isEmpty else {
            throw validationError("The manifest lists no sources.")
        }

        let engine = AEConversionEngine()
        var decodedSources: [AEDecodedAudio] = []
        for source in manifest.sources {
            let fileURL = URL(fileURLWithPath: source.path).standardizedFileURL
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                throw validationError("Missing scene source: \(fileURL.lastPathComponent)")
            }
            let decoded = try await engine.decode(fileURL)
            guard decoded.format.sampleRate == (decodedSources.first?.format.sampleRate ?? decoded.format.sampleRate) else {
                throw validationError("All scene sources must share one sample rate.")
            }
            decodedSources.append(decoded)
        }

        let first = decodedSources[0]
        var streams: [AEStreamInfo] = []
        var stems: [AEStemDescriptor] = []
        var objects: [AESpatialObjectDescriptor] = []
        var packetGroups: [[AEAudioPacket]] = []

        for (index, decoded) in decodedSources.enumerated() {
            let streamID = UInt16(index + 1)
            let spec = manifest.sources[index]
            let role: AEStreamRole = index == 0 ? .master : .object
            streams.append(
                AEStreamInfo(
                    streamID: streamID,
                    role: role,
                    name: spec.name ?? "Source \(streamID)",
                    format: decoded.format,
                    frameCount: UInt64(decoded.frameCount)
                )
            )
            stems.append(
                AEStemDescriptor(
                    id: streamID,
                    role: spec.role ?? (index == 0 ? "Master" : "Object"),
                    name: spec.name ?? "Source \(streamID)",
                    streamID: streamID,
                    defaultGainDB: Float(spec.gainDB ?? 0),
                    azimuthDegrees: Float(spec.azimuth ?? 0),
                    elevationDegrees: Float(spec.elevation ?? 0),
                    distanceMeters: Float(spec.distance ?? 1),
                    isNative: true
                )
            )
            if index > 0 {
                objects.append(
                    AESpatialObjectDescriptor(
                        objectID: UInt16(index),
                        streamID: streamID,
                        name: spec.name ?? "Object \(index)",
                        priority: UInt8(min(255, spec.priority ?? 128)),
                        azimuthDegrees: Float(spec.azimuth ?? 0),
                        elevationDegrees: Float(spec.elevation ?? 0),
                        distanceMeters: Float(spec.distance ?? 1),
                        gainDB: Float(spec.gainDB ?? 0),
                        isEstimated: false
                    )
                )
            }
            let encoded = try AELCEncoder.encode(decoded.pcm, profile: .balanced)
            packetGroups.append([
                AEAudioPacket(
                    streamID: streamID,
                    sampleStart: 0,
                    frameCount: UInt32(clamping: decoded.frameCount),
                    data: encoded.data
                )
            ])
        }

        var provenance = first.provenance
        provenance.reencoded = true
        provenance.notes.append("Authored as an Audio Experience immersive scene by the ae CLI.")
        var writer = AEContainerWriter(
            layoutProfile: .archival,
            provenance: provenance,
            streams: streams,
            stems: stems,
            objects: objects,
            includesMerkleIntegrity: true
        )
        for group in packetGroups {
            for packet in group { try writer.addPacket(packet) }
        }
        let destination = try CLIFiles.destination(outputPath, overwrite: args.has("overwrite"))
        try writer.write(to: destination, overwrite: args.has("overwrite"))

        CLIOutput.heading("Packed immersive scene")
        CLIOutput.row("output", destination.lastPathComponent)
        CLIOutput.row("streams", "\(streams.count)")
        CLIOutput.row("objects", "\(objects.count)")
        return CLIExitCode.ok.rawValue
    }

    // MARK: Binaural render

    static func renderBinaural(_ args: CLIArguments) async throws -> Int32 {
        guard let path = args.positionals.first, let outputPath = args.value("o") else {
            throw usageError("ae render-binaural <in.ae> -o <out.wav> [--yaw <deg>]")
        }
        let url = try CLIFiles.requireReadable(path)
        let decoded = try await AEConversionEngine().decode(url)
        var left: [Float]
        var right: [Float]
        let floatPCM = decoded.pcm.floats()
        if floatPCM.channelCount >= 2 {
            left = floatPCM.channels[0]
            right = floatPCM.channels[1]
        } else if let mono = floatPCM.channels.first {
            left = mono
            right = mono
        } else {
            throw validationError("The source has no audio channels.")
        }
        let yaw = try args.double("yaw") ?? 0
        if yaw != 0 {
            // A static yaw is applied to the decoded soundfield below, not by resampling the source.
        }

        let spatial = AESpatialEngine()
        let upmix = try await spatial.spatializeStereo(left: left, right: right, sampleRate: decoded.format.sampleRate)
        var soundfield = upmix.soundfield
        let order = soundfield.format.channelLayout.ambisonicOrder ?? 1
        if yaw != 0 {
            soundfield = try await spatial.rotate(soundfield: soundfield, yaw: yaw, pitch: 0, roll: 0, order: order)
        }
        let provider = AEProceduralHRTFProvider(sampleRate: decoded.format.sampleRate)
        let hrir = try provider.makeHRIRSet()
        let bank = try await spatial.binauralFilters(for: hrir, order: order)
        let binaural = try await spatial.binauralRender(soundfield: soundfield, bank: bank)

        let outputFormat = AEAudioFormat(
            sampleRate: decoded.format.sampleRate,
            sampleFormat: .int24,
            channelLayout: .stereo
        )
        let pcm = AEIntegerPCM.quantize(binaural, to: outputFormat, dither: true)
        var provenance = decoded.provenance
        provenance.notes.append(
            "Rendered from stereo with the synthetic spherical-head HRTF. "
                + "This is not a measured or personalised HRTF, and it is not artist-authored immersive audio."
        )
        provenance.objectsAreEstimated = true
        let audio = AEDecodedAudio(pcm: pcm, provenance: provenance, kind: .wave)
        let data = try RIFFWaveCodec.encode(audio)
        let destination = try CLIFiles.destination(outputPath, overwrite: args.has("overwrite"))
        try CLIFiles.writeAtomically(data, to: destination)

        CLIOutput.heading("Binaural render")
        CLIOutput.row("output", destination.lastPathComponent)
        CLIOutput.row("HRTF", "synthetic spherical head (not measured)")
        CLIOutput.row("provenance", "immersive rendering of stereo")
        CLIOutput.row("mono correlation", String(format: "%.3f", upmix.monoCorrelation))
        CLIOutput.row("spectral deviation", String(format: "%.2f dB", upmix.spectralDeviationDB))
        return CLIExitCode.ok.rawValue
    }

    // MARK: Signal path

    static func signalPath(_ args: CLIArguments) async throws -> Int32 {
        #if canImport(AEHardware)
        let observer = AEHardwareObserver()
        let routes = await observer.availableRoutes()
        guard !routes.isEmpty else {
            throw unsupportedError("No audio output devices were reported by Core Audio.")
        }
        let deviceFilter = args.value("device")
        CLIOutput.heading("Audio output devices")
        for route in routes {
            if let deviceFilter, route.id != deviceFilter, route.name != deviceFilter { continue }
            print("  · \(route.name)")
            CLIOutput.row("    transport", route.transport.displayName)
            CLIOutput.row("    rate", "\(Int(route.nominalSampleRate)) Hz")
            CLIOutput.row("    channels", "\(route.channelCount)")
            if !route.availableSampleRates.isEmpty {
                CLIOutput.row("    rates", route.availableSampleRates.map { "\(Int($0))" }.joined(separator: ", "))
            }
        }
        print("")
        print("  Signal path fidelity is only bit-perfect when Original Audio is active, the DAC is rate-matched")
        print("  and exclusively held, and no OS mixer or wireless transport is in the chain.")
        return CLIExitCode.ok.rawValue
        #else
        throw unsupportedError("Hardware inspection is available on macOS only.")
        #endif
    }
}

// MARK: - Manifest

struct ImmersiveManifest: Decodable {
    struct Source: Decodable {
        var path: String
        var name: String?
        var role: String?
        var azimuth: Double?
        var elevation: Double?
        var distance: Double?
        var gainDB: Double?
        var priority: Int?
    }

    var sceneName: String?
    var sources: [Source]
}

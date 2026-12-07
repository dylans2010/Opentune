import Foundation

import AEFoundation
import AEFormat

// Deterministic mutation harness for the AEBF parser.
//
// It builds a structurally valid superblock and provenance payload, mutates them with a seeded
// xorshift generator, and feeds every mutation to the real decoder. The invariant is simple: the
// process must survive every input and every rejection must be an `AEError`, never a trap.

struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(below bound: Int) -> Int {
        guard bound > 0 else { return 0 }
        return Int(next() % UInt64(bound))
    }
}

func mutate(_ input: Data, using rng: inout SplitMix64) -> Data {
    var data = input
    guard !data.isEmpty else { return data }
    switch rng.int(below: 4) {
    case 0:
        let index = rng.int(below: data.count)
        data[index] ^= UInt8(1 << rng.int(below: 8))
    case 1:
        let count = rng.int(below: min(data.count, 24) + 1)
        data = data.prefix(data.count - count)
    case 2:
        let index = rng.int(below: data.count)
        let length = min(1 + rng.int(below: 16), data.count - index)
        for offset in 0..<length {
            data[index + offset] = UInt8(truncatingIfNeeded: rng.next())
        }
    default:
        let index = rng.int(below: data.count)
        let value = UInt8(truncatingIfNeeded: rng.next())
        data[index] = value
    }
    return data
}

let arguments = CommandLine.arguments
let iterationCount = arguments.count > 1 ? (Int(arguments[1]) ?? 500) : 500

var rng = SplitMix64(seed: 0xAEBF_0001)
let provenance = AESourceProvenance(
    sourceContainer: "wav",
    sourceCodec: "LPCM",
    bitrateKbps: 1_411,
    sampleRate: 44_100,
    bitDepth: 16,
    channelCount: 2,
    channelLayout: "stereo",
    encodedBy: "fuzz-seed",
    sourceDigest: String(repeating: "a", count: 64)
)
let provenancePayload = try AEChunkCodec.encodeProvenance(provenance)

let header = AESuperblockHeader(
    layoutProfile: .streamable,
    featureFlags: [.losslessNative],
    totalDurationTicks: 1_000_000,
    primaryTocOffset: 128,
    provenanceSummary: [],
    headerFlags: [.headerComplete, .seekable]
)
var headerSeed = header.encoded()
headerSeed.append(provenancePayload)
headerSeed.append(Data(repeating: 0, count: 32))

let streamFormat = AEAudioFormat(
    sampleRate: 44_100,
    sampleFormat: .int16,
    channelLayout: .stereo,
    codec: "AELC"
)
let stream = AEStreamInfo(
    streamID: 1,
    role: .master,
    name: "master",
    format: streamFormat,
    frameCount: 64
)
var writer = AEContainerWriter(provenance: provenance, streams: [stream])
try writer.addPacket(
    AEAudioPacket(streamID: 1, sampleStart: 0, frameCount: 64, data: Data(repeating: 0x5A, count: 96))
)
let containerSeed = try writer.encoded()

var parsedHeaders = 0
var parsedContainers = 0
var provenanceAccepted = 0
var rejected = 0

for _ in 0..<iterationCount {
    let candidate = mutate(containerSeed, using: &rng)
    do {
        _ = try AESuperblockHeader.decode(from: candidate)
        parsedHeaders += 1
        if (try? AEContainerReader(data: candidate)) != nil { parsedContainers += 1 }
    } catch {
        rejected += 1
    }

    let headerCandidate = mutate(headerSeed, using: &rng)
    do {
        _ = try AESuperblockHeader.decode(from: headerCandidate)
    } catch {
        rejected += 1
    }

    let payloadCandidate = mutate(provenancePayload, using: &rng)
    do {
        _ = try AEChunkCodec.decodeProvenance(payloadCandidate)
        provenanceAccepted += 1
    } catch {
        rejected += 1
    }
}

print(
    "aebf-fuzz: \(iterationCount) iterations · headers parsed \(parsedHeaders) · "
        + "containers parsed \(parsedContainers) · provenance accepted \(provenanceAccepted) · "
        + "rejected \(rejected)"
)

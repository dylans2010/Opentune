import Foundation

import AECodec
import AEFoundation

// Deterministic mutation harness for the AELC decoder.
//
// A valid stream is produced by the real encoder, then mutated. Every mutation must either decode
// to a consistent frame count or throw `AEError`; no input may trap.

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
    switch rng.int(below: 3) {
    case 0:
        let index = rng.int(below: data.count)
        data[index] ^= UInt8(1 << rng.int(below: 8))
    case 1:
        let count = rng.int(below: min(data.count, 40) + 1)
        data = data.prefix(data.count - count)
    default:
        let index = rng.int(below: data.count)
        let length = min(1 + rng.int(below: 32), data.count - index)
        for offset in 0..<length {
            data[index + offset] = UInt8(truncatingIfNeeded: rng.next())
        }
    }
    return data
}

let arguments = CommandLine.arguments
let iterationCount = arguments.count > 1 ? (Int(arguments[1]) ?? 400) : 400

let frames = 512
let channels = 2
let fullScale = Double(Int64(1) << 15) - 1
var signal = AEXorShift64(seed: 0xA1C0_1234)
var planes: [[Int32]] = []
for channel in 0..<channels {
    var plane = [Int32](repeating: 0, count: frames)
    for frame in 0..<frames {
        let time = Double(frame) / 44_100.0
        let tone = sin(2 * .pi * (220 + Double(channel) * 55) * time) * 0.55
        let noise = (Double(signal.nextUnitFloat()) - 0.5) * 0.05
        plane[frame] = Int32(clamping: Int64(((tone + noise) * fullScale).rounded()))
    }
    planes.append(plane)
}

let format = AEAudioFormat(
    sampleRate: 44_100,
    sampleFormat: .int16,
    channelLayout: .stereo,
    codec: "AELC"
)
let pcm = AEIntegerPCM(format: format, channels: planes)
let encoded = try AELCEncoder.encode(pcm, profile: .balanced)

var rng = SplitMix64(seed: 0xAE1C_0002)
var decoded = 0
var rejected = 0

for _ in 0..<iterationCount {
    let candidate = mutate(encoded.data, using: &rng)
    do {
        let result = try AELCDecoder.decode(candidate, channelLayout: .stereo, sampleRate: 44_100)
        decoded += 1
        guard result.pcm.frameCount == Int(result.info.totalFrames) else {
            print("aelc-fuzz: decoded frame count disagrees with the stream header")
            exit(2)
        }
        guard result.pcm.format.channelCount == result.info.channelCount else {
            print("aelc-fuzz: decoded channel count disagrees with the stream header")
            exit(2)
        }
    } catch {
        rejected += 1
    }
}

print("aelc-fuzz: \(iterationCount) iterations · decoded \(decoded) · rejected \(rejected)")

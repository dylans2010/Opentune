import Foundation
import AEFoundation

/// Local-only constellation fingerprint used for content identity across re-imports.
///
/// Peaks are quantized to semitones and 100 ms cells, paired forward in time and hashed. The result
/// is robust to modest gain changes and tolerant of small resampling shifts, but it is not a
/// cryptographic signature and never leaves the device.
public struct LocalAcousticFingerprinter: Sendable {
    public var fftSize: Int
    public var hopSize: Int
    public var maximumPairsPerPeak: Int

    public init(fftSize: Int = 2_048, hopSize: Int = 1_024, maximumPairsPerPeak: Int = 3) {
        self.fftSize = fftSize
        self.hopSize = hopSize
        self.maximumPairsPerPeak = max(1, maximumPairsPerPeak)
    }

    public func fingerprint(channels: [[Float]], sampleRate: Double) -> AEFingerprint? {
        guard let first = channels.first, first.count > fftSize, sampleRate > 0 else { return nil }
        guard let stft = AESTFT(fftSize: fftSize, hopSize: hopSize, sampleRate: sampleRate) else { return nil }

        var mono = [Float](repeating: 0, count: first.count)
        let gain = 1 / Float(max(1, channels.count))
        for channel in channels {
            for index in 0..<min(mono.count, channel.count) { mono[index] += channel[index] * gain }
        }
        let spectrogram = stft.spectrogram(mono)
        guard spectrogram.frameCount > 4 else { return nil }

        struct Peak { var frame: Int; var semitone: Int; var magnitude: Float }
        var peaks: [Peak] = []
        let binWidth = sampleRate / Double(fftSize)
        let lowBin = max(2, Int(80 / binWidth))
        let highBin = min(spectrogram.binCount - 2, Int(6_000 / binWidth))

        for frame in 2..<(spectrogram.frameCount - 2) {
            var framePeak: Float = 0
            for bin in lowBin...highBin { framePeak = max(framePeak, spectrogram.magnitude(frame: frame, bin: bin)) }
            guard framePeak > 1e-7 else { continue }
            for bin in (lowBin + 1)..<highBin {
                let value = spectrogram.magnitude(frame: frame, bin: bin)
                guard value > framePeak * 0.12 else { continue }
                guard value >= spectrogram.magnitude(frame: frame, bin: bin - 1),
                      value > spectrogram.magnitude(frame: frame, bin: bin + 1),
                      value >= spectrogram.magnitude(frame: frame - 2, bin: bin),
                      value >= spectrogram.magnitude(frame: frame + 2, bin: bin)
                else { continue }
                let frequency = Double(bin) * binWidth
                let midi = Int(AEMusicTheory.midiNote(forFrequency: frequency).rounded())
                guard midi >= 20, midi <= 120 else { continue }
                peaks.append(Peak(frame: frame / 10, semitone: midi, magnitude: value))
            }
        }
        guard peaks.count >= 8 else { return nil }
        peaks.sort { $0.frame < $1.frame }

        var hashes = Set<UInt64>()
        for (index, peak) in peaks.enumerated() {
            var paired = 0
            for otherIndex in (index + 1)..<peaks.count {
                let other = peaks[otherIndex]
                let delta = other.frame - peak.frame
                if delta <= 0 { continue }
                if delta > 10 { break }
                let deltaSemitones = other.semitone - peak.semitone
                if abs(deltaSemitones) > 24 { continue }
                let f1 = UInt64(max(0, min(127, peak.semitone)))
                let f2 = UInt64(max(0, min(127, other.semitone)))
                let dt = UInt64(max(1, min(15, delta)))
                let hash = (f1 << 44) ^ (f2 << 28) ^ (dt << 12) ^ 0x00A5_5A5A_0000_0000
                hashes.insert(hash)
                paired += 1
                if paired >= maximumPairsPerPeak { break }
            }
        }
        guard !hashes.isEmpty else { return nil }
        let sorted = hashes.sorted()
        var payload = [UInt8]()
        payload.reserveCapacity(sorted.count * 8)
        for hash in sorted {
            for shift in 0..<8 {
                payload.append(UInt8((hash >> UInt64(shift * 8)) & 0xFF))
            }
        }
        let digest = AESHA256.hexDigest(Data(payload))
        return AEFingerprint(hashes: sorted, digest: digest, peakCount: peaks.count)
    }
}

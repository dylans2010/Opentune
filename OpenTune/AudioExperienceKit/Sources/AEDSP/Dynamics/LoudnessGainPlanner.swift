import AEFoundation
import Foundation

// MARK: - Plan

/// The gain decision for one track.
///
/// Loudness normalisation is a linear gain only. This type has no compressor, so no code path can
/// silently alter dynamic range.
public struct AELoudnessGainPlan: Sendable, Hashable {
    public var gainDB: Double
    /// True when the peak ceiling, not the loudness target, limited the gain.
    public var isPeakLimited: Bool
    public var targetLUFS: Double
    public var trackLUFS: Double
    public var truePeakDBTP: Double
    public var ceilingDBTP: Double
    public var resultingLUFS: Double
    public var resultingTruePeakDBTP: Double

    public init(
        gainDB: Double,
        isPeakLimited: Bool,
        targetLUFS: Double,
        trackLUFS: Double,
        truePeakDBTP: Double,
        ceilingDBTP: Double
    ) {
        self.gainDB = gainDB
        self.isPeakLimited = isPeakLimited
        self.targetLUFS = targetLUFS
        self.trackLUFS = trackLUFS
        self.truePeakDBTP = truePeakDBTP
        self.ceilingDBTP = ceilingDBTP
        self.resultingLUFS = trackLUFS + gainDB
        self.resultingTruePeakDBTP = truePeakDBTP + gainDB
    }

    public var summary: String {
        let limited = isPeakLimited ? " (peak-limited)" : ""
        return String(format: "%+.1f dB → %.1f LUFS / %.1f dBTP%@", gainDB, resultingLUFS, resultingTruePeakDBTP, limited)
    }
}

/// A configured loudness target.
public struct AELoudnessTarget: Sendable, Hashable {
    public var targetLUFS: Double
    public var ceilingDBTP: Double

    public init(targetLUFS: Double = -14, ceilingDBTP: Double = -1) {
        self.targetLUFS = min(max(targetLUFS, -40), -5)
        self.ceilingDBTP = min(max(ceilingDBTP, -12), 0)
    }

    public static let streaming = AELoudnessTarget(targetLUFS: -14, ceilingDBTP: -1)
    public static let broadcast = AELoudnessTarget(targetLUFS: -23, ceilingDBTP: -1)
    public static let audiophile = AELoudnessTarget(targetLUFS: -18, ceilingDBTP: -3)
}

// MARK: - Planner

/// ITU-R BS.1770-5 based track and album gain planning.
public enum LoudnessGainPlanner {

    /// Track gain with a peak-safe ceiling:
    /// `gain = min(target - trackLUFS, ceiling - truePeak)`.
    public static func trackGain(
        trackLUFS: Double,
        truePeakDBTP: Double,
        target: AELoudnessTarget
    ) -> AELoudnessGainPlan {
        let loudnessGain = target.targetLUFS - trackLUFS
        let peakGain = target.ceilingDBTP - truePeakDBTP
        let gain = min(loudnessGain, peakGain)
        return AELoudnessGainPlan(
            gainDB: gain.isFinite ? gain : 0,
            isPeakLimited: peakGain < loudnessGain - 0.0001,
            targetLUFS: target.targetLUFS,
            trackLUFS: trackLUFS,
            truePeakDBTP: truePeakDBTP,
            ceilingDBTP: target.ceilingDBTP
        )
    }

    /// Album gain: one gain for the whole album based on album loudness, so intentional quiet and
    /// loud tracks keep their relative dynamics. Each track still gets its own peak check; when a
    /// track would clip, only that track is attenuated.
    public static func albumGain(
        trackLUFS: Double,
        truePeakDBTP: Double,
        albumLUFS: Double,
        target: AELoudnessTarget
    ) -> AELoudnessGainPlan {
        let loudnessGain = target.targetLUFS - albumLUFS
        let peakGain = target.ceilingDBTP - truePeakDBTP
        let gain = min(loudnessGain, peakGain)
        return AELoudnessGainPlan(
            gainDB: gain.isFinite ? gain : 0,
            isPeakLimited: peakGain < loudnessGain - 0.0001,
            targetLUFS: target.targetLUFS,
            trackLUFS: trackLUFS,
            truePeakDBTP: truePeakDBTP,
            ceilingDBTP: target.ceilingDBTP
        )
    }

    /// Plans a whole album in one pass, returning per-track gains that share the album offset.
    public static func albumPlan(
        tracks: [(trackLUFS: Double, truePeakDBTP: Double)],
        target: AELoudnessTarget
    ) -> [AELoudnessGainPlan] {
        guard !tracks.isEmpty else { return [] }
        let albumLUFS = tracks.reduce(0) { $0 + $1.trackLUFS } / Double(tracks.count)
        return tracks.map {
            albumGain(trackLUFS: $0.trackLUFS, truePeakDBTP: $0.truePeakDBTP, albumLUFS: albumLUFS, target: target)
        }
    }

    /// Equal-power-safe linear gain ramp between two tracks, with a raised-cosine shape so no
    /// derivative discontinuity reaches the limiter.
    public static func gainRamp(
        from startDB: Double,
        to endDB: Double,
        frames: Int,
        sampleRate: Double,
        rampSeconds: Double = 0.25
    ) -> [Double] {
        guard frames > 0 else { return [] }
        let rampFrames = min(frames, max(1, Int((max(0, rampSeconds) * sampleRate).rounded())))
        let start = pow(10, startDB / 20)
        let end = pow(10, endDB / 20)
        return (0..<frames).map { index in
            if index >= rampFrames { return end }
            let progress = Double(index) / Double(rampFrames)
            let eased = 0.5 - 0.5 * cos(Double.pi * progress)
            return start + (end - start) * eased
        }
    }

    /// Linear gain for a target delta, clamped to a sane range.
    public static func linearGain(forDB dB: Double) -> Double {
        pow(10, min(max(dB, -60), 24) / 20)
    }
}

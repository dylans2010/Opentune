import AEFoundation
import Foundation

// MARK: - Plan

/// One dynamic band: a static EQ section plus a sidechain compressor acting on the same region.
public struct AEDynamicEQBandPlan: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var centerFrequency: Double
    public var q: Double
    public var staticGainDB: Double
    public var compressor: AECompressorParameters
    public var channelTarget: AEEQBand.ChannelTarget
    public var isActive: Bool
    public var isStaticOnly: Bool

    public init(
        id: UUID,
        centerFrequency: Double,
        q: Double,
        staticGainDB: Double,
        compressor: AECompressorParameters,
        channelTarget: AEEQBand.ChannelTarget,
        isActive: Bool,
        isStaticOnly: Bool
    ) {
        self.id = id
        self.centerFrequency = centerFrequency
        self.q = q
        self.staticGainDB = staticGainDB
        self.compressor = compressor
        self.channelTarget = channelTarget
        self.isActive = isActive
        self.isStaticOnly = isStaticOnly
    }
}

/// Turns `AEEQBand` dynamic settings into concrete compressor parameters.
public enum DynamicEQPlanner {

    /// Dynamic bands are only effective when the range, threshold and ratio describe real action.
    public static func plan(for bands: [AEEQBand]) -> [AEDynamicEQBandPlan] {
        bands.filter(\.isEnabled).map { band in
            let sensitivity = max(0, min(band.rangeDB, 24))
            let ratio: Double
            if band.ratio > 1 {
                ratio = min(max(band.ratio, 1), 12)
            } else {
                // A band with a range but no explicit ratio gets a gentle 2:1 action over the range.
                ratio = sensitivity > 0 ? 2 : 1
            }
            let compressor = AECompressorParameters(
                thresholdDB: min(max(band.thresholdDB, -60), 0),
                ratio: ratio,
                attackMilliseconds: min(max(band.attackMilliseconds, 0.5), 200),
                releaseMilliseconds: min(max(band.releaseMilliseconds, 10), 2_000),
                kneeDB: min(max(sensitivity * 0.5, 0), 12),
                makeupDB: band.gainDB
            ).sanitized()

            return AEDynamicEQBandPlan(
                id: band.id,
                centerFrequency: band.frequency,
                q: band.q,
                staticGainDB: band.gainDB,
                compressor: compressor,
                channelTarget: band.channelTarget,
                isActive: band.isDynamic && sensitivity > 0 && ratio > 1.001,
                isStaticOnly: !band.isDynamic
            )
        }
    }

    /// Effective gain range the band can add or remove, in dB.
    public static func effectiveRange(of band: AEEQBand) -> ClosedRange<Double> {
        let range = max(0, min(band.rangeDB, 24))
        let gain = min(max(band.gainDB, -24), 24)
        return (gain - range)...(gain + range)
    }
}

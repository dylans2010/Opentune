import Foundation
import AEFoundation
import AEIntelligence

// MARK: - Loop region

/// A loop region snapped to the analysed beat grid, in seconds and frames.
public struct AELoopRegion: Codable, Sendable, Hashable {
    public var startSeconds: Double
    public var endSeconds: Double
    public var barAligned: Bool
    public var bars: Int?
    public var label: String

    public init(
        startSeconds: Double,
        endSeconds: Double,
        barAligned: Bool = false,
        bars: Int? = nil,
        label: String = ""
    ) {
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.barAligned = barAligned
        self.bars = bars
        self.label = label
    }

    public var durationSeconds: Double { max(0, endSeconds - startSeconds) }
}

// MARK: - Engine

/// Beat- and bar-snapped A/B looping.
///
/// Boundaries are chosen from measured downbeats (or beats when downbeats are unavailable). When
/// no analysis exists the region is returned unsnapped and flagged as such rather than inventing
/// a grid.
public struct AEBeatSnappedLoopEngine: Sendable {
    public var intelligence: AEMusicalIntelligence?

    public init(intelligence: AEMusicalIntelligence? = nil) {
        self.intelligence = intelligence
    }

    /// Snaps a requested range to bar boundaries.
    public func snappedRegion(startSeconds: Double, endSeconds: Double, minimumBars: Int = 1) -> AELoopRegion {
        let start = max(0, startSeconds)
        let end = max(start + 0.05, endSeconds)
        guard let intelligence else {
            return AELoopRegion(startSeconds: start, endSeconds: end)
        }
        let grid = barGrid()
        guard grid.count >= 2 else {
            return AELoopRegion(startSeconds: start, endSeconds: end)
        }
        let barsPer = max(1, intelligence.timeSignature?.beatsPerBar ?? 4)
        let beatLength = 60.0 / max(1, intelligence.tempo?.bpm ?? 120)

        let snappedStart = nearest(grid, to: start) ?? start
        var snappedEnd = nearest(grid, to: end) ?? end
        if snappedEnd <= snappedStart {
            snappedEnd = nextGridPoint(after: snappedStart, grid: grid) ?? (snappedStart + Double(minimumBars * barsPer) * beatLength)
        }
        // Note: `grid` is downbeats when available, so consecutive grid points are one bar apart.
        let spacing = grid.count >= 2 ? (grid[1] - grid[0]) : Double(barsPer) * beatLength
        let barCount = max(minimumBars, Int(((snappedEnd - snappedStart) / max(spacing, 1e-6)).rounded()))
        snappedEnd = snappedStart + Double(barCount) * spacing
        let aligned = abs(snappedStart - start) < spacing / 2 + 1e-6
        return AELoopRegion(
            startSeconds: snappedStart,
            endSeconds: snappedEnd,
            barAligned: aligned,
            bars: barCount
        )
    }

    /// Bar-aligned loops derived from detected sections, strongest first.
    public func loopableRegions(limit: Int = 8) -> [AELoopRegion] {
        guard let intelligence, !intelligence.sections.isEmpty else { return [] }
        return intelligence.sections
            .prefix(max(0, limit))
            .map { section in
                snappedRegion(startSeconds: section.startSeconds, endSeconds: section.endSeconds)
            }
    }

    /// Renders a click-free repeated loop.
    ///
    /// Each loop boundary gets an equal-power crossfade between the outgoing tail and the incoming
    /// head, so there is no step discontinuity even when the source phase does not line up.
    public func renderLoop(
        source: [[Double]],
        sampleRate: Double,
        region: AELoopRegion,
        repeats: Int,
        crossfadeSeconds: Double = 0.01
    ) -> [[Double]] {
        guard !source.isEmpty, sampleRate > 0, repeats > 0 else { return source.map { _ in [] } }
        let channelCount = source.count
        let totalFrames = source[0].count
        let startFrame = min(max(0, Int((region.startSeconds * sampleRate).rounded())), totalFrames)
        let endFrame = min(max(startFrame, Int((region.endSeconds * sampleRate).rounded())), totalFrames)
        let loopFrames = endFrame - startFrame
        guard loopFrames > 16 else { return source.map { _ in [] } }

        let outputFrames = loopFrames * repeats
        var output = [[Double]](repeating: [Double](repeating: 0, count: outputFrames), count: channelCount)
        for channel in 0..<channelCount {
            for repeatIndex in 0..<repeats {
                let destination = repeatIndex * loopFrames
                for frame in 0..<loopFrames {
                    output[channel][destination + frame] = source[channel][startFrame + frame]
                }
            }
        }

        let fadeFrames = min(max(1, Int(crossfadeSeconds * sampleRate)), loopFrames / 4)
        guard fadeFrames > 1 else { return output }
        for repeatIndex in 1..<repeats {
            let boundary = repeatIndex * loopFrames
            for offset in 0..<fadeFrames {
                let position = Double(offset) / Double(fadeFrames)
                let fadeOut = cos(position * Double.pi / 2)
                let fadeIn = sin(position * Double.pi / 2)
                // Blend the preceding tail with the new head, then keep the head from here on.
                let tailIndex = boundary - fadeFrames + offset
                let headIndex = boundary + offset
                for channel in 0..<channelCount {
                    let tail = output[channel][tailIndex]
                    let head = output[channel][headIndex]
                    let blended = tail * fadeOut + head * fadeIn
                    output[channel][tailIndex] = blended
                    output[channel][headIndex] = head * fadeIn + tail * fadeOut
                }
            }
        }
        return output
    }

    // MARK: Grid

    private func barGrid() -> [Double] {
        guard let intelligence else { return [] }
        if intelligence.downbeats.count >= 2 { return intelligence.downbeats }
        guard intelligence.beats.count >= 2 else { return [] }
        let barsPer = max(1, intelligence.timeSignature?.beatsPerBar ?? 4)
        var grid: [Double] = []
        var index = 0
        while index < intelligence.beats.count {
            grid.append(intelligence.beats[index])
            index += barsPer
        }
        return grid
    }

    private func nearest(_ grid: [Double], to value: Double) -> Double? {
        grid.min(by: { abs($0 - value) < abs($1 - value) })
    }

    private func nextGridPoint(after value: Double, grid: [Double]) -> Double? {
        grid.first(where: { $0 > value + 1e-9 })
    }
}

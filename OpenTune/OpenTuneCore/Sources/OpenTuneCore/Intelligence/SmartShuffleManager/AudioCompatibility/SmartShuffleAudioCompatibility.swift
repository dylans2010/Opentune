import Foundation

/// Beat, energy and loudness continuity. Only measured values from a real
/// `TrackAudioAnalysis` are used; missing data returns `nil` so the ranking
/// pipeline can drop the term instead of guessing.
public enum SmartShuffleAudioCompatibility {
    /// Tempo distance folded over half and double time, which DJs and
    /// transition workflows treat as compatible. `nil` without both tempos.
    public static func tempoDistance(_ a: Double, _ b: Double) -> Double? {
        guard a > 0, b > 0 else { return nil }
        let direct = abs(a - b) / a
        let half = abs(a - b * 2) / a
        let double = abs(a * 2 - b) / a
        return min(direct, min(half, double))
    }

    /// Energy continuity against the session's running energy (or the current
    /// song's energy at the start of a session).
    public static func score(
        _ candidate: SmartShuffleCandidate,
        current: SmartShuffleCandidate?,
        session: SmartShuffleSession
    ) -> Double? {
        guard let audio = candidate.signals.audio else { return nil }
        guard audio.hasEnergy || audio.hasTempo else { return nil }
        var parts: [Double] = []

        let targetEnergy = session.averageEnergy ?? current?.signals.audio?.energy
        if let energy = audio.energy, let targetEnergy {
            parts.append(1 - min(1, abs(energy - targetEnergy) * 2.2))
        }

        if let bpm = audio.bpm, bpm > 0, let previous = current?.signals.audio?.bpm,
           let distance = tempoDistance(previous, bpm) {
            // A 0-2% drift is ideal, 10% is a noticeable jump.
            parts.append(1 - min(1, distance * 8))
        }

        guard !parts.isEmpty else { return nil }
        return (parts.reduce(0, +) / Double(parts.count)).clamped01
    }

    /// Transition Studio compatibility: energy and tempo continuity plus a
    /// loudness and outro/intro check. It stays outside real-time processing —
    /// this only ranks the order, it never renders audio.
    public static func transition(
        _ candidate: SmartShuffleCandidate,
        current: SmartShuffleCandidate?,
        preferences: SmartShufflePreferences
    ) -> Double? {
        guard preferences.transitionCompatibility > 0 else { return nil }
        guard let audio = candidate.signals.audio, let previous = current?.signals.audio else { return nil }
        var parts: [Double] = []

        if let a = audio.energy, let b = previous.energy {
            parts.append(1 - min(1, abs(a - b) * 1.8))
        }
        if let a = audio.bpm, a > 0, let b = previous.bpm, let distance = tempoDistance(b, a) {
            parts.append(1 - min(1, distance * 6))
        }
        if let a = audio.loudnessLUFS, let b = previous.loudnessLUFS {
            parts.append(1 - min(1, abs(a - b) / 9))
        }
        // A long fade-in or fade-out gives the transition room; a hard cut is
        // slightly less mixable.
        if let intro = audio.leadingSilence {
            parts.append(intro >= 0.6 ? 0.75 : 0.5)
        }
        if let outro = previous.trailingSilence {
            parts.append(outro >= 1.2 ? 0.95 : (outro >= 0.3 ? 0.7 : 0.45))
        }

        guard !parts.isEmpty else { return nil }
        return (parts.reduce(0, +) / Double(parts.count)).clamped01
    }
}

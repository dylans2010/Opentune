import CoreHaptics
import UIKit

// MARK: - Haptics engine
//
// Centralizes UI feedback haptics. The existing `Haptics` facade delegates
// here so every call site honors the active profile's preset, per-action
// toggles, intensity and validated custom sequences. Music Haptics
// (song-synchronized) stays with MusicHapticsManager — this engine only
// reports device capability for it.

@MainActor
@Observable
final class SKHapticsEngine {
    static let shared = SKHapticsEngine()

    private(set) var current = SKHapticsStyle()
    private var lastApplied: SKHapticsStyle?

    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    private let impactHeavy = UIImpactFeedbackGenerator(style: .heavy)
    private let selectionGen = UISelectionFeedbackGenerator()
    private let notificationGen = UINotificationFeedbackGenerator()

    /// Whether the device supports CHHapticEngine (Music Haptics, custom curves).
    let supportsHapticEngine: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    private init() {}

    func apply(_ style: SKHapticsStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style
        // Keep the legacy global key consistent for any pre-existing reads.
        UserDefaults.standard.set(style.effectiveEnabled, forKey: Haptics.enabledKey)
    }

    // MARK: Firing

    func isEnabled(_ action: SKHapticAction) -> Bool {
        current.isEnabled(action)
    }

    /// Fires feedback for a semantic action. `style` maps to the generator.
    func perform(_ action: SKHapticAction, style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard current.isEnabled(action) else { return }
        if let sequence = current.customSequences[action], !sequence.isEmpty {
            playSequence(sequence)
            return
        }
        fire(style: style, action: action)
    }

    func selection() {
        guard current.isEnabled(.button) || current.isEnabled(.styleSelection) else { return }
        guard current.effectiveEnabled else { return }
        selectionGen.selectionChanged()
    }

    func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let action: SKHapticAction =
            switch type {
            case .success: .success
            case .warning: .warning
            case .error: .error
            @unknown default: .success
            }
        guard current.isEnabled(action) else { return }
        notificationGen.notificationOccurred(type)
    }

    func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        fire(style: style, action: .button)
    }

    private func fire(style: UIImpactFeedbackGenerator.FeedbackStyle, action: SKHapticAction) {
        guard current.isEnabled(action) else { return }
        // Map configured intensity onto the generator strength.
        let intensity = current.effectiveIntensity
        switch style {
        case .light, .soft, .rigid:
            (intensity > 1.15 ? impactMedium : impactLight).impactOccurred()
        case .medium:
            (intensity > 1.15 ? impactHeavy : impactMedium).impactOccurred()
        case .heavy:
            impactHeavy.impactOccurred()
        @unknown default:
            impactLight.impactOccurred()
        }
    }

    /// Plays a validated custom sequence (delays + kinds only — no arbitrary
    /// code, only declared feedback events).
    private func playSequence(_ events: [SKHapticEvent]) {
        for event in events {
            let kind = event.kind
            let intensity = event.intensity * current.effectiveIntensity
            let apply = {
                switch kind {
                case "selection":
                    self.selectionGen.selectionChanged()
                case "success":
                    self.notificationGen.notificationOccurred(.success)
                case "warning":
                    self.notificationGen.notificationOccurred(.warning)
                case "error":
                    self.notificationGen.notificationOccurred(.error)
                default:
                    (intensity > 1.15 ? self.impactMedium : self.impactLight).impactOccurred()
                }
            }
            if event.delay <= 0 {
                apply()
            } else {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(min(event.delay, 2)))
                    guard self != nil, !Task.isCancelled else { return }
                    apply()
                }
            }
        }
    }

    // MARK: Presets

    func apply(preset: SKHapticsPreset) {
        var next = current
        next.preset = preset
        if preset == .disabled { next.globalEnabled = false }
        if preset == .system { next.globalEnabled = true }
        apply(next)
        // Persist through the manager so it lands in the active profile.
        SKStyleManager.shared.editCategory(.haptics) { $0.haptics = next }
    }
}

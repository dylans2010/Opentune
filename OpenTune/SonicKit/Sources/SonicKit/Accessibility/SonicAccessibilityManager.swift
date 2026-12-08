import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Whether sounds should play at all, and how strongly, given the person's
/// preference and the system's accessibility settings.
@MainActor
public final class SonicAccessibilityManager {
    /// The persistent preference for the onboarding's sound; on unless set to false.
    public static let onboardingSoundPreferenceKey = "com.OpenTune.SonicKit.OnboardingSound.isEnabled"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var isOnboardingSoundEnabled: Bool {
        get { defaults.object(forKey: Self.onboardingSoundPreferenceKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.onboardingSoundPreferenceKey) }
    }

    public var prefersReducedMotion: Bool {
        #if canImport(UIKit)
        UIAccessibility.isReduceMotionEnabled
        #elseif canImport(AppKit)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        false
        #endif
    }

    public var isScreenReaderRunning: Bool {
        #if canImport(UIKit)
        UIAccessibility.isVoiceOverRunning
        #elseif canImport(AppKit)
        NSWorkspace.shared.isVoiceOverEnabled
        #else
        false
        #endif
    }

    /// Gentle when motion is reduced — by the system or by the animation
    /// itself — and when a screen reader is speaking, so sound never competes
    /// with it.
    public func intensity(animationReducesMotion: Bool = false) -> SonicIntensity {
        animationReducesMotion || prefersReducedMotion || isScreenReaderRunning ? .gentle : .full
    }
}

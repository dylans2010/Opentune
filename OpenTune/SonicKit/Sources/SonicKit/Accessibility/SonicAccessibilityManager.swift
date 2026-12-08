import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
public final class SonicAccessibilityManager {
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

    public func intensity(animationReducesMotion: Bool = false) -> SonicIntensity {
        animationReducesMotion || prefersReducedMotion || isScreenReaderRunning ? .gentle : .full
    }
}

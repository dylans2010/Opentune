#if canImport(SwiftUI)
import SwiftUI

/// Platform-specific presentation shell around the shared settings content.
///
/// iOS uses a plain grouped list (the host pushes this view). macOS uses a wider form with a
/// settings-style column width. Neither creates its own navigation stack.
public struct AudioExperienceSettingsContainer: View {
    private let model: AudioExperienceSettingsModel

    public init(model: AudioExperienceSettingsModel) {
        self.model = model
    }

    public var body: some View {
        #if os(macOS)
        AudioExperienceSettingsView(model: model)
            .frame(minWidth: 520, minHeight: 520)
        #else
        AudioExperienceSettingsView(model: model)
        #endif
    }
}

/// A compact availability summary used by the settings header.
public struct AudioExperienceAvailabilityBadge: View {
    var isAvailable: Bool

    public var body: some View {
        Label(
            isAvailable ? "Available" : "Unavailable",
            systemImage: isAvailable ? "checkmark.circle" : "minus.circle"
        )
        .font(.caption2)
        .foregroundStyle(isAvailable ? .green : .secondary)
    }
}
#endif

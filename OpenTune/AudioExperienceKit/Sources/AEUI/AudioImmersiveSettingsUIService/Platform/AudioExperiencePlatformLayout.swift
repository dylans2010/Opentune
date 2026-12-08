#if canImport(SwiftUI)
import SwiftUI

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

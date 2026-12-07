#if canImport(SwiftUI)
import SwiftUI
import AEFoundation

/// The single Audio Experience settings screen, hosted by OpenTune's Settings hierarchy.
///
/// It contains no `NavigationStack`; the host owns navigation and registers this view once.
public struct AudioExperienceSettingsView: View {
    @ObservedObject private var model: AudioExperienceSettingsModel

    public init(model: AudioExperienceSettingsModel) {
        _model = ObservedObject(wrappedValue: model)
    }

    public var body: some View {
        Form {
            if !model.isSDKAvailable {
                Section {
                    Label(
                        "Audio Experience is unavailable in this build. Controls are disabled and no processing is reported as active.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.footnote)
                }
            }

            AudioExperienceGeneralSection(model: model)
            AudioExperienceImmersiveSection(model: model)
            AudioExperienceAdaptiveSection(model: model)
            AudioExperienceQualitySection(model: model)
            AudioExperienceStudioSection(model: model)
            AudioExperienceAcousticsSection(model: model)
            AudioExperienceIntelligenceSection(model: model)
            AudioExperienceOptimizationSection(model: model)
            AudioExperienceDownloadsSection(model: model)
            AudioExperienceHardwareSection(model: model)
            AudioExperienceStorageSection(model: model)
            AudioExperienceDiagnosticsSection(model: model)
        }
        .formStyle(.grouped)
        .navigationTitle("Audio Experience")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .tint(.accentColor)
        .task {
            await model.load()
        }
    }
}

/// A caption used under bypassed or unavailable controls.
struct AEControlCaption: View {
    var text: String
    var isWarning: Bool = false

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
    }
}

/// A settings row that is visibly unavailable, with the reason attached.
struct AEUnavailableRow: View {
    var title: String
    var symbol: String
    var reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .foregroundStyle(.secondary)
            Text(reason)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
#endif

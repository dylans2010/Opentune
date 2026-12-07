import SwiftUI
import AudioExperienceKit

/// Guided front/back and elevation clarity comparison.
///
/// The wizard records the listener's actual responses. It does not invent a preference score and
/// does not claim measured correction without a matching validated profile.
public struct HeadphoneCalibrationWizardView: View {
    public struct Profile: Identifiable, Sendable, Hashable {
        public var id: String
        public var name: String
        public var provenance: String

        public init(id: String, name: String, provenance: String) {
            self.id = id
            self.name = name
            self.provenance = provenance
        }
    }

    private let profiles: [Profile]
    private let onFinish: ((String?) -> Void)?

    @State private var step = 0
    @State private var candidateA: String
    @State private var candidateB: String
    @State private var frontBackChoice: String?
    @State private var elevationChoice: String?
    @State private var completed = false

    public init(
        profiles: [Profile] = [
            Profile(id: "default", name: "Default Profile", provenance: "Generic Output Profile"),
            Profile(id: "sofa", name: "Measured SOFA (if installed)", provenance: "Validated Measurement"),
        ],
        onFinish: ((String?) -> Void)? = nil
    ) {
        self.profiles = profiles
        self.onFinish = onFinish
        self._candidateA = State(initialValue: profiles.first?.id ?? "")
        self._candidateB = State(initialValue: profiles.last?.id ?? "")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)

            switch step {
            case 0: profileStep
            case 1: frontBackStep
            default: elevationStep
            }

            Spacer(minLength: 0)

            HStack {
                Button("Back") { step = max(0, step - 1) }
                    .disabled(step == 0)
                Spacer()
                if step < 2 {
                    Button("Next") { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Finish") { finish() }
                        .buttonStyle(.borderedProminent)
                        .disabled(frontBackChoice == nil || elevationChoice == nil)
                }
            }
        }
        .padding(20)
        .navigationTitle("Perceptual Calibration")
    }

    private var profileStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose two ear profiles to compare")
                .font(.headline)
            ForEach(profiles) { profile in
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                    Text(profile.provenance)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
            }
            Picker("Profile A", selection: $candidateA) {
                ForEach(profiles) { Text($0.name).tag($0.id) }
            }
            Picker("Profile B", selection: $candidateB) {
                ForEach(profiles) { Text($0.name).tag($0.id) }
            }
        }
    }

    private var frontBackStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Front / back")
                .font(.headline)
            Text("Play a familiar track and choose which profile keeps a centred vocal clearly in front.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach([candidateA, candidateB].filter { !$0.isEmpty }, id: \.self) { id in
                Button {
                    frontBackChoice = id
                } label: {
                    HStack {
                        Text(profiles.first { $0.id == id }?.name ?? id)
                        Spacer()
                        if frontBackChoice == id {
                            Image(systemName: "checkmark.circle.fill")
                        }
                    }
                    .padding(10)
                    .background(
                        frontBackChoice == id ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var elevationStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Elevation")
                .font(.headline)
            Text("Choose the profile that places height cues more clearly above the head.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach([candidateA, candidateB].filter { !$0.isEmpty }, id: \.self) { id in
                Button {
                    elevationChoice = id
                } label: {
                    HStack {
                        Text(profiles.first { $0.id == id }?.name ?? id)
                        Spacer()
                        if elevationChoice == id {
                            Image(systemName: "checkmark.circle.fill")
                        }
                    }
                    .padding(10)
                    .background(
                        elevationChoice == id ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                }
                .buttonStyle(.plain)
            }
            if completed {
                Text("Preference saved. This is a subjective preference, not a measured correction.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func finish() {
        guard !completed else { return }
        completed = true
        let chosen = elevationChoice ?? frontBackChoice
        onFinish?(chosen)
    }
}

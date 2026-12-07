import SwiftUI
import AudioExperienceKit

/// One stem row in the interactive mixer. Position values map to the spatial scene.
public struct AESMixerStem: Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var origin: AEStemOrigin
    public var gainDB: Double
    public var pan: Double
    public var isMuted: Bool
    public var isSoloed: Bool
    public var azimuthDegrees: Double
    public var elevationDegrees: Double

    public init(
        id: String,
        name: String,
        origin: AEStemOrigin,
        gainDB: Double = 0,
        pan: Double = 0,
        isMuted: Bool = false,
        isSoloed: Bool = false,
        azimuthDegrees: Double = 0,
        elevationDegrees: Double = 0
    ) {
        self.id = id
        self.name = name
        self.origin = origin
        self.gainDB = gainDB
        self.pan = pan
        self.isMuted = isMuted
        self.isSoloed = isSoloed
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
    }
}

/// Multi-stem workstation presented from Now Playing when stems are available.
public struct AEStudioMixerSheet: View {
    @Binding private var stems: [AESMixerStem]
    @Binding private var speed: Double
    @Binding private var pitchSemitones: Double
    @Binding private var loopStartSeconds: Double
    @Binding private var loopEndSeconds: Double
    @Binding private var isLoopEnabled: Bool
    private let durationSeconds: Double
    private let onReset: (() -> Void)?
    private let onClose: (() -> Void)?

    @State private var selectedStemID: String?

    public init(
        stems: Binding<[AESMixerStem]>,
        speed: Binding<Double>,
        pitchSemitones: Binding<Double>,
        loopStartSeconds: Binding<Double>,
        loopEndSeconds: Binding<Double>,
        isLoopEnabled: Binding<Bool>,
        durationSeconds: Double = 0,
        onReset: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self._stems = stems
        self._speed = speed
        self._pitchSemitones = pitchSemitones
        self._loopStartSeconds = loopStartSeconds
        self._loopEndSeconds = loopEndSeconds
        self._isLoopEnabled = isLoopEnabled
        self.durationSeconds = durationSeconds
        self.onReset = onReset
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    originNote
                    if stems.isEmpty {
                        Text("No stems are available for this track.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        stage
                        faders
                    }
                    practice
                }
                .padding(18)
            }
            .navigationTitle("Studio")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { onClose?() }
                }
                ToolbarItem(placement: .automatic) {
                    Button("Reset Mix") { onReset?() }
                        .disabled(stems.isEmpty)
                }
            }
        }
    }

    private var originNote: some View {
        Label(
            stems.contains(where: { $0.origin == .studioNative })
                ? "Native studio stems — delivered by the artist, not estimated."
                : "Estimated stems — separated on device. Not original studio multitracks.",
            systemImage: stems.contains(where: { $0.origin == .studioNative })
                ? "checkmark.seal"
                : "waveform.badge.mic"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var stage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Spatial Placement")
                .font(.footnote.weight(.semibold))
            SpatialStageVisualizerView(
                objects: stems.map {
                    AESpatialStageObject(
                        id: $0.id,
                        name: $0.name,
                        azimuthDegrees: $0.azimuthDegrees,
                        elevationDegrees: $0.elevationDegrees
                    )
                }
            )
            .frame(height: 180)
            .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard let id = selectedStemID ?? stems.first?.id,
                              let index = stems.firstIndex(where: { $0.id == id }) else { return }
                        let x = value.location.x
                        let y = value.location.y
                        stems[index].azimuthDegrees = min(max((x / 300 - 0.5) * 180, -180), 180)
                        stems[index].elevationDegrees = min(max((0.5 - y / 180) * 90, -90), 90)
                    }
            )
            .accessibilityLabel("Drag to place the selected stem")
        }
    }

    private var faders: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stems")
                .font(.footnote.weight(.semibold))
            ForEach($stems) { $stem in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button {
                            selectedStemID = stem.id
                        } label: {
                            Text(stem.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(selectedStemID == stem.id ? Color.accentColor : .primary)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button(stem.isMuted ? "Unmute" : "Mute") { stem.isMuted.toggle() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        Button(stem.isSoloed ? "Unsolo" : "Solo") { stem.isSoloed.toggle() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }

                    HStack(spacing: 10) {
                        Slider(value: $stem.gainDB, in: -60...6)
                            .accessibilityLabel("\(stem.name) volume")
                        Text(stem.gainDB <= -60 ? "−∞" : String(format: "%.1f dB", stem.gainDB))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    }

                    HStack(spacing: 10) {
                        Slider(value: $stem.pan, in: -1...1)
                            .accessibilityLabel("\(stem.name) pan")
                        Text(String(format: "%+.2f", stem.pan))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Practice")
                .font(.footnote.weight(.semibold))
            LabeledSlider(title: "Speed", value: $speed, range: 0.5...2)
            LabeledSlider(title: "Pitch (semitones)", value: $pitchSemitones, range: -12...12)
            Toggle("A/B Loop", isOn: $isLoopEnabled)
            if isLoopEnabled {
                LabeledSlider(
                    title: "Loop Start (s)",
                    value: $loopStartSeconds,
                    range: 0...max(1, durationSeconds)
                )
                LabeledSlider(
                    title: "Loop End (s)",
                    value: $loopEndSeconds,
                    range: 0...max(1, durationSeconds)
                )
                if loopEndSeconds <= loopStartSeconds {
                    Text("Loop end must be after loop start.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Text("Loop boundaries snap to the detected beat grid when analysis is available.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

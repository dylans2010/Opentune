import OpenTuneCore
import SwiftUI
import UIKit

// MARK: - Keyboard coordinator

@MainActor
final class MIEPromptKeyboardCoordinator: ObservableObject {
    @Published private(set) var keyboardHeight: CGFloat = 0
    @Published private(set) var isVisible = false

    private var tokens: [NSObjectProtocol] = []
    private var observing = false

    func start() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        tokens.append(center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            Task { @MainActor in
                let screenHeight = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first?.screen.bounds.height ?? frame.maxY
                let height = max(0, screenHeight - frame.minY)
                self?.apply(height: height, visible: height > 1)
            }
        })
        tokens.append(center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.apply(height: 0, visible: false)
            }
        })
    }

    func stop() {
        guard observing else { return }
        observing = false
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
        keyboardHeight = 0
        isVisible = false
    }

    private func apply(height: CGFloat, visible: Bool) {
        withAnimation(.easeOut(duration: 0.22)) {
            keyboardHeight = height
            isVisible = visible
        }
    }
}

// MARK: - Rainbow intelligence symbol

struct MIEIntelligenceSymbol: View {
    var phase: Double
    var size: CGFloat = 22
    var intensity: Double = 1

    var body: some View {
        Image(internalSymbol: .musicSparkles)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(MIERainbowColorEngine.angularGradient(phase: phase, spread: 0.45, opacity: intensity))
            .shadow(color: MIERainbowColorEngine.color(phase: phase, offset: 0.03).opacity(0.7), radius: 6)
            .accessibilityHidden(true)
    }
}

// MARK: - Prompt background

struct MIEPromptBackgroundView: View {
    var keyboardVisible: Bool
    @Environment(\.renderingPolicy) private var renderingPolicy

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !renderingPolicy.animatesDecorations)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            let phase = MIERainbowColorEngine.phase(at: now)
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    // Deep base keeps the composition grounded and readable.
                    Color(red: 0.035, green: 0.038, blue: 0.06)

                    // Large smoothly blended colour regions; every stop of the
                    // rainbow passes through over time.
                    region(color: MIERainbowColorEngine.color(phase: phase, offset: 0.02, intensity: 0.95), opacity: 0.62, size: CGSize(width: w * 1.25, height: h * 0.62), position: CGPoint(x: w * 0.18, y: h * 0.24))
                    region(color: MIERainbowColorEngine.color(phase: phase, offset: 0.13, intensity: 0.9), opacity: 0.46, size: CGSize(width: w * 1.1, height: h * 0.55), position: CGPoint(x: w * 0.9, y: h * 0.36))
                    region(color: MIERainbowColorEngine.color(phase: phase, offset: 0.4, intensity: 0.85), opacity: 0.36, size: CGSize(width: w * 1.3, height: h * 0.6), position: CGPoint(x: w * 0.2, y: h * 0.75))
                    region(color: MIERainbowColorEngine.color(phase: phase, offset: 0.62, intensity: 0.85), opacity: 0.34, size: CGSize(width: w * 1.1, height: h * 0.5), position: CGPoint(x: w * 0.88, y: h * 0.86))
                    region(color: MIERainbowColorEngine.color(phase: phase, offset: 0.8, intensity: 0.85), opacity: 0.3, size: CGSize(width: w * 0.95, height: h * 0.5), position: CGPoint(x: w * 0.45, y: h * 0.1))

                    // Illumination beneath the keyboard so the translucent
                    // system keyboard picks up the surrounding colour.
                    RadialGradient(
                        colors: [
                            MIERainbowColorEngine.color(phase: phase, offset: 0.05, intensity: 0.95).opacity(keyboardVisible ? 0.55 : 0.28),
                            MIERainbowColorEngine.color(phase: phase, offset: 0.14, intensity: 0.9).opacity(keyboardVisible ? 0.32 : 0.14),
                            Color.clear,
                        ],
                        center: .bottom,
                        startRadius: 10,
                        endRadius: keyboardVisible ? h * 0.48 : h * 0.34
                    )
                    .blendMode(.screen)

                    // Soft central glow behind the title and input.
                    RadialGradient(
                        colors: [
                            MIERainbowColorEngine.color(phase: phase, offset: 0.55, intensity: 0.85).opacity(0.2),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.5, y: 0.48),
                        startRadius: 20,
                        endRadius: w * 0.85
                    )

                    LinearGradient(
                        colors: [Color.black.opacity(0.12), Color.clear, Color.black.opacity(0.34)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(width: w, height: h)
            }
        }
        .ignoresSafeArea()
    }

    private func region(color: Color, opacity: Double, size: CGSize, position: CGPoint) -> some View {
        Ellipse()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(opacity * 0.42), Color.clear],
                    center: .center,
                    startRadius: 4,
                    endRadius: max(size.width, size.height) * 0.5
                )
            )
            .frame(width: size.width, height: size.height)
            .position(position)
            .blendMode(.screen)
    }
}

// MARK: - Glowing prompt input

struct MIEPlaylistPromptInputView: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var dictation: PromptDictationController
    var placeholder: String = "Describe Playlist…"
    var canSubmit: Bool
    var isGenerating: Bool = false
    var isRefining: Bool = false
    var onSubmit: () -> Void
    @Environment(\.renderingPolicy) private var renderingPolicy
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !renderingPolicy.animatesDecorations)) { context in
            let phase = MIERainbowColorEngine.phase(at: context.date.timeIntervalSinceReferenceDate)
            let focused = focus.wrappedValue
            inputBody(phase: phase, focused: focused)
        }
    }

    private func inputBody(phase: Double, focused: Bool) -> some View {
        HStack(spacing: 10) {
            MIEIntelligenceSymbol(phase: phase, size: 21)
                .frame(width: 28, height: 28)

            TextField(placeholder, text: $text)
                .font(.body)
                .foregroundStyle(.white)
                .tint(.white.opacity(0.85))
                .focused(focus)
                .submitLabel(.go)
                .onSubmit {
                    if canSubmit { onSubmit() }
                }
                .disabled(isGenerating)
                .accessibilityIdentifier("generate-playlist-prompt")
                .accessibilityLabel("Describe playlist")

            Button {
                if dictation.isRecording {
                    dictation.stop()
                } else {
                    let base = text
                    Task {
                        await dictation.start(baseText: base) { updated in
                            text = updated
                        }
                    }
                }
            } label: {
                Image(systemName: dictation.isRecording ? "stop.fill" : "mic.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(dictation.isRecording ? Color.red : Color.white.opacity(0.8))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .background(
                Circle()
                    .fill(Color.white.opacity(dictation.isRecording ? 0.16 : 0.07))
            )
            .disabled(isGenerating)
            .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Dictate prompt")
            .accessibilityIdentifier("generate-playlist-dictate")

            if canSubmit {
                Button(action: onSubmit) {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(MIERainbowColorEngine.gradient(phase: phase, spread: 0.14, opacity: 0.95))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75)
                        )
                        .shadow(color: MIERainbowColorEngine.color(phase: phase, offset: 0.06).opacity(0.55), radius: 8)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isGenerating)
                .accessibilityIdentifier("generate-playlist-run")
                .accessibilityLabel("Generate playlist")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .frame(minHeight: 58)
        .background {
            ZStack {
                // Outer rainbow illumination.
                Capsule()
                    .fill(MIERainbowColorEngine.gradient(phase: phase, spread: 0.22, opacity: focused ? 0.6 : 0.4))
                    .blur(radius: 16)
                    .scaleEffect(x: 1.025, y: 1.32)
                    .offset(y: 1)
                    .opacity(focused ? 1 : 0.78)
                // Translucent dark body.
                if reduceTransparency {
                    Capsule()
                        .fill(Color(red: 0.04, green: 0.045, blue: 0.075).opacity(0.92))
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                    Capsule()
                        .fill(Color(red: 0.04, green: 0.045, blue: 0.075).opacity(0.58))
                }
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.09), Color.clear, Color.black.opacity(0.16)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        }
        .overlay {
            Capsule()
                .strokeBorder(
                    MIERainbowColorEngine.gradient(phase: phase, spread: 0.24, opacity: focused ? 0.95 : 0.65),
                    lineWidth: focused ? 1.3 : 1.0
                )
        }
        .shadow(
            color: MIERainbowColorEngine.color(phase: phase, offset: 0.08).opacity(focused ? 0.34 : 0.2),
            radius: focused ? 20 : 12,
            y: 4
        )
        .animation(.easeInOut(duration: 0.25), value: focused)
    }
}

// MARK: - Prompt screen (Phase A)

struct MIEPlaylistPromptView: View {
    @Binding var prompt: String
    var focus: FocusState<Bool>.Binding
    @ObservedObject var dictation: PromptDictationController
    var canSubmit: Bool
    var ideas: [String]
    var recentSessions: [MIEGenerationSession]
    var topBar: AnyView
    var onSubmit: () -> Void
    var onIdea: (String) -> Void
    var onRecent: (MIEGenerationSession) -> Void

    @StateObject private var keyboard = MIEPromptKeyboardCoordinator()
    @Environment(\.renderingPolicy) private var renderingPolicy

    var body: some View {
        ZStack {
            MIEPromptBackgroundView(keyboardVisible: keyboard.isVisible)

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.top, AppSpacing.sm)

                Spacer(minLength: 12)

                VStack(spacing: 8) {
                    Text("Create a Playlist")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: Color.black.opacity(0.28), radius: 12, y: 4)
                        .accessibilityAddTraits(.isHeader)

                    TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !renderingPolicy.animatesDecorations)) { context in
                        let phase = MIERainbowColorEngine.phase(at: context.date.timeIntervalSinceReferenceDate)
                        Text("WITH JUST A DESCRIPTION")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .tracking(2.4)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.86),
                                        MIERainbowColorEngine.color(phase: phase, offset: 0.1, intensity: 0.95).opacity(0.95),
                                        Color.white.opacity(0.82),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    }
                    .accessibilityLabel("With just a description")
                }
                .padding(.horizontal, 24)

                Spacer(minLength: 16)

                VStack(spacing: 14) {
                    if !recentSessions.isEmpty, !keyboard.isVisible {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Recent")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.white.opacity(0.62))
                                .padding(.horizontal, 4)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: AppSpacing.xs) {
                                    ForEach(Array(recentSessions.enumerated()), id: \.offset) { _, session in
                                        GeneratePlaylistRecentCard(session: session) {
                                            onRecent(session)
                                        }
                                    }
                                }
                            }
                            .scrollClipDisabled()
                        }
                        .frame(maxWidth: 560)
                    }

                    MIEPlaylistPromptInputView(
                        text: $prompt,
                        focus: focus,
                        dictation: dictation,
                        placeholder: "Describe Playlist…",
                        canSubmit: canSubmit,
                        onSubmit: onSubmit
                    )
                    .frame(maxWidth: 560)

                    if prompt.isEmpty, !keyboard.isVisible {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(ideas, id: \.self) { idea in
                                    Button {
                                        Haptics.selection()
                                        onIdea(idea)
                                    } label: {
                                        Text(idea)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.white.opacity(0.86))
                                            .lineLimit(1)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .background(Color.white.opacity(0.06), in: Capsule())
                                            .overlay(
                                                Capsule()
                                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                        .scrollClipDisabled()
                        .frame(maxWidth: 560)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, keyboard.isVisible ? 8 : 22)
            }
        }
        .onAppear { keyboard.start() }
        .onDisappear { keyboard.stop() }
    }
}

// MARK: - Immersive processing view (Phases B–H)

struct MIEImmersiveGenerationView: View {
    let prompt: String
    let stage: String
    let progress: Double
    let seedSongs: [Song]
    let previewSongs: [Song]
    let resultSongs: [Song]
    let isRevealing: Bool
    let sessionKey: Int
    var onCancel: () -> Void
    var onDebugSimulateFailure: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var diagnostics = MIERendererDiagnostics.shared
    @State private var candidates: [MIEArtworkCandidate] = []
    @State private var resultKeys: [String] = []
    @State private var restartToken = 0
    @State private var promptVisible = false

    #if DEBUG
    @State private var showDiagnostics = false
    @State private var debugBloomDisabled = false
    @State private var debugMotionDisabled = false
    @State private var debugEmptyCache = false
    @State private var debugOffline = false
    @State private var debugColumns = 5
    @State private var debugRows = 7
    #endif

    private var inputSignature: String {
        let seeds = seedSongs.prefix(200).map(\.videoId).joined(separator: ",")
        let previews = previewSongs.map(\.videoId).joined(separator: ",")
        let results = resultSongs.map(\.videoId).joined(separator: ",")
        return "\(prompt)|\(seeds)|\(previews)|\(results)"
    }

    private var performanceConstrained: Bool {
        !renderingPolicy.allowsDecorativeAnimation
            || renderingPolicy.isLowPowerMode
            || renderingPolicy.isMemoryPressured
            || renderingPolicy.thermal >= .serious
    }

    var body: some View {
        ZStack {
            Color(red: 0.005, green: 0.007, blue: 0.014)
                .ignoresSafeArea()

            mosaicView
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack {
                Spacer()
                promptPill
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .opacity(promptVisible ? 1 : 0)
                    .offset(y: promptVisible ? 0 : 26)
            }
            .allowsHitTesting(true)

            #if DEBUG
            VStack {
                HStack {
                    Spacer()
                    Button {
                        showDiagnostics = true
                    } label: {
                        Image(systemName: "ladybug.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .frame(width: 36, height: 36)
                            .background(Color.black.opacity(0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Generation diagnostics")
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            #endif
        }
        .onAppear {
            updateCandidates()
            promptVisible = false
            withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.5).delay(0.1)) {
                promptVisible = true
            }
            MIEMotionDepthController.shared.start()
            if !isRevealing {
                diagnostics.generationLifecycle = "generating"
            }
        }
        .onChange(of: inputSignature) { _, _ in
            updateCandidates()
        }
        .onChange(of: isRevealing) { _, revealing in
            diagnostics.generationLifecycle = revealing ? "revealingResult" : "generating"
        }
        .onChange(of: stage) { _, newStage in
            #if DEBUG
            print("[MIE] stage: \(newStage) progress: \(progress)")
            #endif
            if UIAccessibility.isVoiceOverRunning, !newStage.isEmpty, !isRevealing {
                UIAccessibility.post(notification: .announcement, argument: newStage)
            }
        }
        .onDisappear {
            MIEMotionDepthController.shared.stop()
        }
        .preferredColorScheme(.dark)
        #if DEBUG
        .sheet(isPresented: $showDiagnostics) {
            MIEDiagnosticsView(
                diagnostics: diagnostics,
                bloomDisabled: $debugBloomDisabled,
                motionDisabled: $debugMotionDisabled,
                emptyCache: $debugEmptyCache,
                offline: $debugOffline,
                columns: $debugColumns,
                rows: $debugRows,
                onRestart: { restartToken += 1 },
                onRebuildCache: {
                    let all = seedSongs + previewSongs + resultSongs
                    Task {
                        await MIEArtworkCacheManager.shared.rebuildCache(songs: all, limit: 120)
                    }
                },
                onSimulateFailure: onDebugSimulateFailure
            )
        }
        #endif
    }

    private var promptPill: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !renderingPolicy.animatesDecorations)) { context in
            let phase = MIERainbowColorEngine.phase(at: context.date.timeIntervalSinceReferenceDate)
            promptCapsule(phase: phase)
        }
    }

    @ViewBuilder
    private var mosaicView: some View {
        #if DEBUG
        MIEArtworkMosaicView(
            candidates: candidates,
            resultKeys: resultKeys,
            isRevealing: isRevealing,
            restartToken: restartToken + sessionKey * 97,
            reduceMotion: reduceMotion || debugMotionDisabled,
            disableBloom: debugBloomDisabled,
            emptyCacheMode: debugEmptyCache,
            columns: debugColumns,
            rows: debugRows,
            performanceConstrained: performanceConstrained || debugBloomDisabled
        )
        #else
        MIEArtworkMosaicView(
            candidates: candidates,
            resultKeys: resultKeys,
            isRevealing: isRevealing,
            restartToken: restartToken + sessionKey * 97,
            reduceMotion: reduceMotion,
            disableBloom: false,
            emptyCacheMode: false,
            columns: 5,
            rows: 7,
            performanceConstrained: performanceConstrained
        )
        #endif
    }

    private func promptCapsule(phase: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return HStack(spacing: 12) {
            MIEIntelligenceSymbol(phase: phase, size: 21)
                .frame(width: 28, height: 28)
                .opacity(isRevealing ? 0.45 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.isEmpty ? String(localized: "Creating your playlist") : prompt)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !isRevealing, !stage.isEmpty {
                    Text(stage)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel generation")
            .accessibilityIdentifier("generate-playlist-cancel")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background {
            ZStack {
                shape
                    .fill(MIERainbowColorEngine.gradient(phase: phase, spread: 0.2, opacity: 0.32))
                    .blur(radius: 18)
                    .scaleEffect(x: 1.02, y: 1.3)
                    .opacity(isRevealing ? 0.5 : 0.9)
                if reduceTransparency {
                    shape.fill(Color(red: 0.03, green: 0.035, blue: 0.06).opacity(0.92))
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color(red: 0.03, green: 0.035, blue: 0.06).opacity(0.62))
                }
            }
        }
        .overlay {
            shape.strokeBorder(
                MIERainbowColorEngine.gradient(phase: phase, spread: 0.22, opacity: isRevealing ? 0.4 : 0.72),
                lineWidth: 1
            )
        }
        .shadow(color: MIERainbowColorEngine.color(phase: phase, offset: 0.08).opacity(isRevealing ? 0.2 : 0.36), radius: 16, y: 4)
        .frame(maxWidth: 560)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Generating playlist for \(prompt). \(stage)")
    }

    private func updateCandidates() {
        candidates = MIEArtworkSelectionEngine.candidates(
            prompt: prompt,
            seedSongs: seedSongs,
            previewSongs: previewSongs,
            resultSongs: resultSongs
        )
        if !resultSongs.isEmpty {
            resultKeys = MIEArtworkSelectionEngine.resultKeys(for: resultSongs)
        }
    }
}

// MARK: - DEBUG diagnostics

#if DEBUG
struct MIEDiagnosticsView: View {
    @ObservedObject var diagnostics: MIERendererDiagnostics
    @Binding var bloomDisabled: Bool
    @Binding var motionDisabled: Bool
    @Binding var emptyCache: Bool
    @Binding var offline: Bool
    @Binding var columns: Int
    @Binding var rows: Int
    var onRestart: () -> Void
    var onRebuildCache: () -> Void
    var onSimulateFailure: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private var diskText: String {
        let mb = Double(diagnostics.cache.diskBytes) / (1024 * 1024)
        return String(format: "%.1f MB", mb)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Live") {
                    row("Animation state", diagnostics.animationState)
                    row("Lifecycle", diagnostics.generationLifecycle)
                    row("Tiles", "\(diagnostics.tileCount)")
                    row("FPS", String(format: "%.1f", diagnostics.fps))
                    row("Frame", String(format: "%.2f ms", diagnostics.frameMs))
                    row("Quality", diagnostics.quality)
                    row("Rainbow phase", String(format: "%.3f", diagnostics.rainbowPhase))
                    row("Density", diagnostics.density)
                }
                Section("Artwork cache") {
                    row("Indexed artworks", "\(diagnostics.cache.indexedCount)")
                    row("Cached artworks", "\(diagnostics.cache.cachedCount)")
                    row("Disk usage", diskText)
                    row("Memory entries", "\(diagnostics.cache.memoryCount)")
                    row("GPU textures", "\(diagnostics.gpuTexturesUsed)")
                    row("Hit rate", String(format: "%.0f%%", diagnostics.cache.hitRate * 100))
                    row("Downloads", "\(diagnostics.cache.downloads)")
                    row("Failures", "\(diagnostics.cache.failures)")
                    row("Active downloads", "\(diagnostics.cache.activeDownloads)")
                }
                Section("Animation preview") {
                    Button("Preview complete animation") { onRestart() }
                    Toggle("Empty cache preview", isOn: $emptyCache)
                    Toggle("Offline artwork mode", isOn: $offline)
                        .onChange(of: offline) { _, value in
                            Task { await MIEArtworkCacheManager.shared.setOfflineMode(value) }
                        }
                    Toggle("Disable bloom", isOn: $bloomDisabled)
                    Toggle("Disable motion", isOn: $motionDisabled)
                }
                Section("Mosaic density") {
                    HStack(spacing: 8) {
                        densityButton("4×5", cols: 4, rowCount: 5)
                        densityButton("5×7", cols: 5, rowCount: 7)
                        densityButton("6×8", cols: 6, rowCount: 8)
                    }
                }
                Section("Cache maintenance") {
                    Button("Rebuild artwork cache") { onRebuildCache() }
                    Button("Clear artwork cache", role: .destructive) {
                        Task { await MIEArtworkCacheManager.shared.clearAll() }
                    }
                }
                if let onSimulateFailure {
                    Section("Lifecycle simulation") {
                        Button("Simulate generation failure", role: .destructive) {
                            dismiss()
                            onSimulateFailure()
                        }
                    }
                }
            }
            .navigationTitle("MIE Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .font(.footnote)
    }

    private func densityButton(_ label: String, cols: Int, rowCount: Int) -> some View {
        Button(label) {
            columns = cols
            rows = rowCount
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            (columns == cols && rows == rowCount) ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.08),
            in: Capsule()
        )
    }
}
#endif

// MARK: - Keyboard glow behind the system keyboard

/// Passthrough window that never takes touches.
private final class MIEPassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

/// Shows a rainbow glow in a window placed just below the system keyboard
/// window, so the translucent keyboard blurs the colour behind it.
@MainActor
final class MIEKeyboardGlowController {
    static let shared = MIEKeyboardGlowController()

    private var window: UIWindow?
    private var tokens: [NSObjectProtocol] = []
    private var active = false

    func start() {
        guard !active else { return }
        active = true
        let center = NotificationCenter.default
        tokens.append(center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            Task { @MainActor in
                self?.update(frame: frame, duration: duration)
            }
        })
        tokens.append(center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hide()
            }
        })
    }

    func stop() {
        guard active else { return }
        active = false
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
        hide()
        window?.rootViewController = nil
        window = nil
    }

    private func update(frame: CGRect, duration: Double) {
        guard active, frame.width > 0, frame.height > 0 else {
            hide()
            return
        }
        guard let glowWindow = ensureWindow() else { return }
        glowWindow.isHidden = false
        UIView.animate(withDuration: max(0.01, duration), delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            glowWindow.frame = frame
        }
    }

    private func hide() {
        guard let window else { return }
        window.isHidden = true
    }

    private func ensureWindow() -> UIWindow? {
        if let window { return window }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return nil }
        let created = MIEPassthroughWindow(windowScene: scene)
        created.windowLevel = UIWindow.Level.alert + 1
        created.backgroundColor = .clear
        created.isOpaque = false
        created.isUserInteractionEnabled = false
        created.isHidden = false
        let host = UIHostingController(rootView: MIEKeyboardGlowView())
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        created.rootViewController = host
        window = created
        return created
    }
}

/// Warm amber-style glow that sits behind the keyboard blur. The shape stays
/// the same as the reference: a bright rim at the top edge that falls into a
/// dark wash, with a faint second colour in the bottom corners. The hue moves
/// slowly through the rainbow over time.
struct MIEKeyboardGlowView: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
            let phase = MIERainbowColorEngine.phase(at: context.date.timeIntervalSinceReferenceDate)
            glow(phase: phase)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private func glow(phase: Double) -> some View {
        let warm = MIERainbowColorEngine.color(phase: phase, offset: 0.0, intensity: 1)
        let warmDeep = MIERainbowColorEngine.color(phase: phase, offset: 0.02, intensity: 0.55)
        let hot = MIERainbowColorEngine.color(phase: phase, offset: -0.015, intensity: 1)
        // A distant hue for the soft lower corners, like the violet at the
        // bottom of the reference image.
        let far = MIERainbowColorEngine.color(phase: phase, offset: 0.38, intensity: 0.85)

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Deep base, tinted with the current colour so the keys sit on
                // a dark warm field instead of pure black.
                LinearGradient(
                    colors: [
                        Color(red: 0.16, green: 0.10, blue: 0.06).opacity(0.85),
                        Color(red: 0.08, green: 0.05, blue: 0.04),
                        Color(red: 0.03, green: 0.025, blue: 0.03),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Broad dark wash of the current hue through the middle.
                LinearGradient(
                    colors: [
                        warmDeep.opacity(0.55),
                        warmDeep.opacity(0.22),
                        Color.clear,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Bright rim at the top edge, falling off quickly.
                LinearGradient(
                    stops: [
                        .init(color: hot.opacity(0.98), location: 0.0),
                        .init(color: warm.opacity(0.9), location: 0.06),
                        .init(color: warm.opacity(0.62), location: 0.16),
                        .init(color: warmDeep.opacity(0.34), location: 0.32),
                        .init(color: Color.clear, location: 0.6),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Thin lighter line at the very top, like a light source just
                // above the keyboard.
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.55),
                        hot.opacity(0.28),
                        Color.clear,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(24, h * 0.14))
                .frame(maxHeight: .infinity, alignment: .top)
                .blendMode(.screen)

                // Wide soft glow across the top, slightly off-centre so the
                // rim looks like light, not a flat bar.
                RadialGradient(
                    colors: [
                        warm.opacity(0.8),
                        warm.opacity(0.35),
                        warmDeep.opacity(0.12),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.5, y: -0.04),
                    startRadius: 0,
                    endRadius: max(w, h) * 0.62
                )
                .blendMode(.screen)

                // Soft lower-corner colour, slowly drifting with the rainbow.
                RadialGradient(
                    colors: [far.opacity(0.32), Color.clear],
                    center: .bottomLeading,
                    startRadius: 0,
                    endRadius: max(w, h) * 0.3
                )
                .blendMode(.screen)
                RadialGradient(
                    colors: [far.opacity(0.26), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 0,
                    endRadius: max(w, h) * 0.26
                )
                .blendMode(.screen)
            }
            .frame(width: w, height: h)
            .compositingGroup()
        }
    }
}

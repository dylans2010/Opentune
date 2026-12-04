import PhotosUI
import SwiftUI

struct ArtworkCustomizerView: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (UIImage) -> Void

    // MARK: - Models & Presets

    enum BackgroundStyle: String, CaseIterable, Identifiable, Sendable {
        case horizontal = "Horizontal"
        case vertical = "Vertical"
        case radial = "Radial"
        case corners = "Corners"
        case solid = "Solid"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .horizontal: return "arrow.left.and.right"
            case .vertical: return "arrow.up.and.down"
            case .radial: return "circle.circle"
            case .corners: return "square.grid.2x2"
            case .solid: return "square.fill"
            }
        }
    }

    enum BackgroundPattern: String, CaseIterable, Identifiable, Sendable {
        case none = "None"
        case meshWave = "Mesh Wave"
        case dots = "Dots"
        case grid = "Grid"
        case vinylGrooves = "Vinyl"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .none: return "slash.circle"
            case .meshWave: return "water.waves"
            case .dots: return "circle.grid.3x3.fill"
            case .grid: return "grid"
            case .vinylGrooves: return "opticaldisc"
            }
        }
    }

    enum FrameStyle: String, CaseIterable, Identifiable, Sendable {
        case none = "None"
        case cleanBorder = "Clean Border"
        case vinylSleeve = "Vinyl Sleeve"
        case parentalAdvisory = "OPENTUNE Badge"
        case polaroid = "Polaroid"
        case neonGlow = "Neon Glow"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .none: return "rectangle.dashed"
            case .cleanBorder: return "square"
            case .vinylSleeve: return "record.circle"
            case .parentalAdvisory: return "checkmark.seal.fill"
            case .polaroid: return "photo.artframe"
            case .neonGlow: return "sparkles.rectangle.stack"
            }
        }
    }

    enum LabelFontStyle: String, CaseIterable, Identifiable, Sendable {
        case modernSans = "Modern Sans"
        case rounded = "Rounded"
        case editorialSerif = "Editorial Serif"
        case monospace = "Monospace"
        case boldCondensed = "Bold Condensed"

        var id: String { rawValue }

        var shortName: String {
            switch self {
            case .modernSans: return "Sans"
            case .rounded: return "Rounded"
            case .editorialSerif: return "Serif"
            case .monospace: return "Mono"
            case .boldCondensed: return "Condensed"
            }
        }

        func font(size: CGFloat, isBold: Bool, isItalic: Bool) -> Font {
            let weight: Font.Weight = switch self {
            case .boldCondensed: isBold ? .heavy : .bold
            default: isBold ? .bold : .medium
            }
            let design: Font.Design = switch self {
            case .modernSans, .boldCondensed: .default
            case .rounded: .rounded
            case .editorialSerif: .serif
            case .monospace: .monospaced
            }
            var font = Font.system(size: size, weight: weight, design: design)
            if self == .boldCondensed {
                font = font.width(.condensed)
            }
            if isItalic {
                font = font.italic()
            }
            return font
        }
    }

    enum TextAlignmentOption: String, CaseIterable, Identifiable, Sendable {
        case leading = "Leading"
        case center = "Center"
        case trailing = "Trailing"

        var id: String { rawValue }

        var alignment: TextAlignment {
            switch self {
            case .leading: return .leading
            case .center: return .center
            case .trailing: return .trailing
            }
        }

        var systemImage: String {
            switch self {
            case .leading: return "text.alignleft"
            case .center: return "text.aligncenter"
            case .trailing: return "text.alignright"
            }
        }
    }

    enum StickerCategory: String, CaseIterable, Identifiable, Sendable {
        case music = "Music"
        case moods = "Moods"
        case geometric = "Shapes"
        case retro = "Retro & Vinyl"
        case emojis = "Emojis"

        var id: String { rawValue }
    }

    struct TextLayer: Identifiable, Equatable {
        let id: UUID
        var text: String
        var color: Color
        var fontSize: CGFloat
        var fontStyle: LabelFontStyle
        var alignment: TextAlignmentOption
        var isBold: Bool
        var isItalic: Bool
        var letterSpacing: CGFloat
        var hasDropShadow: Bool
        var hasPillBadge: Bool
        var pillColor: Color
        var scale: CGFloat
        var rotationDegrees: Double
        var offset: CGSize

        init(
            id: UUID = UUID(),
            text: String,
            color: Color = .white,
            fontSize: CGFloat = 32,
            fontStyle: LabelFontStyle = .modernSans,
            alignment: TextAlignmentOption = .center,
            isBold: Bool = true,
            isItalic: Bool = false,
            letterSpacing: CGFloat = 0,
            hasDropShadow: Bool = true,
            hasPillBadge: Bool = false,
            pillColor: Color = .black.opacity(0.45),
            scale: CGFloat = 1.0,
            rotationDegrees: Double = 0,
            offset: CGSize = .zero
        ) {
            self.id = id
            self.text = text
            self.color = color
            self.fontSize = fontSize
            self.fontStyle = fontStyle
            self.alignment = alignment
            self.isBold = isBold
            self.isItalic = isItalic
            self.letterSpacing = letterSpacing
            self.hasDropShadow = hasDropShadow
            self.hasPillBadge = hasPillBadge
            self.pillColor = pillColor
            self.scale = scale
            self.rotationDegrees = rotationDegrees
            self.offset = offset
        }
    }

    struct StickerLayer: Identifiable, Equatable {
        let id: UUID
        var content: String
        var isSymbol: Bool
        var color: Color
        var size: CGFloat
        var scale: CGFloat
        var rotationDegrees: Double
        var opacity: Double
        var offset: CGSize

        init(
            id: UUID = UUID(),
            content: String,
            isSymbol: Bool,
            color: Color = .white,
            size: CGFloat = 54,
            scale: CGFloat = 1.0,
            rotationDegrees: Double = 0,
            opacity: Double = 1.0,
            offset: CGSize = .zero
        ) {
            self.id = id
            self.content = content
            self.isSymbol = isSymbol
            self.color = color
            self.size = size
            self.scale = scale
            self.rotationDegrees = rotationDegrees
            self.opacity = opacity
            self.offset = offset
        }
    }

    struct ImageLayer: Identifiable, Equatable {
        let id: UUID
        var image: UIImage
        var scale: CGFloat
        var rotationDegrees: Double
        var opacity: Double
        var blurRadius: CGFloat
        var offset: CGSize

        init(
            id: UUID = UUID(),
            image: UIImage,
            scale: CGFloat = 0.65,
            rotationDegrees: Double = 0,
            opacity: Double = 1.0,
            blurRadius: CGFloat = 0,
            offset: CGSize = .zero
        ) {
            self.id = id
            self.image = image
            self.scale = scale
            self.rotationDegrees = rotationDegrees
            self.opacity = opacity
            self.blurRadius = blurRadius
            self.offset = offset
        }

        static func == (lhs: ImageLayer, rhs: ImageLayer) -> Bool {
            lhs.id == rhs.id
                && lhs.scale == rhs.scale
                && lhs.rotationDegrees == rhs.rotationDegrees
                && lhs.opacity == rhs.opacity
                && lhs.blurRadius == rhs.blurRadius
                && lhs.offset == rhs.offset
        }
    }

    private enum ArtworkFilter: String, CaseIterable, Identifiable {
        case original = "Original"
        case vibrant = "Vibrant"
        case soft = "Soft"
        case monochrome = "Monochrome"
        case warm = "Warm"
        case cool = "Cool"
        case noir = "Noir"

        var id: String { rawValue }

        var saturation: Double {
            switch self {
            case .original: 1
            case .vibrant: 1.42
            case .soft: 0.72
            case .monochrome, .noir: 0
            case .warm: 1.08
            case .cool: 1.05
            }
        }

        var contrast: Double {
            switch self {
            case .original, .warm: 1.0
            case .vibrant: 1.12
            case .soft: 0.88
            case .monochrome: 1.08
            case .cool: 1.06
            case .noir: 1.45
            }
        }

        var brightness: Double {
            switch self {
            case .original, .vibrant, .monochrome, .cool: 0
            case .soft: 0.06
            case .warm: 0.02
            case .noir: -0.035
            }
        }

        var tintColor: Color? {
            switch self {
            case .warm: Color(red: 1, green: 0.78, blue: 0.54)
            case .cool: Color(red: 0.60, green: 0.78, blue: 1)
            default: nil
            }
        }
    }

    private struct ArtworkLook: Identifiable {
        let name: String
        let colors: [Color]
        let style: BackgroundStyle
        let pattern: BackgroundPattern
        let patternOpacity: Double
        let frame: FrameStyle
        let frameColor: Color
        let filter: ArtworkFilter
        let grain: Double
        let vignette: Double

        var id: String { name }

        static let all: [ArtworkLook] = [
            ArtworkLook(
                name: "Studio",
                colors: [Color(red: 0.36, green: 0.17, blue: 0.45), Color(red: 0.78, green: 0.28, blue: 0.38), Color(red: 0.95, green: 0.56, blue: 0.32)],
                style: .corners, pattern: .none, patternOpacity: 0.22,
                frame: .none, frameColor: .white, filter: .original, grain: 0, vignette: 0
            ),
            ArtworkLook(
                name: "After Hours",
                colors: [Color(red: 0.06, green: 0.08, blue: 0.22), Color(red: 0.28, green: 0.12, blue: 0.46), Color(red: 0.04, green: 0.42, blue: 0.58)],
                style: .radial, pattern: .meshWave, patternOpacity: 0.2,
                frame: .cleanBorder, frameColor: Color(red: 0.35, green: 0.86, blue: 1), filter: .cool, grain: 0.12, vignette: 0.32
            ),
            ArtworkLook(
                name: "Sunset Print",
                colors: [Color(red: 0.98, green: 0.72, blue: 0.40), Color(red: 0.91, green: 0.31, blue: 0.34), Color(red: 0.43, green: 0.15, blue: 0.34)],
                style: .vertical, pattern: .dots, patternOpacity: 0.16,
                frame: .polaroid, frameColor: Color(red: 0.97, green: 0.91, blue: 0.76), filter: .warm, grain: 0.2, vignette: 0.08
            ),
            ArtworkLook(
                name: "Vinyl Press",
                colors: [Color(red: 0.12, green: 0.10, blue: 0.10), Color(red: 0.52, green: 0.20, blue: 0.16), Color(red: 0.82, green: 0.54, blue: 0.30)],
                style: .corners, pattern: .vinylGrooves, patternOpacity: 0.24,
                frame: .vinylSleeve, frameColor: Color(red: 0.93, green: 0.84, blue: 0.67), filter: .soft, grain: 0.26, vignette: 0.3
            ),
            ArtworkLook(
                name: "Neon Static",
                colors: [Color(red: 0.08, green: 0.04, blue: 0.2), Color(red: 0.63, green: 0.06, blue: 0.52), Color(red: 0.04, green: 0.49, blue: 0.64)],
                style: .radial, pattern: .grid, patternOpacity: 0.2,
                frame: .neonGlow, frameColor: Color(red: 0.32, green: 0.95, blue: 1), filter: .vibrant, grain: 0.08, vignette: 0.24
            ),
            ArtworkLook(
                name: "Silver Screen",
                colors: [Color(white: 0.08), Color(white: 0.34), Color(white: 0.68)],
                style: .horizontal, pattern: .none, patternOpacity: 0.22,
                frame: .cleanBorder, frameColor: .white, filter: .noir, grain: 0.18, vignette: 0.26
            ),
        ]
    }

    private struct CanvasSnapshot: Equatable {
        var backgroundColors: [Color]
        var backgroundStyle: BackgroundStyle
        var backgroundPattern: BackgroundPattern
        var patternOpacity: Double
        var frameStyle: FrameStyle
        var frameColor: Color
        var frameWidth: CGFloat
        var filmGrainIntensity: Double
        var vignetteIntensity: Double
        var artworkFilter: ArtworkFilter
        var filterStrength: Double
        var textLayers: [TextLayer]
        var stickerLayers: [StickerLayer]
        var imageLayers: [ImageLayer]
    }

    private enum ActiveSelection: Equatable {
        case text(UUID)
        case sticker(UUID)
        case image(UUID)
    }

    // MARK: - Default Values

    private static let defaultColors: [Color] = [
        Color(red: 0.36, green: 0.17, blue: 0.45),
        Color(red: 0.78, green: 0.28, blue: 0.38),
        Color(red: 0.95, green: 0.56, blue: 0.32),
    ]

    // MARK: - Canvas State

    @State private var backgroundColors: [Color] = defaultColors
    @State private var backgroundStyle: BackgroundStyle = .corners
    @State private var backgroundPattern: BackgroundPattern = .none
    @State private var patternOpacity: Double = 0.22

    @State private var frameStyle: FrameStyle = .none
    @State private var frameColor: Color = .white
    @State private var frameWidth: CGFloat = 6

    @State private var filmGrainIntensity: Double = 0
    @State private var vignetteIntensity: Double = 0
    @State private var artworkFilter: ArtworkFilter = .original
    @State private var filterStrength: Double = 0.85

    @State private var textLayers: [TextLayer] = []
    @State private var stickerLayers: [StickerLayer] = []
    @State private var imageLayers: [ImageLayer] = []
    @State private var selection: ActiveSelection?

    // MARK: - Undo Stack

    @State private var undoStack: [CanvasSnapshot] = []
    @State private var dragStartOffset: CGSize?
    @State private var dragStartSnapshot: CanvasSnapshot?

    // MARK: - Sheets & Drafts

    @State private var showBackgroundSheet = false
    @State private var showLooksSheet = false
    @State private var showFiltersSheet = false
    @State private var newColor: Color = .purple

    @State private var showEffectsSheet = false

    @State private var showTextEditorSheet = false
    @State private var editingTextID: UUID?
    @State private var draftText = ""
    @State private var draftTextColor: Color = .white
    @State private var draftTextSize: CGFloat = 32
    @State private var draftTextFont: LabelFontStyle = .modernSans
    @State private var draftTextAlignment: TextAlignmentOption = .center
    @State private var draftTextBold = true
    @State private var draftTextItalic = false
    @State private var draftTextSpacing: CGFloat = 0
    @State private var draftTextShadow = true
    @State private var draftTextPill = false
    @State private var draftTextPillColor: Color = .black.opacity(0.45)
    @State private var draftTextScale: CGFloat = 1.0
    @State private var draftTextRotation: Double = 0

    @State private var showStickerSheet = false
    @State private var selectedStickerCategory: StickerCategory = .music
    @State private var draftStickerColor: Color = .white

    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?

    // MARK: - Sticker Catalog

    private static let musicStickers = [
        "music.note", "music.note.list", "headphones", "waveform",
        "guitars.fill", "mic.fill", "speaker.wave.3.fill", "pianokeys",
        "tuningfork", "music.quarternote.3", "radio.fill", "hifispeaker.fill",
    ]

    private static let moodStickers = [
        "sparkles", "flame.fill", "heart.fill", "moon.stars.fill",
        "sun.max.fill", "bolt.fill", "cloud.rain.fill", "snowflake",
        "leaf.fill", "crown.fill", "wand.and.stars", "eye.fill",
    ]

    private static let geometricStickers = [
        "circle.fill", "circle", "triangle.fill", "diamond.fill",
        "hexagon.fill", "seal.fill", "star.fill", "burst.fill",
        "square.grid.2x2.fill", "plus", "asterisk", "rhombus.fill",
    ]

    private static let retroStickers = [
        "opticaldisc.fill", "record.circle", "recordingtape", "tv.fill",
        "camera.aperture", "film.fill", "dial.medium.fill", "arcade.stick.console.fill",
        "antenna.radiowaves.left.and.right", "cassette", "music.mic", "laser.burst",
    ]

    private static let emojiStickers = [
        "🔥", "✨", "🎧", "💿", "🌙", "⚡️", "🖤", "🌊",
        "🌸", "🪩", "🎸", "🎹", "💜", "🍒", "🦋", "🌌",
    ]

    private static let presetPalette: [Color] = [
        .red, .orange, .yellow, .green, .mint, .teal, .cyan, .blue, .indigo, .purple, .pink, .white, .black,
    ]

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: AppSpacing.md) {
                Spacer(minLength: 0)

                canvasPreview
                    .frame(width: 310, height: 310)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                    .onTapGesture {
                        selection = nil
                    }

                selectedLayerControls
                    .frame(minHeight: 74)

                Spacer(minLength: 0)

                toolbarRow
                    .padding(.bottom, AppSpacing.sm)
            }
            .padding(.horizontal, AppSpacing.md)
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Customize Artwork")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(undoStack.isEmpty)
                    .accessibilityLabel("Undo")

                    Button {
                        resetCanvas()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .disabled(!canReset)
                    .accessibilityLabel("Reset")

                    Button("Done") { renderAndSave() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showBackgroundSheet) {
                backgroundSheet
                    .presentationDetents([.medium, .fraction(0.45)])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showLooksSheet) {
                looksSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showFiltersSheet) {
                filtersSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showEffectsSheet) {
                effectsSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showTextEditorSheet) {
                textEditorSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showStickerSheet) {
                stickerSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data) {
                        recordUndoSnapshot()
                        let layer = ImageLayer(image: uiImage)
                        imageLayers.append(layer)
                        selection = .image(layer.id)
                    }
                    photoItem = nil
                }
            }
        }
    }

    // MARK: - Canvas

    private var canvasPreview: some View {
        canvasContent(interactive: true)
    }

    @ViewBuilder
    private func canvasContent(interactive: Bool) -> some View {
        ZStack {
            ZStack {
                backgroundFillView
                backgroundPatternView

                ForEach(imageLayers) { layer in
                    imageLayerView(layer, interactive: interactive)
                }
            }
            .saturation(1 + (artworkFilter.saturation - 1) * filterStrength)
            .contrast(1 + (artworkFilter.contrast - 1) * filterStrength)
            .brightness(artworkFilter.brightness * filterStrength)
            .overlay {
                if let tint = artworkFilter.tintColor {
                    Rectangle()
                        .fill(tint.opacity(0.22 * filterStrength))
                        .blendMode(.multiply)
                        .allowsHitTesting(false)
                }
            }

            ForEach(stickerLayers) { layer in
                stickerLayerView(layer, interactive: interactive)
            }

            ForEach(textLayers) { layer in
                textLayerView(layer, interactive: interactive)
            }

            if vignetteIntensity > 0.005 {
                vignetteOverlay
                    .allowsHitTesting(false)
            }

            if filmGrainIntensity > 0.005 {
                filmGrainOverlay
                    .allowsHitTesting(false)
            }

            frameOverlay
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func imageLayerView(_ layer: ImageLayer, interactive: Bool) -> some View {
        let isSelected = interactive && selection == .image(layer.id)
        Image(uiImage: layer.image)
            .resizable()
            .scaledToFit()
            .frame(width: 240 * layer.scale, height: 240 * layer.scale)
            .blur(radius: layer.blurRadius)
            .opacity(layer.opacity)
            .rotationEffect(.degrees(layer.rotationDegrees))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .rotationEffect(.degrees(layer.rotationDegrees))
                }
            }
            .offset(layer.offset)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        guard interactive else { return }
                        selection = .image(layer.id)
                        if dragStartOffset == nil {
                            dragStartOffset = layer.offset
                            dragStartSnapshot = currentSnapshot()
                        }
                        if let idx = imageLayers.firstIndex(where: { $0.id == layer.id }),
                           let start = dragStartOffset {
                            imageLayers[idx].offset = CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { _ in
                        commitDragUndoIfNeeded()
                    }
            )
            .onTapGesture {
                if interactive { selection = .image(layer.id) }
            }
    }

    @ViewBuilder
    private func stickerLayerView(_ layer: StickerLayer, interactive: Bool) -> some View {
        let isSelected = interactive && selection == .sticker(layer.id)
        Group {
            if layer.isSymbol {
                Image(systemName: layer.content)
                    .font(.system(size: layer.size, weight: .semibold))
                    .foregroundStyle(layer.color)
            } else {
                Text(layer.content)
                    .font(.system(size: layer.size))
            }
        }
        .opacity(layer.opacity)
        .scaleEffect(layer.scale)
        .padding(6)
        .rotationEffect(.degrees(layer.rotationDegrees))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .rotationEffect(.degrees(layer.rotationDegrees))
            }
        }
        .offset(layer.offset)
        .gesture(
            DragGesture()
                .onChanged { value in
                    guard interactive else { return }
                    selection = .sticker(layer.id)
                    if dragStartOffset == nil {
                        dragStartOffset = layer.offset
                        dragStartSnapshot = currentSnapshot()
                    }
                    if let idx = stickerLayers.firstIndex(where: { $0.id == layer.id }),
                       let start = dragStartOffset {
                        stickerLayers[idx].offset = CGSize(
                            width: start.width + value.translation.width,
                            height: start.height + value.translation.height
                        )
                    }
                }
                .onEnded { _ in
                    commitDragUndoIfNeeded()
                }
        )
        .onTapGesture {
            if interactive { selection = .sticker(layer.id) }
        }
    }

    @ViewBuilder
    private func textLayerView(_ layer: TextLayer, interactive: Bool) -> some View {
        let isSelected = interactive && selection == .text(layer.id)
        Text(layer.text)
            .font(layer.fontStyle.font(size: layer.fontSize, isBold: layer.isBold, isItalic: layer.isItalic))
            .kerning(layer.letterSpacing)
            .foregroundStyle(layer.color)
            .multilineTextAlignment(layer.alignment.alignment)
            .shadow(
                color: layer.hasDropShadow ? .black.opacity(0.45) : .clear,
                radius: layer.hasDropShadow ? 5 : 0,
                y: layer.hasDropShadow ? 2 : 0
            )
            .padding(.horizontal, layer.hasPillBadge ? 14 : 8)
            .padding(.vertical, layer.hasPillBadge ? 7 : 4)
            .background {
                if layer.hasPillBadge {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(layer.pillColor)
                        }
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                        }
                }
            }
            .scaleEffect(layer.scale)
            .rotationEffect(.degrees(layer.rotationDegrees))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .scaleEffect(layer.scale)
                        .rotationEffect(.degrees(layer.rotationDegrees))
                }
            }
            .offset(layer.offset)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        guard interactive else { return }
                        selection = .text(layer.id)
                        if dragStartOffset == nil {
                            dragStartOffset = layer.offset
                            dragStartSnapshot = currentSnapshot()
                        }
                        if let idx = textLayers.firstIndex(where: { $0.id == layer.id }),
                           let start = dragStartOffset {
                            textLayers[idx].offset = CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { _ in
                        commitDragUndoIfNeeded()
                    }
            )
            .onTapGesture {
                guard interactive else { return }
                if selection == .text(layer.id) {
                    openTextEditor(for: layer)
                } else {
                    selection = .text(layer.id)
                }
            }
    }

    // MARK: - Background & Pattern Views

    @ViewBuilder
    private var backgroundFillView: some View {
        let palette = backgroundColors.isEmpty ? [Color.purple] : backgroundColors
        switch backgroundStyle {
        case .solid:
            Rectangle().fill(palette[0])
        case .horizontal:
            LinearGradient(
                colors: palette.count == 1 ? [palette[0], palette[0].opacity(0.7)] : palette,
                startPoint: .leading,
                endPoint: .trailing
            )
        case .vertical:
            LinearGradient(
                colors: palette.count == 1 ? [palette[0], palette[0].opacity(0.7)] : palette,
                startPoint: .top,
                endPoint: .bottom
            )
        case .radial:
            RadialGradient(
                colors: palette.count == 1 ? [palette[0], palette[0].opacity(0.6)] : palette,
                center: .center,
                startRadius: 10,
                endRadius: 210
            )
        case .corners:
            let c0 = palette[0]
            let c1 = palette.count > 1 ? palette[1] : c0.opacity(0.8)
            let c2 = palette.count > 2 ? palette[2] : c1
            let c3 = palette.count > 3 ? palette[3] : c0
            MeshGradient(
                width: 2,
                height: 2,
                points: [[0, 0], [1, 0], [0, 1], [1, 1]],
                colors: [c0, c1, c2, c3]
            )
        }
    }

    @ViewBuilder
    private var backgroundPatternView: some View {
        switch backgroundPattern {
        case .none:
            EmptyView()
        case .meshWave:
            Canvas { context, size in
                let waveCount = 7
                for i in 0..<waveCount {
                    let progress = CGFloat(i) / CGFloat(waveCount - 1)
                    let baseY = size.height * (0.18 + progress * 0.68)
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: baseY))
                    for xStep in stride(from: 0, through: size.width, by: 8) {
                        let angle = (xStep / size.width) * .pi * 2.4 + progress * 2.1
                        let y = baseY + sin(angle) * 18
                        path.addLine(to: CGPoint(x: xStep, y: y))
                    }
                    context.stroke(
                        path,
                        with: .color(.white.opacity(patternOpacity)),
                        lineWidth: 1.5
                    )
                }
            }
        case .dots:
            Canvas { context, size in
                let spacing: CGFloat = 18
                let radius: CGFloat = 2.0
                for y in stride(from: spacing * 0.5, through: size.height, by: spacing) {
                    for x in stride(from: spacing * 0.5, through: size.width, by: spacing) {
                        let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(patternOpacity)))
                    }
                }
            }
        case .grid:
            Canvas { context, size in
                let spacing: CGFloat = 24
                var path = Path()
                for x in stride(from: spacing, to: size.width, by: spacing) {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: spacing, to: size.height, by: spacing) {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(path, with: .color(.white.opacity(patternOpacity)), lineWidth: 0.75)
            }
        case .vinylGrooves:
            Canvas { context, size in
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                let maxRadius = min(size.width, size.height) * 0.47
                for r in stride(from: 24.0, through: maxRadius, by: 7.0) {
                    let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    context.stroke(
                        Path(ellipseIn: rect),
                        with: .color(.white.opacity(patternOpacity * 0.85)),
                        lineWidth: 0.8
                    )
                }
            }
        }
    }

    // MARK: - Effects & Frame Overlays

    private var vignetteOverlay: some View {
        RadialGradient(
            colors: [.clear, .clear, .black.opacity(vignetteIntensity * 0.85)],
            center: .center,
            startRadius: 85,
            endRadius: 215
        )
    }

    private var filmGrainOverlay: some View {
        Canvas { context, size in
            // Deterministic LCG PRNG so grain renders consistently in live view & ImageRenderer.
            var seed: UInt64 = 0x5EED_CAFE_1234
            let step: CGFloat = 3
            for y in stride(from: 0, to: size.height, by: step) {
                for x in stride(from: 0, to: size.width, by: step) {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let sample = Double((seed >> 32) & 0xFF) / 255.0
                    if sample > 0.62 {
                        let alpha = (sample - 0.62) * 0.55 * filmGrainIntensity
                        let rect = CGRect(x: x, y: y, width: step, height: step)
                        context.fill(Path(rect), with: .color(.white.opacity(alpha)))
                    } else if sample < 0.25 {
                        let alpha = (0.25 - sample) * 0.55 * filmGrainIntensity
                        let rect = CGRect(x: x, y: y, width: step, height: step)
                        context.fill(Path(rect), with: .color(.black.opacity(alpha)))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var frameOverlay: some View {
        switch frameStyle {
        case .none:
            EmptyView()
        case .cleanBorder:
            RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                .strokeBorder(frameColor, lineWidth: frameWidth)
        case .vinylSleeve:
            ZStack {
                RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                    .strokeBorder(frameColor.opacity(0.9), lineWidth: max(2, frameWidth * 0.7))
                HStack {
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1.5)
                        .padding(.leading, 18)
                    Spacer()
                }
                RoundedRectangle(cornerRadius: AppRadius.xl - 3, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.25), lineWidth: 1)
                    .padding(max(2, frameWidth * 0.7))
            }
        case .parentalAdvisory:
            ZStack(alignment: .bottomTrailing) {
                if frameWidth > 1 {
                    RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                        .strokeBorder(frameColor.opacity(0.65), lineWidth: frameWidth * 0.5)
                }
                VStack(spacing: 1) {
                    Text("OPENTUNE")
                        .font(.system(size: 8.5, weight: .black, design: .default).width(.condensed))
                        .tracking(1.1)
                        .foregroundStyle(.white)
                    Text("CUSTOM EDITION")
                        .font(.system(size: 5.5, weight: .bold, design: .monospaced))
                        .tracking(0.6)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(frameColor, lineWidth: 1.2)
                }
                .padding(14)
            }
        case .polaroid:
            ZStack {
                VStack(spacing: 0) {
                    Spacer()
                    Rectangle()
                        .fill(frameColor)
                        .frame(height: 36 + frameWidth)
                }
                RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                    .strokeBorder(frameColor, lineWidth: max(8, frameWidth + 4))
            }
        case .neonGlow:
            RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                .strokeBorder(frameColor, lineWidth: max(2, frameWidth * 0.7))
                .shadow(color: frameColor.opacity(0.95), radius: 8)
                .shadow(color: frameColor.opacity(0.7), radius: 16)
        }
    }

    // MARK: - Selection Controls

    @ViewBuilder
    private var selectedLayerControls: some View {
        switch selection {
        case .text(let id):
            if let idx = textLayers.firstIndex(where: { $0.id == id }) {
                VStack(spacing: AppSpacing.xs) {
                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            openTextEditor(for: textLayers[idx])
                        } label: {
                            Label("Edit", systemImage: "pencil")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)

                        Button {
                            duplicateTextLayer(at: idx)
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Duplicate label")

                        Spacer()

                        Button(role: .destructive) {
                            recordUndoSnapshot()
                            textLayers.remove(at: idx)
                            selection = nil
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: AppSpacing.md) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $textLayers[idx].scale, in: 0.5...2.2)
                                .tint(AppTheme.accent)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "rotate.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $textLayers[idx].rotationDegrees, in: -180...180)
                                .tint(AppTheme.accent)
                        }
                    }
                }
                .padding(.horizontal, AppSpacing.sm)
            }
        case .sticker(let id):
            if let idx = stickerLayers.firstIndex(where: { $0.id == id }) {
                VStack(spacing: AppSpacing.xs) {
                    HStack(spacing: AppSpacing.sm) {
                        if stickerLayers[idx].isSymbol {
                            ColorPicker("", selection: $stickerLayers[idx].color, supportsOpacity: false)
                                .labelsHidden()
                        }

                        HStack(spacing: 4) {
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $stickerLayers[idx].opacity, in: 0.15...1.0)
                                .tint(AppTheme.accent)
                        }

                        Button {
                            duplicateStickerLayer(at: idx)
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Duplicate sticker")

                        Button(role: .destructive) {
                            recordUndoSnapshot()
                            stickerLayers.remove(at: idx)
                            selection = nil
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: AppSpacing.md) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $stickerLayers[idx].scale, in: 0.4...2.4)
                                .tint(AppTheme.accent)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "rotate.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $stickerLayers[idx].rotationDegrees, in: -180...180)
                                .tint(AppTheme.accent)
                        }
                    }
                }
                .padding(.horizontal, AppSpacing.sm)
            }
        case .image(let id):
            if let idx = imageLayers.firstIndex(where: { $0.id == id }) {
                VStack(spacing: AppSpacing.xs) {
                    HStack(spacing: AppSpacing.sm) {
                        HStack(spacing: 4) {
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $imageLayers[idx].opacity, in: 0.15...1.0)
                                .tint(AppTheme.accent)
                        }

                        HStack(spacing: 4) {
                            Image(systemName: "drop.halffull")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $imageLayers[idx].blurRadius, in: 0...18)
                                .tint(AppTheme.accent)
                        }

                        Button {
                            duplicateImageLayer(at: idx)
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Duplicate image")

                        Button(role: .destructive) {
                            recordUndoSnapshot()
                            imageLayers.remove(at: idx)
                            selection = nil
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: AppSpacing.md) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $imageLayers[idx].scale, in: 0.25...1.8)
                                .tint(AppTheme.accent)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "rotate.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                            Slider(value: $imageLayers[idx].rotationDegrees, in: -180...180)
                                .tint(AppTheme.accent)
                        }
                    }
                }
                .padding(.horizontal, AppSpacing.sm)
            }
        case nil:
            Text("Tap a tool below to customize your cover. Drag layers to position.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Bottom Toolbar

    private var toolbarRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                toolButton(title: "Looks", systemImage: "sparkles.rectangle.stack") {
                    showLooksSheet = true
                }

                toolButton(title: "Labels", systemImage: "textformat") {
                    prepareNewTextDraft()
                    showTextEditorSheet = true
                }

                toolButton(title: "Image", systemImage: "photo.on.rectangle") {
                    showPhotoPicker = true
                }

                toolButton(title: "Stickers", systemImage: "face.smiling") {
                    showStickerSheet = true
                }

                toolButton(title: "Filters", systemImage: "camera.filters") {
                    showFiltersSheet = true
                }

                toolButton(title: "Effects", systemImage: "sparkles") {
                    showEffectsSheet = true
                }

                toolButton(title: "Background", systemImage: "paintpalette") {
                    showBackgroundSheet = true
                }
            }
            .padding(.horizontal, AppSpacing.xs)
        }
    }

    private func toolButton(title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .frame(width: 46, height: 46)
                    .liquidGlass(in: Circle(), interactive: true)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
            }
            .frame(width: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Looks & Filters

    private var looksSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: AppSpacing.sm)], spacing: AppSpacing.sm) {
                    ForEach(ArtworkLook.all) { look in
                        Button {
                            applyLook(look)
                            showLooksSheet = false
                        } label: {
                            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                    .fill(LinearGradient(colors: look.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(height: 86)
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(systemName: look.pattern.systemImage)
                                            .font(.title3.weight(.semibold))
                                            .foregroundStyle(.white.opacity(0.9))
                                            .padding(10)
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                    }
                                Text(look.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                Text("Background, frame and color treatment")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(AppSpacing.xs)
                            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Artwork Looks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showLooksSheet = false }
                }
            }
        }
    }

    private var filtersSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: AppSpacing.xs)], spacing: AppSpacing.xs) {
                        ForEach(ArtworkFilter.allCases) { filter in
                            let selected = artworkFilter == filter
                            Button {
                                recordUndoSnapshot()
                                artworkFilter = filter
                                Haptics.selection()
                            } label: {
                                VStack(spacing: AppSpacing.xs) {
                                    RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous)
                                        .fill(filter.tintColor ?? Color(white: 0.42))
                                        .saturation(filter.saturation)
                                        .contrast(filter.contrast)
                                        .frame(height: 48)
                                        .overlay {
                                            Image(systemName: filter == .monochrome || filter == .noir ? "circle.lefthalf.filled" : "camera.filters")
                                                .font(.title3.weight(.semibold))
                                                .foregroundStyle(.white)
                                        }
                                    Text(filter.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(AppSpacing.xs)
                                .background(
                                    selected ? AppTheme.accent.opacity(0.2) : AppTheme.card,
                                    in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                        .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if artworkFilter != .original {
                        VStack(alignment: .leading, spacing: AppSpacing.xs) {
                            HStack {
                                Text("Filter Strength")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(Int(filterStrength * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Slider(value: $filterStrength, in: 0...1) { editing in
                                if editing { recordUndoSnapshot() }
                            }
                            .tint(AppTheme.accent)
                            Text("Filters change the background and image layers while keeping labels and stickers in their original colors.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Color Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showFiltersSheet = false }
                }
            }
        }
    }

    // MARK: - Background Studio Sheet

    private var backgroundSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Colors")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppSpacing.sm) {
                                ForEach(Array(backgroundColors.enumerated()), id: \.offset) { index, _ in
                                    ZStack(alignment: .topTrailing) {
                                        ColorPicker(
                                            "",
                                            selection: Binding(
                                                get: { backgroundColors.indices.contains(index) ? backgroundColors[index] : .purple },
                                                set: { newValue in
                                                    if backgroundColors.indices.contains(index) {
                                                        backgroundColors[index] = newValue
                                                    }
                                                }
                                            ),
                                            supportsOpacity: false
                                        )
                                        .labelsHidden()
                                        .scaleEffect(1.2)
                                        .frame(width: 42, height: 42)

                                        if backgroundColors.count > 1 {
                                            Button(role: .destructive) {
                                                recordUndoSnapshot()
                                                backgroundColors.remove(at: index)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(AppTheme.destructive, .black.opacity(0.75))
                                            }
                                            .tint(AppTheme.destructive)
                                            .offset(x: 4, y: -4)
                                            .accessibilityLabel("Remove color")
                                        }
                                    }
                                }

                                Menu {
                                    ForEach(Array(Self.presetPalette.enumerated()), id: \.offset) { _, color in
                                        Button {
                                            recordUndoSnapshot()
                                            backgroundColors.append(color)
                                        } label: {
                                            Label("Add Color", systemImage: "circle.fill")
                                                .tint(color)
                                        }
                                    }
                                } label: {
                                    Label("Add Color", systemImage: "plus")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(Color.secondary.opacity(0.18), in: Capsule())
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        HStack(spacing: AppSpacing.sm) {
                            ColorPicker("Custom Color", selection: $newColor, supportsOpacity: false)
                                .font(.subheadline)
                            Button("+ Add Color") {
                                recordUndoSnapshot()
                                backgroundColors.append(newColor)
                                Haptics.selection()
                            }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.bordered)
                        }
                    }

                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Style")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: AppSpacing.xs)], spacing: AppSpacing.xs) {
                            ForEach(BackgroundStyle.allCases) { style in
                                let selected = backgroundStyle == style
                                Button {
                                    recordUndoSnapshot()
                                    backgroundStyle = style
                                    Haptics.selection()
                                } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: style.systemImage)
                                            .font(.body.weight(.semibold))
                                        Text(style.rawValue)
                                            .font(.caption.weight(.medium))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        selected ? AppTheme.accent.opacity(0.22) : Color.secondary.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                            .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Pattern Accent")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppSpacing.xs) {
                                ForEach(BackgroundPattern.allCases) { pattern in
                                    let selected = backgroundPattern == pattern
                                    Button {
                                        recordUndoSnapshot()
                                        backgroundPattern = pattern
                                        Haptics.selection()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: pattern.systemImage)
                                                .font(.caption.weight(.semibold))
                                            Text(pattern.rawValue)
                                                .font(.caption.weight(.medium))
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            selected ? AppTheme.accent.opacity(0.22) : Color.secondary.opacity(0.12),
                                            in: Capsule()
                                        )
                                        .overlay {
                                            Capsule()
                                                .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if backgroundPattern != .none {
                            HStack {
                                Text("Intensity")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                Slider(value: $patternOpacity, in: 0.05...0.55)
                                    .tint(AppTheme.accent)
                            }
                        }
                    }
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Background Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showBackgroundSheet = false }
                }
            }
        }
    }

    // MARK: - Frames & Effects Sheet

    private var effectsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Frame & Border")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: AppSpacing.xs)], spacing: AppSpacing.xs) {
                            ForEach(FrameStyle.allCases) { style in
                                let selected = frameStyle == style
                                Button {
                                    recordUndoSnapshot()
                                    frameStyle = style
                                    Haptics.selection()
                                } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: style.systemImage)
                                            .font(.body.weight(.semibold))
                                        Text(style.rawValue)
                                            .font(.caption2.weight(.medium))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        selected ? AppTheme.accent.opacity(0.22) : Color.secondary.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                                            .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if frameStyle != .none {
                            ColorPicker("Frame Color", selection: $frameColor, supportsOpacity: false)
                                .font(.subheadline)
                                .padding(.top, 4)

                            HStack {
                                Text("Width")
                                    .font(.subheadline)
                                Slider(value: $frameWidth, in: 2...16)
                                    .tint(AppTheme.accent)
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Text("Visual Effects")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)

                        HStack {
                            Label("Film Grain", systemImage: "camera.filters")
                                .font(.subheadline)
                            Slider(value: $filmGrainIntensity, in: 0...1)
                                .tint(AppTheme.accent)
                        }

                        HStack {
                            Label("Vignette", systemImage: "circle.dashed")
                                .font(.subheadline)
                            Slider(value: $vignetteIntensity, in: 0...1)
                                .tint(AppTheme.accent)
                        }
                    }
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Frames & Effects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showEffectsSheet = false }
                }
            }
        }
    }

    // MARK: - Text Editor Sheet

    private var textEditorSheet: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    TextField("Enter label", text: $draftText, axis: .vertical)
                        .font(.headline)
                        .lineLimit(1...4)
                }

                Section("Typography") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: AppSpacing.xs) {
                            ForEach(LabelFontStyle.allCases) { style in
                                let selected = draftTextFont == style
                                Button {
                                    draftTextFont = style
                                } label: {
                                    Text(style.shortName)
                                        .font(style.font(size: 14, isBold: draftTextBold, isItalic: draftTextItalic))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            selected ? AppTheme.accent.opacity(0.22) : Color.secondary.opacity(0.14),
                                            in: Capsule()
                                        )
                                        .overlay {
                                            Capsule().strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5)
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    HStack(spacing: AppSpacing.sm) {
                        Picker("Alignment", selection: $draftTextAlignment) {
                            ForEach(TextAlignmentOption.allCases) { option in
                                Image(systemName: option.systemImage).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)

                        Toggle(isOn: $draftTextBold) {
                            Image(systemName: "bold")
                        }
                        .toggleStyle(.button)

                        Toggle(isOn: $draftTextItalic) {
                            Image(systemName: "italic")
                        }
                        .toggleStyle(.button)
                    }

                    HStack {
                        Text("Letter Spacing")
                        Slider(value: $draftTextSpacing, in: -2...10)
                    }
                }

                Section("Style & Transform") {
                    ColorPicker("Text Color", selection: $draftTextColor, supportsOpacity: false)

                    Toggle("Drop Shadow", isOn: $draftTextShadow)

                    Toggle("Pill Badge", isOn: $draftTextPill)

                    if draftTextPill {
                        ColorPicker("Badge Tint", selection: $draftTextPillColor, supportsOpacity: true)
                    }

                    HStack {
                        Text("Size")
                        Slider(value: $draftTextSize, in: 16...72)
                    }

                    HStack {
                        Text("Scale")
                        Slider(value: $draftTextScale, in: 0.5...2.2)
                    }

                    HStack {
                        Text("Rotation")
                        Slider(value: $draftTextRotation, in: -180...180)
                    }
                }
            }
            .navigationTitle(editingTextID == nil ? "Add Label" : "Edit Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showTextEditorSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editingTextID == nil ? "Add" : "Save") {
                        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else {
                            showTextEditorSheet = false
                            return
                        }
                        recordUndoSnapshot()
                        if let editingTextID, let idx = textLayers.firstIndex(where: { $0.id == editingTextID }) {
                            textLayers[idx].text = trimmed
                            textLayers[idx].color = draftTextColor
                            textLayers[idx].fontSize = draftTextSize
                            textLayers[idx].fontStyle = draftTextFont
                            textLayers[idx].alignment = draftTextAlignment
                            textLayers[idx].isBold = draftTextBold
                            textLayers[idx].isItalic = draftTextItalic
                            textLayers[idx].letterSpacing = draftTextSpacing
                            textLayers[idx].hasDropShadow = draftTextShadow
                            textLayers[idx].hasPillBadge = draftTextPill
                            textLayers[idx].pillColor = draftTextPillColor
                            textLayers[idx].scale = draftTextScale
                            textLayers[idx].rotationDegrees = draftTextRotation
                        } else {
                            let layer = TextLayer(
                                text: trimmed,
                                color: draftTextColor,
                                fontSize: draftTextSize,
                                fontStyle: draftTextFont,
                                alignment: draftTextAlignment,
                                isBold: draftTextBold,
                                isItalic: draftTextItalic,
                                letterSpacing: draftTextSpacing,
                                hasDropShadow: draftTextShadow,
                                hasPillBadge: draftTextPill,
                                pillColor: draftTextPillColor,
                                scale: draftTextScale,
                                rotationDegrees: draftTextRotation,
                                offset: .zero
                            )
                            textLayers.append(layer)
                            selection = .text(layer.id)
                        }
                        showTextEditorSheet = false
                    }
                    .fontWeight(.semibold)
                    .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Sticker Sheet

    private var stickerSheet: some View {
        NavigationStack {
            VStack(spacing: AppSpacing.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(StickerCategory.allCases) { category in
                            let selected = selectedStickerCategory == category
                            Button {
                                selectedStickerCategory = category
                                Haptics.selection()
                            } label: {
                                Text(category.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? AppTheme.accent.opacity(0.22) : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, AppSpacing.md)
                }
                .padding(.top, AppSpacing.xs)

                if selectedStickerCategory != .emojis {
                    ColorPicker("Sticker Tint", selection: $draftStickerColor, supportsOpacity: false)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, AppSpacing.md)
                }

                ScrollView {
                    let items = stickers(for: selectedStickerCategory)
                    let isEmoji = selectedStickerCategory == .emojis
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: 4), spacing: AppSpacing.sm) {
                        ForEach(items, id: \.self) { item in
                            Button {
                                recordUndoSnapshot()
                                let layer = StickerLayer(
                                    content: item,
                                    isSymbol: !isEmoji,
                                    color: isEmoji ? .white : draftStickerColor,
                                    size: isEmoji ? 56 : 54
                                )
                                stickerLayers.append(layer)
                                selection = .sticker(layer.id)
                                showStickerSheet = false
                            } label: {
                                Group {
                                    if isEmoji {
                                        Text(item)
                                            .font(.largeTitle)
                                    } else {
                                        Image(systemName: item)
                                            .font(.title2)
                                            .foregroundStyle(draftStickerColor)
                                    }
                                }
                                .frame(height: 52)
                                .frame(maxWidth: .infinity)
                                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: AppRadius.md))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(AppSpacing.md)
                }
            }
            .navigationTitle("Stickers & Badges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showStickerSheet = false }
                }
            }
        }
    }

    private func stickers(for category: StickerCategory) -> [String] {
        switch category {
        case .music: return Self.musicStickers
        case .moods: return Self.moodStickers
        case .geometric: return Self.geometricStickers
        case .retro: return Self.retroStickers
        case .emojis: return Self.emojiStickers
        }
    }

    // MARK: - Helpers & Undo

    private var canReset: Bool {
        !textLayers.isEmpty
            || !stickerLayers.isEmpty
            || !imageLayers.isEmpty
            || backgroundStyle != .corners
            || backgroundPattern != .none
            || frameStyle != .none
            || filmGrainIntensity > 0
            || vignetteIntensity > 0
            || artworkFilter != .original
            || filterStrength != 0.85
            || backgroundColors != Self.defaultColors
    }

    private func applyLook(_ look: ArtworkLook) {
        recordUndoSnapshot()
        backgroundColors = look.colors
        backgroundStyle = look.style
        backgroundPattern = look.pattern
        patternOpacity = look.patternOpacity
        frameStyle = look.frame
        frameColor = look.frameColor
        filmGrainIntensity = look.grain
        vignetteIntensity = look.vignette
        artworkFilter = look.filter
        filterStrength = 0.85
        Haptics.selection()
    }

    private func currentSnapshot() -> CanvasSnapshot {
        CanvasSnapshot(
            backgroundColors: backgroundColors,
            backgroundStyle: backgroundStyle,
            backgroundPattern: backgroundPattern,
            patternOpacity: patternOpacity,
            frameStyle: frameStyle,
            frameColor: frameColor,
            frameWidth: frameWidth,
            filmGrainIntensity: filmGrainIntensity,
            vignetteIntensity: vignetteIntensity,
            artworkFilter: artworkFilter,
            filterStrength: filterStrength,
            textLayers: textLayers,
            stickerLayers: stickerLayers,
            imageLayers: imageLayers
        )
    }

    private func recordUndoSnapshot() {
        let snapshot = currentSnapshot()
        if undoStack.last != snapshot {
            undoStack.append(snapshot)
            if undoStack.count > 25 {
                undoStack.removeFirst()
            }
        }
    }

    private func commitDragUndoIfNeeded() {
        if let startSnapshot = dragStartSnapshot, startSnapshot != currentSnapshot() {
            if undoStack.last != startSnapshot {
                undoStack.append(startSnapshot)
                if undoStack.count > 25 {
                    undoStack.removeFirst()
                }
            }
        }
        dragStartOffset = nil
        dragStartSnapshot = nil
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        backgroundColors = previous.backgroundColors
        backgroundStyle = previous.backgroundStyle
        backgroundPattern = previous.backgroundPattern
        patternOpacity = previous.patternOpacity
        frameStyle = previous.frameStyle
        frameColor = previous.frameColor
        frameWidth = previous.frameWidth
        filmGrainIntensity = previous.filmGrainIntensity
        vignetteIntensity = previous.vignetteIntensity
        artworkFilter = previous.artworkFilter
        filterStrength = previous.filterStrength
        textLayers = previous.textLayers
        stickerLayers = previous.stickerLayers
        imageLayers = previous.imageLayers
        selection = nil
        Haptics.selection()
    }

    private func resetCanvas() {
        recordUndoSnapshot()
        backgroundColors = Self.defaultColors
        backgroundStyle = .corners
        backgroundPattern = .none
        patternOpacity = 0.22
        frameStyle = .none
        frameColor = .white
        frameWidth = 6
        filmGrainIntensity = 0
        vignetteIntensity = 0
        artworkFilter = .original
        filterStrength = 0.85
        textLayers = []
        stickerLayers = []
        imageLayers = []
        selection = nil
        Haptics.selection()
    }

    private func duplicateTextLayer(at index: Int) {
        recordUndoSnapshot()
        var copy = textLayers[index]
        copy = TextLayer(
            text: copy.text,
            color: copy.color,
            fontSize: copy.fontSize,
            fontStyle: copy.fontStyle,
            alignment: copy.alignment,
            isBold: copy.isBold,
            isItalic: copy.isItalic,
            letterSpacing: copy.letterSpacing,
            hasDropShadow: copy.hasDropShadow,
            hasPillBadge: copy.hasPillBadge,
            pillColor: copy.pillColor,
            scale: copy.scale,
            rotationDegrees: copy.rotationDegrees,
            offset: CGSize(width: copy.offset.width + 18, height: copy.offset.height + 18)
        )
        textLayers.append(copy)
        selection = .text(copy.id)
        Haptics.selection()
    }

    private func duplicateStickerLayer(at index: Int) {
        recordUndoSnapshot()
        let src = stickerLayers[index]
        let copy = StickerLayer(
            content: src.content,
            isSymbol: src.isSymbol,
            color: src.color,
            size: src.size,
            scale: src.scale,
            rotationDegrees: src.rotationDegrees,
            opacity: src.opacity,
            offset: CGSize(width: src.offset.width + 18, height: src.offset.height + 18)
        )
        stickerLayers.append(copy)
        selection = .sticker(copy.id)
        Haptics.selection()
    }

    private func duplicateImageLayer(at index: Int) {
        recordUndoSnapshot()
        let src = imageLayers[index]
        let copy = ImageLayer(
            image: src.image,
            scale: src.scale,
            rotationDegrees: src.rotationDegrees,
            opacity: src.opacity,
            blurRadius: src.blurRadius,
            offset: CGSize(width: src.offset.width + 18, height: src.offset.height + 18)
        )
        imageLayers.append(copy)
        selection = .image(copy.id)
        Haptics.selection()
    }

    private func prepareNewTextDraft() {
        editingTextID = nil
        draftText = ""
        draftTextColor = .white
        draftTextSize = 32
        draftTextFont = .modernSans
        draftTextAlignment = .center
        draftTextBold = true
        draftTextItalic = false
        draftTextSpacing = 0
        draftTextShadow = true
        draftTextPill = false
        draftTextPillColor = .black.opacity(0.45)
        draftTextScale = 1.0
        draftTextRotation = 0
    }

    private func openTextEditor(for layer: TextLayer) {
        editingTextID = layer.id
        draftText = layer.text
        draftTextColor = layer.color
        draftTextSize = layer.fontSize
        draftTextFont = layer.fontStyle
        draftTextAlignment = layer.alignment
        draftTextBold = layer.isBold
        draftTextItalic = layer.isItalic
        draftTextSpacing = layer.letterSpacing
        draftTextShadow = layer.hasDropShadow
        draftTextPill = layer.hasPillBadge
        draftTextPillColor = layer.pillColor
        draftTextScale = layer.scale
        draftTextRotation = layer.rotationDegrees
        showTextEditorSheet = true
    }

    private func renderAndSave() {
        selection = nil
        let renderView = canvasContent(interactive: false)
            .frame(width: 310, height: 310)
            .clipped()
        let renderer = ImageRenderer(content: renderView)
        renderer.scale = 3.0
        if let image = renderer.uiImage {
            onSave(image)
            Haptics.notification(.success)
        }
        dismiss()
    }
}

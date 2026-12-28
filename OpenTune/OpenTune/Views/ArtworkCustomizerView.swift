import FoundationModels
import PhotosUI
import SwiftUI

struct ArtworkCustomizerView: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (UIImage) -> Void

    enum BackgroundStyle: String, CaseIterable, Identifiable, Sendable {
        case horizontal = "Horizontal"
        case vertical = "Vertical"
        case radial = "Radial"
        case corners = "Corners"
        case solid = "Solid"
        case angular = "Angular"
        case diagonal = "Diagonal"
        case spotlight = "Spotlight"
        case angled = "Angle"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .horizontal: return "arrow.left.and.right"
            case .vertical: return "arrow.up.and.down"
            case .radial: return "circle.circle"
            case .corners: return "square.grid.2x2"
            case .solid: return "square.fill"
            case .angular: return "circle.dotted.circle"
            case .diagonal: return "arrow.up.right"
            case .spotlight: return "light.max"
            case .angled: return "angle"
            }
        }
    }

    enum BackgroundPattern: String, CaseIterable, Identifiable, Sendable {
        case none = "None"
        case meshWave = "Mesh Wave"
        case dots = "Dots"
        case grid = "Grid"
        case vinylGrooves = "Vinyl"
        case stripes = "Stripes"
        case halftone = "Halftone"
        case sunburst = "Sunburst"
        case checker = "Checker"
        case ripple = "Ripple"
        case triangles = "Triangles"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .none: return "slash.circle"
            case .meshWave: return "water.waves"
            case .dots: return "circle.grid.3x3.fill"
            case .grid: return "grid"
            case .vinylGrooves: return "opticaldisc"
            case .stripes: return "line.diagonal"
            case .halftone: return "circle.dotted"
            case .sunburst: return "sun.max"
            case .checker: return "checkerboard.rectangle"
            case .ripple: return "dot.radiowaves.forward"
            case .triangles: return "triangle.fill"
            }
        }
    }

    enum FrameStyle: String, CaseIterable, Identifiable, Sendable {
        case none = "None"
        case cleanBorder = "Clean Border"
        case vinylSleeve = "Vinyl Sleeve"
        case parentalAdvisory = "Listenify Badge"
        case polaroid = "Polaroid"
        case neonGlow = "Neon Glow"
        case filmStrip = "Film Strip"
        case doubleBorder = "Double Border"
        case cornerTicks = "Corner Marks"
        case stamp = "Stamp"
        case gradientRing = "Gradient Border"
        case tape = "Tape"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .none: return "rectangle.dashed"
            case .cleanBorder: return "square"
            case .vinylSleeve: return "record.circle"
            case .parentalAdvisory: return "checkmark.seal.fill"
            case .polaroid: return "photo.artframe"
            case .neonGlow: return "sparkles.rectangle.stack"
            case .filmStrip: return "film"
            case .doubleBorder: return "square.on.square"
            case .cornerTicks: return "viewfinder"
            case .stamp: return "seal"
            case .gradientRing: return "circle.lefthalf.striped.horizontal"
            case .tape: return "bandage"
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
        var flipped = false
        var blend: LayerBlend = .normal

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
                && lhs.flipped == rhs.flipped
                && lhs.blend == rhs.blend
        }
    }

    enum ArtworkFilter: String, CaseIterable, Identifiable {
        case original = "Original"
        case vibrant = "Vibrant"
        case soft = "Soft"
        case monochrome = "Monochrome"
        case warm = "Warm"
        case cool = "Cool"
        case noir = "Noir"
        case vintage = "Vintage"
        case faded = "Faded"
        case cinematic = "Cinematic"
        case dreamy = "Dreamy"
        case cyber = "Cyber"

        var id: String { rawValue }

        var saturation: Double {
            switch self {
            case .original: 1
            case .vibrant: 1.42
            case .soft: 0.72
            case .monochrome, .noir: 0
            case .warm: 1.08
            case .cool: 1.05
            case .vintage: 0.78
            case .faded: 0.6
            case .cinematic: 1.1
            case .dreamy: 0.9
            case .cyber: 1.5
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
            case .vintage: 0.92
            case .faded: 0.78
            case .cinematic: 1.22
            case .dreamy: 0.85
            case .cyber: 1.2
            }
        }

        var brightness: Double {
            switch self {
            case .original, .vibrant, .monochrome, .cool: 0
            case .soft: 0.06
            case .warm: 0.02
            case .noir: -0.035
            case .vintage: 0.03
            case .faded: 0.1
            case .cinematic: -0.04
            case .dreamy: 0.08
            case .cyber: -0.02
            }
        }

        var tintColor: Color? {
            switch self {
            case .warm: Color(red: 1, green: 0.78, blue: 0.54)
            case .cool: Color(red: 0.60, green: 0.78, blue: 1)
            case .vintage: Color(red: 0.95, green: 0.82, blue: 0.6)
            case .cinematic: Color(red: 0.55, green: 0.85, blue: 0.9)
            case .dreamy: Color(red: 1, green: 0.8, blue: 0.95)
            case .cyber: Color(red: 0.9, green: 0.45, blue: 1)
            default: nil
            }
        }
    }

    struct ArtworkLook: Identifiable {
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
        var adjust: CanvasAdjust
        var duotoneEnabled: Bool
        var duotoneShadow: Color
        var duotoneHighlight: Color
        var lightLeakIntensity: Double
        var scanlineIntensity: Double
        var backgroundBlur: Double
        var backgroundAngle: Double
        var invertColors: Bool
        var mirrored: Bool
        var glowIntensity: Double
        var paperIntensity: Double
    }

    enum LayerBlend: String, CaseIterable, Identifiable, Sendable {
        case normal = "Normal"
        case multiply = "Multiply"
        case screen = "Screen"
        case overlay = "Overlay"
        case softLight = "Soft Light"
        case difference = "Difference"

        var id: String { rawValue }

        var mode: BlendMode {
            switch self {
            case .normal: return .normal
            case .multiply: return .multiply
            case .screen: return .screen
            case .overlay: return .overlay
            case .softLight: return .softLight
            case .difference: return .difference
            }
        }
    }

    struct CanvasAdjust: Equatable {
        var brightness: Double = 0
        var contrast: Double = 1
        var saturation: Double = 1
        var hue: Double = 0
        var warmth: Double = 0
        var softness: Double = 0

        var isNeutral: Bool { self == CanvasAdjust() }
    }

    private enum ActiveSelection: Equatable {
        case text(UUID)
        case sticker(UUID)
        case image(UUID)
    }

    private static let defaultColors: [Color] = [
        Color(red: 0.36, green: 0.17, blue: 0.45),
        Color(red: 0.78, green: 0.28, blue: 0.38),
        Color(red: 0.95, green: 0.56, blue: 0.32),
    ]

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

    @State private var adjust = CanvasAdjust()
    @State private var duotoneEnabled = false
    @State private var duotoneShadow = Color(red: 0.12, green: 0.05, blue: 0.35)
    @State private var duotoneHighlight = Color(red: 1, green: 0.55, blue: 0.45)
    @State private var lightLeakIntensity: Double = 0
    @State private var scanlineIntensity: Double = 0
    @State private var backgroundAngle: Double = 45
    @State private var invertColors = false
    @State private var mirrored = false
    @State private var glowIntensity: Double = 0
    @State private var paperIntensity: Double = 0
    @State private var backgroundBlur: Double = 0
    @State private var showGuides = false
    @State private var showAdjustSheet = false
    @State private var showDuotoneSheet = false
    @State private var showLayersSheet = false

    // Describe (Apple Foundation Models)
    @State private var showDescribeSheet = false
    @State private var isDescribing = false
    @State private var describeStatus = ""
    @State private var describeBackup: CanvasSnapshot?
    @State private var describeTask: Task<Void, Never>?
    @State private var describeErrorMessage: String?
    @State private var describePushedUndo = false

    @State private var undoStack: [CanvasSnapshot] = []
    @State private var dragStartOffset: CGSize?
    @State private var dragStartSnapshot: CanvasSnapshot?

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

    var body: some View {
        NavigationStack {
            VStack(spacing: AppSpacing.md) {
                Spacer(minLength: 0)

                canvasPreview
                    .frame(width: 310, height: 310)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .overlay {
                        if isDescribing {
                            ArtworkGeneratingOverlay(status: describeStatus) {
                                cancelDescribe()
                            }
                            .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: isDescribing)
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                    .onTapGesture {
                        selection = nil
                    }

                selectedLayerControls
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .padding(.horizontal, AppSpacing.xs)
                    .padding(.vertical, 6)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
                    .frame(minHeight: 74)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppSpacing.md)
            .background(AppTheme.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomToolbar
            }
            .navigationTitle("Customize Artwork")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isDescribing)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(undoStack.isEmpty || isDescribing)
                    .accessibilityLabel("Undo")

                    Button {
                        resetCanvas()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .disabled(!canReset || isDescribing)
                    .accessibilityLabel("Reset")

                    Button("Done") { renderAndSave() }
                        .fontWeight(.semibold)
                        .disabled(isDescribing)
                }
            }
            .sheet(isPresented: $showDescribeSheet) {
                ArtworkDescribeSheet { prompt in
                    beginDescribe(prompt)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
            .sheet(isPresented: $showAdjustSheet) {
                adjustSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showDuotoneSheet) {
                duotoneSheet
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showLayersSheet) {
                layersSheet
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
            .alert("Couldn't Create Artwork", isPresented: Binding(
                get: { describeErrorMessage != nil },
                set: { if !$0 { describeErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(describeErrorMessage ?? "")
            }
            .onDisappear {
                if isDescribing {
                    describeTask?.cancel()
                }
            }
            .interactiveDismissDisabled(isDescribing)
        }
    }

    private var canvasPreview: some View {
        canvasContent(interactive: true)
    }

    @ViewBuilder
    private func canvasContent(interactive: Bool) -> some View {
        ZStack {
            ZStack {
                ZStack {
                    backgroundFillView
                    backgroundPatternView
                }
                .blur(radius: backgroundBlur * 20, opaque: true)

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
            .brightness(adjust.brightness)
            .contrast(adjust.contrast)
            .saturation(adjust.saturation)
            .hueRotation(.degrees(adjust.hue))
            .blur(radius: adjust.softness * 6)
            .overlay {
                if abs(adjust.warmth) > 0.01 {
                    Rectangle()
                        .fill(adjust.warmth > 0 ? Color(red: 1, green: 0.6, blue: 0.2) : Color(red: 0.2, green: 0.5, blue: 1))
                        .opacity(abs(adjust.warmth) * 0.35)
                        .blendMode(.softLight)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .grayscale(duotoneEnabled ? 1 : 0)
            .overlay {
                if duotoneEnabled {
                    ZStack {
                        Rectangle().fill(duotoneHighlight).blendMode(.multiply)
                        Rectangle().fill(duotoneShadow).blendMode(.lighten)
                    }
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

            if lightLeakIntensity > 0.005 {
                lightLeakOverlay
                    .allowsHitTesting(false)
            }

            if glowIntensity > 0.005 {
                RadialGradient(colors: [.white.opacity(0.75), .white.opacity(0)], center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 220)
                    .blendMode(.softLight)
                    .opacity(glowIntensity)
                    .allowsHitTesting(false)
            }

            if paperIntensity > 0.005 {
                Canvas { context, size in
                    var seed: UInt64 = 0xA11CE
                    for _ in 0..<2600 {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let x = CGFloat((seed >> 33) % UInt64(max(1, size.width)))
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let y = CGFloat((seed >> 33) % UInt64(max(1, size.height)))
                        let length = CGFloat((seed >> 20) % 7) + 2
                        var fibre = Path()
                        fibre.move(to: CGPoint(x: x, y: y))
                        fibre.addLine(to: CGPoint(x: x + length, y: y + length * 0.3))
                        context.stroke(fibre, with: .color(.black.opacity(0.08 * paperIntensity)), lineWidth: 0.6)
                    }
                }
                .background {
                    Rectangle()
                        .fill(Color(red: 0.96, green: 0.93, blue: 0.86).opacity(0.18 * paperIntensity))
                        .blendMode(BlendMode.multiply)
                }
                .allowsHitTesting(false)
            }

            if scanlineIntensity > 0.005 {
                Canvas { context, size in
                    var path = Path()
                    for y in stride(from: 0, to: size.height, by: 3) {
                        path.addRect(CGRect(x: 0, y: y, width: size.width, height: 1.2))
                    }
                    context.fill(path, with: .color(.black.opacity(scanlineIntensity * 0.55)))
                }
                .allowsHitTesting(false)
            }

            frameOverlay
                .allowsHitTesting(false)

            if invertColors {
                Rectangle()
                    .fill(Color.white)
                    .blendMode(.difference)
                    .allowsHitTesting(false)
            }

            if interactive && showGuides {
                guidesOverlay
                    .allowsHitTesting(false)
            }
        }
    }

    private var lightLeakOverlay: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 1, green: 0.55, blue: 0.2), .clear], center: .topLeading, startRadius: 0, endRadius: 240)
            RadialGradient(colors: [Color(red: 1, green: 0.25, blue: 0.5), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 200)
            LinearGradient(colors: [.clear, Color(red: 1, green: 0.85, blue: 0.5).opacity(0.6), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .blendMode(.screen)
        .opacity(lightLeakIntensity)
    }

    private var guidesOverlay: some View {
        Canvas { context, size in
            var path = Path()
            for fraction in [1.0 / 3, 2.0 / 3] {
                path.move(to: CGPoint(x: size.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                path.move(to: CGPoint(x: 0, y: size.height * fraction))
                path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
            }
            context.stroke(path, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
            var center = Path()
            center.move(to: CGPoint(x: size.width / 2 - 8, y: size.height / 2))
            center.addLine(to: CGPoint(x: size.width / 2 + 8, y: size.height / 2))
            center.move(to: CGPoint(x: size.width / 2, y: size.height / 2 - 8))
            center.addLine(to: CGPoint(x: size.width / 2, y: size.height / 2 + 8))
            context.stroke(center, with: .color(.white.opacity(0.7)), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func imageLayerView(_ layer: ImageLayer, interactive: Bool) -> some View {
        let isSelected = interactive && selection == .image(layer.id)
        Image(uiImage: layer.image)
            .resizable()
            .scaleEffect(x: layer.flipped ? -1 : 1, y: 1)
            .blendMode(layer.blend.mode)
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
        case .angular:
            AngularGradient(colors: palette.count == 1 ? [palette[0], palette[0].opacity(0.6), palette[0]] : palette + [palette[0]], center: .center)
        case .diagonal:
            LinearGradient(
                colors: palette.count == 1 ? [palette[0], palette[0].opacity(0.6)] : palette,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .angled:
            let radians = backgroundAngle * .pi / 180
            let dx = cos(radians) * 0.5
            let dy = sin(radians) * 0.5
            LinearGradient(
                colors: palette.count == 1 ? [palette[0], palette[0].opacity(0.6)] : palette,
                startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
            )
        case .spotlight:
            ZStack {
                Rectangle().fill(palette.last ?? .black)
                EllipticalGradient(colors: [palette[0], (palette.last ?? .black).opacity(0)], center: UnitPoint(x: 0.5, y: 0.3), startRadiusFraction: 0, endRadiusFraction: 0.75)
            }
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
        case .stripes:
            Canvas { context, size in
                var path = Path()
                let spacing: CGFloat = 16
                var x: CGFloat = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += spacing
                }
                context.stroke(path, with: .color(.white.opacity(patternOpacity)), lineWidth: 5)
            }
        case .halftone:
            Canvas { context, size in
                let spacing: CGFloat = 12
                for y in stride(from: spacing * 0.5, through: size.height, by: spacing) {
                    for x in stride(from: spacing * 0.5, through: size.width, by: spacing) {
                        let radius = 0.6 + 4.2 * (x + y) / (size.width + size.height)
                        let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(patternOpacity)))
                    }
                }
            }
        case .sunburst:
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = max(size.width, size.height)
                let rays = 24
                for index in stride(from: 0, to: rays, by: 2) {
                    let a0 = Double(index) / Double(rays) * 2 * .pi
                    let a1 = Double(index + 1) / Double(rays) * 2 * .pi
                    var path = Path()
                    path.move(to: center)
                    path.addLine(to: CGPoint(x: center.x + cos(a0) * radius, y: center.y + sin(a0) * radius))
                    path.addLine(to: CGPoint(x: center.x + cos(a1) * radius, y: center.y + sin(a1) * radius))
                    path.closeSubpath()
                    context.fill(path, with: .color(.white.opacity(patternOpacity * 0.6)))
                }
            }
        case .ripple:
            Canvas { context, size in
                let center = CGPoint(x: size.width * 0.2, y: size.height * 0.85)
                for r in stride(from: 20.0, through: max(size.width, size.height) * 1.3, by: 18.0) {
                    let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(patternOpacity * 0.8)), lineWidth: 1.4)
                }
            }
        case .triangles:
            Canvas { context, size in
                let side: CGFloat = 34
                let height = side * 0.866
                var row = 0
                var y: CGFloat = 0
                while y < size.height + height {
                    var x: CGFloat = row % 2 == 0 ? 0 : -side / 2
                    var column = 0
                    while x < size.width + side {
                        if (row + column) % 3 == 0 {
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: y + height))
                            path.addLine(to: CGPoint(x: x + side / 2, y: y))
                            path.addLine(to: CGPoint(x: x + side, y: y + height))
                            path.closeSubpath()
                            context.fill(path, with: .color(.white.opacity(patternOpacity * 0.6)))
                        }
                        x += side
                        column += 1
                    }
                    y += height
                    row += 1
                }
            }
        case .checker:
            Canvas { context, size in
                let cell: CGFloat = 26
                for row in 0..<Int(size.height / cell + 1) {
                    for column in 0..<Int(size.width / cell + 1) where (row + column) % 2 == 0 {
                        context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)),
                                     with: .color(.white.opacity(patternOpacity * 0.7)))
                    }
                }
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
                    Text("LISTENIFY")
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
        case .filmStrip:
            GeometryReader { geometry in
                let band = 14 + frameWidth
                let holes = Int(geometry.size.width / 22)
                VStack(spacing: 0) {
                    filmBand(holes: holes, height: band)
                    Spacer()
                    filmBand(holes: holes, height: band)
                }
            }
        case .doubleBorder:
            ZStack {
                RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                    .strokeBorder(frameColor, lineWidth: max(2, frameWidth * 0.6))
                RoundedRectangle(cornerRadius: AppRadius.xl - 6, style: .continuous)
                    .strokeBorder(frameColor.opacity(0.75), lineWidth: 1.2)
                    .padding(frameWidth + 6)
            }
        case .cornerTicks:
            Canvas { context, size in
                let inset: CGFloat = 16
                let length: CGFloat = 26
                var path = Path()
                for (x, dx) in [(inset, 1.0), (size.width - inset, -1.0)] {
                    for (y, dy) in [(inset, 1.0), (size.height - inset, -1.0)] {
                        path.move(to: CGPoint(x: x + dx * length, y: y))
                        path.addLine(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x, y: y + dy * length))
                    }
                }
                context.stroke(path, with: .color(frameColor), style: StrokeStyle(lineWidth: max(1.5, frameWidth * 0.4), lineCap: .round))
            }
        case .stamp:
            Canvas { context, size in
                let radius = max(4, frameWidth)
                var holes = Path()
                let step = radius * 2.6
                for x in stride(from: step / 2, to: size.width, by: step) {
                    holes.addEllipse(in: CGRect(x: x - radius, y: -radius, width: radius * 2, height: radius * 2))
                    holes.addEllipse(in: CGRect(x: x - radius, y: size.height - radius, width: radius * 2, height: radius * 2))
                }
                for y in stride(from: step / 2, to: size.height, by: step) {
                    holes.addEllipse(in: CGRect(x: -radius, y: y - radius, width: radius * 2, height: radius * 2))
                    holes.addEllipse(in: CGRect(x: size.width - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
                context.fill(holes, with: .color(frameColor))
                let inner = CGRect(x: radius * 2.2, y: radius * 2.2, width: size.width - radius * 4.4, height: size.height - radius * 4.4)
                context.stroke(Path(inner), with: .color(frameColor.opacity(0.8)), lineWidth: 1.2)
            }
        case .gradientRing:
            RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                .strokeBorder(
                    AngularGradient(colors: [frameColor, .pink, .orange, .yellow, .mint, .cyan, frameColor], center: .center),
                    lineWidth: max(3, frameWidth)
                )
        case .tape:
            ZStack {
                tapeStrip.rotationEffect(.degrees(-38)).position(x: 34, y: 24)
                tapeStrip.rotationEffect(.degrees(38)).position(x: 276, y: 24)
                tapeStrip.rotationEffect(.degrees(38)).position(x: 34, y: 286)
                tapeStrip.rotationEffect(.degrees(-38)).position(x: 276, y: 286)
            }
        }
    }

    private var tapeStrip: some View {
        Rectangle()
            .fill(frameColor.opacity(0.55))
            .overlay(Rectangle().fill(.white.opacity(0.18)).frame(height: 2), alignment: .top)
            .frame(width: 86, height: 24 + frameWidth)
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
    }

    private func filmBand(holes: Int, height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.88))
            HStack(spacing: 0) {
                ForEach(0..<max(holes, 1), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(frameColor.opacity(0.9))
                        .frame(width: 9, height: height * 0.42)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(height: height)
    }

    @ViewBuilder
    private var selectedLayerControls: some View {
        switch selection {
        case .text(let id):
            if let idx = textLayers.firstIndex(where: { $0.id == id }) {
                textLayerControls(at: idx)
            }
        case .sticker(let id):
            if let idx = stickerLayers.firstIndex(where: { $0.id == id }) {
                stickerLayerControls(at: idx)
            }
        case .image(let id):
            if let idx = imageLayers.firstIndex(where: { $0.id == id }) {
                imageLayerControls(at: idx)
            }
        case nil:
            Text("Tap a tool below to customize your cover. Drag layers to position.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
        }
    }

    private func textLayerControls(at idx: Int) -> some View {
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
                .accessibilityLabel("Delete label")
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

    private func stickerLayerControls(at idx: Int) -> some View {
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
                .accessibilityLabel("Delete sticker")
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

    private func imageLayerControls(at idx: Int) -> some View {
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

                Menu {
                    Picker("Blend", selection: Binding(get: { imageLayers[idx].blend }, set: { recordUndoSnapshot(); imageLayers[idx].blend = $0 })) {
                        ForEach(LayerBlend.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: "square.2.layers.3d.top.filled")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Blend mode")

                Button {
                    recordUndoSnapshot()
                    imageLayers[idx].flipped.toggle()
                } label: {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Flip image")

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
                .accessibilityLabel("Delete image")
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

    private var bottomToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                if FeatureFlags.isEnabled(FeatureFlags.artworkDescribe) {
                    describeButton
                }

                toolButton(title: "Looks", systemImage: "sparkles.rectangle.stack") {
                    showLooksSheet = true
                }

                toolButton(title: "Labels", systemImage: "textformat") {
                    prepareNewTextDraft()
                    showTextEditorSheet = true
                }

                Menu {
                    ForEach(CoverTemplate.allCases) { template in
                        Button(template.rawValue) { applyTemplate(template) }
                    }
                } label: {
                    toolPillLabel("Templates", systemImage: "rectangle.3.group")
                }
                .buttonStyle(.plain)

                Menu {
                    ForEach(QuickTitle.all) { preset in
                        Button(preset.name) { addQuickTitle(preset) }
                    }
                } label: {
                    toolPillLabel("Titles", systemImage: "textformat.size")
                }
                .buttonStyle(.plain)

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

                toolButton(title: "Adjust", systemImage: "slider.horizontal.3") {
                    showAdjustSheet = true
                }

                toolButton(title: "Duotone", systemImage: "circle.lefthalf.striped.horizontal") {
                    showDuotoneSheet = true
                }

                toolButton(title: "Layers", systemImage: "square.3.layers.3d") {
                    showLayersSheet = true
                }

                toolButton(title: "Shuffle", systemImage: "dice") {
                    shuffleLook()
                }

                toolButton(title: showGuides ? "Hide Guides" : "Guides", systemImage: "grid") {
                    showGuides.toggle()
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, AppSpacing.xs)
        }
        .background {
            LinearGradient(
                colors: [AppTheme.background.opacity(0), AppTheme.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .disabled(isDescribing)
        .opacity(isDescribing ? 0.4 : 1)
        .animation(.easeInOut(duration: 0.2), value: isDescribing)
    }

    private var describeButton: some View {
        Button {
            Haptics.selection()
            showDescribeSheet = true
        } label: {
            HStack(spacing: 6) {
                AppleIntelligenceGlyph(size: 15)
                Text("Describe")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .liquidGlass(in: Capsule(), tint: AppTheme.accent.opacity(0.24), interactive: true)
            .overlay {
                Capsule()
                    .strokeBorder(AppTheme.intelligenceGradient, lineWidth: 1.2)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Describe artwork")
        .accessibilityHint("Use Apple Intelligence to design artwork from a short description")
        .accessibilityIdentifier("artwork-describe")
    }

    private func toolPillLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(AppTheme.primaryText)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .liquidGlass(in: Capsule(), interactive: true)
    }

    private func toolButton(title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            toolPillLabel(title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }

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

    private var backgroundSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Color Harmonies")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppSpacing.xs) {
                                ForEach(ColorHarmony.allCases) { harmony in
                                    Button {
                                        recordUndoSnapshot()
                                        backgroundColors = harmony.colors(from: backgroundColors.first ?? .purple)
                                        Haptics.selection()
                                    } label: {
                                        VStack(spacing: 4) {
                                            HStack(spacing: 0) {
                                                ForEach(Array(harmony.colors(from: backgroundColors.first ?? .purple).enumerated()), id: \.offset) { _, color in
                                                    Rectangle().fill(color)
                                                }
                                            }
                                            .frame(width: 72, height: 30)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            Text(harmony.rawValue)
                                                .font(.caption2.weight(.medium))
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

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

                                        if backgroundColors.count > 1, backgroundColors.indices.contains(index) {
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

                        if !imageLayers.isEmpty {
                            Button {
                                paletteFromPhoto()
                            } label: {
                                Label("Use Photo Colors", systemImage: "eyedropper.halffull")
                                    .font(.subheadline.weight(.semibold))
                            }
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

                        if backgroundStyle == .angled {
                            HStack {
                                Label("Angle", systemImage: "angle")
                                    .font(.subheadline)
                                Slider(value: $backgroundAngle, in: 0...360, step: 5) { editing in
                                    if editing { recordUndoSnapshot() }
                                }
                                .tint(AppTheme.accent)
                                Text("\(Int(backgroundAngle))°")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(AppTheme.subtle)
                                    .frame(width: 40, alignment: .trailing)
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

                        HStack {
                            Label("Glow", systemImage: "sun.max.circle")
                                .font(.subheadline)
                            Slider(value: $glowIntensity, in: 0...1)
                                .tint(AppTheme.accent)
                        }

                        HStack {
                            Label("Paper Texture", systemImage: "doc.plaintext")
                                .font(.subheadline)
                            Slider(value: $paperIntensity, in: 0...1)
                                .tint(AppTheme.accent)
                        }

                        Toggle(isOn: Binding(get: { invertColors }, set: { recordUndoSnapshot(); invertColors = $0 })) {
                            Label("Invert Colors", systemImage: "circle.righthalf.filled.inverse")
                                .font(.subheadline)
                        }
                        .tint(AppTheme.accent)

                        Toggle(isOn: Binding(get: { mirrored }, set: { recordUndoSnapshot(); mirrored = $0 })) {
                            Label("Mirror Background", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                                .font(.subheadline)
                        }
                        .tint(AppTheme.accent)

                        HStack {
                            Label("Scanlines", systemImage: "line.3.horizontal")
                                .font(.subheadline)
                            Slider(value: $scanlineIntensity, in: 0...1)
                                .tint(AppTheme.accent)
                        }

                        HStack {
                            Label("Background Blur", systemImage: "camera.aperture")
                                .font(.subheadline)
                            Slider(value: $backgroundBlur, in: 0...1)
                                .tint(AppTheme.accent)
                        }

                        HStack {
                            Label("Light Leak", systemImage: "sun.haze")
                                .font(.subheadline)
                            Slider(value: $lightLeakIntensity, in: 0...0.9)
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
            || !adjust.isNeutral
            || duotoneEnabled
            || lightLeakIntensity > 0
            || scanlineIntensity > 0
            || backgroundBlur > 0
            || invertColors
            || mirrored
            || glowIntensity > 0
            || paperIntensity > 0
    }

    private func applyLook(_ look: ArtworkLook, recordUndo: Bool = true, haptics: Bool = true) {
        if recordUndo { recordUndoSnapshot() }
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
        if haptics { Haptics.selection() }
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
            imageLayers: imageLayers,
            adjust: adjust,
            duotoneEnabled: duotoneEnabled,
            duotoneShadow: duotoneShadow,
            duotoneHighlight: duotoneHighlight,
            lightLeakIntensity: lightLeakIntensity,
            scanlineIntensity: scanlineIntensity,
            backgroundBlur: backgroundBlur,
            backgroundAngle: backgroundAngle,
            invertColors: invertColors,
            mirrored: mirrored,
            glowIntensity: glowIntensity,
            paperIntensity: paperIntensity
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
        restoreSnapshot(previous)
        Haptics.selection()
    }

    private func restoreSnapshot(_ snapshot: CanvasSnapshot) {
        backgroundColors = snapshot.backgroundColors
        backgroundStyle = snapshot.backgroundStyle
        backgroundPattern = snapshot.backgroundPattern
        patternOpacity = snapshot.patternOpacity
        frameStyle = snapshot.frameStyle
        frameColor = snapshot.frameColor
        frameWidth = snapshot.frameWidth
        filmGrainIntensity = snapshot.filmGrainIntensity
        vignetteIntensity = snapshot.vignetteIntensity
        artworkFilter = snapshot.artworkFilter
        filterStrength = snapshot.filterStrength
        textLayers = snapshot.textLayers
        stickerLayers = snapshot.stickerLayers
        imageLayers = snapshot.imageLayers
        adjust = snapshot.adjust
        duotoneEnabled = snapshot.duotoneEnabled
        duotoneShadow = snapshot.duotoneShadow
        duotoneHighlight = snapshot.duotoneHighlight
        lightLeakIntensity = snapshot.lightLeakIntensity
        scanlineIntensity = snapshot.scanlineIntensity
        backgroundBlur = snapshot.backgroundBlur
        backgroundAngle = snapshot.backgroundAngle
        invertColors = snapshot.invertColors
        mirrored = snapshot.mirrored
        glowIntensity = snapshot.glowIntensity
        paperIntensity = snapshot.paperIntensity
        selection = nil
    }

    private func resetCanvas() {
        recordUndoSnapshot()
        resetCanvasValues()
        Haptics.selection()
    }

    private func resetCanvasValues() {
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
        adjust = CanvasAdjust()
        duotoneEnabled = false
        lightLeakIntensity = 0
        scanlineIntensity = 0
        backgroundBlur = 0
        backgroundAngle = 45
        invertColors = false
        mirrored = false
        glowIntensity = 0
        paperIntensity = 0
        selection = nil
    }

    enum ColorHarmony: String, CaseIterable, Identifiable {
        case complementary = "Complementary"
        case analogous = "Analogous"
        case triadic = "Triadic"
        case split = "Split"
        case monochrome = "Monochrome"
        case pastel = "Pastel"

        var id: String { rawValue }

        func colors(from base: Color) -> [Color] {
            var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(base).getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
            func color(_ dh: CGFloat, _ s: CGFloat? = nil, _ v: CGFloat? = nil) -> Color {
                Color(hue: Double((h + dh).truncatingRemainder(dividingBy: 1) + ((h + dh) < 0 ? 1 : 0)), saturation: Double(s ?? sat), brightness: Double(v ?? max(0.35, b)))
            }
            switch self {
            case .complementary: return [color(0), color(0.5)]
            case .analogous: return [color(-0.08), color(0), color(0.08)]
            case .triadic: return [color(0), color(1.0 / 3), color(2.0 / 3)]
            case .split: return [color(0), color(0.42), color(0.58)]
            case .monochrome: return [color(0, sat, 0.25), color(0, sat * 0.8, 0.55), color(0, sat * 0.5, 0.9)]
            case .pastel: return [color(0, 0.3, 0.95), color(0.12, 0.28, 0.95), color(0.24, 0.3, 0.92)]
            }
        }
    }

    private struct QuickTitle: Identifiable {
        let name: String
        let size: CGFloat
        let font: LabelFontStyle
        let spacing: CGFloat
        let pill: Bool
        let italic: Bool
        var id: String { name }

        static let all: [QuickTitle] = [
            QuickTitle(name: "Headline", size: 44, font: .boldCondensed, spacing: -1, pill: false, italic: false),
            QuickTitle(name: "Minimal", size: 22, font: .modernSans, spacing: 6, pill: false, italic: false),
            QuickTitle(name: "Editorial", size: 34, font: .editorialSerif, spacing: 0, pill: false, italic: true),
            QuickTitle(name: "Badge", size: 20, font: .rounded, spacing: 1, pill: true, italic: false),
            QuickTitle(name: "Mono Tag", size: 16, font: .monospace, spacing: 3, pill: true, italic: false),
        ]
    }

    private func addQuickTitle(_ preset: QuickTitle) {
        recordUndoSnapshot()
        let layer = TextLayer(
            text: preset.name == "Minimal" ? "MY PLAYLIST" : "My Playlist",
            color: .white,
            fontSize: preset.size,
            fontStyle: preset.font,
            isBold: preset.font != .modernSans,
            isItalic: preset.italic,
            letterSpacing: preset.spacing,
            hasDropShadow: !preset.pill,
            hasPillBadge: preset.pill
        )
        textLayers.append(layer)
        selection = .text(layer.id)
        Haptics.selection()
    }

    enum CoverTemplate: String, CaseIterable, Identifiable {
        case bigTitle = "Big Title"
        case poster = "Concert Poster"
        case minimalStripe = "Minimal Stripe"
        case mixtape = "Mixtape"
        case neonSign = "Neon Sign"
        case editorial = "Editorial"

        var id: String { rawValue }
    }

    private func applyTemplate(_ template: CoverTemplate, recordUndo: Bool = true, haptics: Bool = true) {
        if recordUndo { recordUndoSnapshot() }
        textLayers.removeAll()
        stickerLayers.removeAll()
        switch template {
        case .bigTitle:
            backgroundColors = [Color(red: 0.08, green: 0.06, blue: 0.2), Color(red: 0.45, green: 0.2, blue: 0.95)]
            backgroundStyle = .angled
            backgroundAngle = 120
            backgroundPattern = .none
            frameStyle = .none
            textLayers = [TextLayer(text: "MY PLAYLIST", fontSize: 46, fontStyle: .boldCondensed, letterSpacing: -1, offset: CGSize(width: 0, height: 80))]
        case .poster:
            backgroundColors = [Color(red: 0.95, green: 0.88, blue: 0.75), Color(red: 0.85, green: 0.35, blue: 0.2)]
            backgroundStyle = .vertical
            backgroundPattern = .sunburst
            patternOpacity = 0.22
            frameStyle = .doubleBorder
            frameColor = Color(red: 0.2, green: 0.1, blue: 0.05)
            paperIntensity = 0.6
            textLayers = [
                TextLayer(text: "LIVE TONIGHT", color: Color(red: 0.2, green: 0.1, blue: 0.05), fontSize: 18, fontStyle: .monospace, letterSpacing: 4, hasDropShadow: false, offset: CGSize(width: 0, height: -110)),
                TextLayer(text: "My Playlist", color: Color(red: 0.2, green: 0.1, blue: 0.05), fontSize: 40, fontStyle: .editorialSerif, isItalic: true, hasDropShadow: false, offset: CGSize(width: 0, height: 96)),
            ]
        case .minimalStripe:
            backgroundColors = [Color(white: 0.96)]
            backgroundStyle = .solid
            backgroundPattern = .stripes
            patternOpacity = 0.12
            frameStyle = .none
            textLayers = [TextLayer(text: "my playlist", color: Color(white: 0.12), fontSize: 22, fontStyle: .modernSans, isBold: false, letterSpacing: 6, hasDropShadow: false)]
        case .mixtape:
            backgroundColors = [Color(red: 0.98, green: 0.78, blue: 0.3), Color(red: 0.95, green: 0.45, blue: 0.3)]
            backgroundStyle = .horizontal
            backgroundPattern = .grid
            patternOpacity = 0.16
            frameStyle = .tape
            frameColor = Color(red: 1, green: 0.97, blue: 0.85)
            textLayers = [TextLayer(text: "Side A", color: Color(red: 0.15, green: 0.1, blue: 0.08), fontSize: 30, fontStyle: .rounded, hasDropShadow: false, hasPillBadge: true, pillColor: .white.opacity(0.7))]
        case .neonSign:
            backgroundColors = [Color(red: 0.03, green: 0.02, blue: 0.08), Color(red: 0.1, green: 0.04, blue: 0.2)]
            backgroundStyle = .spotlight
            backgroundPattern = .none
            frameStyle = .neonGlow
            frameColor = Color(red: 1, green: 0.3, blue: 0.85)
            glowIntensity = 0.5
            textLayers = [TextLayer(text: "late night", color: Color(red: 1, green: 0.55, blue: 0.95), fontSize: 38, fontStyle: .rounded, isItalic: true)]
        case .editorial:
            backgroundColors = [Color(red: 0.12, green: 0.12, blue: 0.13)]
            backgroundStyle = .solid
            backgroundPattern = .none
            frameStyle = .cornerTicks
            frameColor = .white
            textLayers = [
                TextLayer(text: "VOL. 01", fontSize: 14, fontStyle: .monospace, letterSpacing: 3, hasDropShadow: false, offset: CGSize(width: -90, height: -120)),
                TextLayer(text: "My Playlist", fontSize: 36, fontStyle: .editorialSerif, hasDropShadow: false, offset: CGSize(width: 0, height: 100)),
            ]
        }
        selection = nil
        if haptics { Haptics.selection() }
    }

    private func shuffleLook(recordUndo: Bool = true, haptics: Bool = true) {
        if recordUndo { recordUndoSnapshot() }
        let hue = Double.random(in: 0...1)
        backgroundColors = (0..<3).map { index in
            Color(hue: (hue + Double(index) * Double.random(in: 0.08...0.22)).truncatingRemainder(dividingBy: 1),
                  saturation: Double.random(in: 0.55...0.9), brightness: Double.random(in: 0.35...0.95))
        }
        backgroundStyle = BackgroundStyle.allCases.randomElement() ?? .corners
        backgroundPattern = Bool.random() ? .none : (BackgroundPattern.allCases.randomElement() ?? .none)
        patternOpacity = Double.random(in: 0.12...0.28)
        vignetteIntensity = Double.random(in: 0...0.35)
        filmGrainIntensity = Bool.random() ? Double.random(in: 0.05...0.25) : 0
        if haptics { Haptics.impact(.light) }
    }

    private func paletteFromPhoto() {
        guard let image = imageLayers.last?.image ?? imageLayers.first?.image, let cg = image.cgImage else { return }
        recordUndoSnapshot()
        let width = cg.width
        let colors: [Color] = (0..<3).compactMap { band in
            let rect = CGRect(x: width * band / 3, y: 0, width: max(1, width / 3), height: cg.height)
            guard let slice = cg.cropping(to: rect),
                  let tint = ArtworkColorExtractor.blendedTint([UIImage(cgImage: slice)]) else { return nil }
            return Color(uiColor: tint)
        }
        if !colors.isEmpty { backgroundColors = colors }
        Haptics.selection()
    }

    private func adjustRow(_ title: LocalizedStringKey, systemImage: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
                .font(.subheadline)
                .frame(width: 130, alignment: .leading)
            Slider(value: value, in: range) { editing in
                if editing { recordUndoSnapshot() }
            }
            .tint(AppTheme.accent)
        }
    }

    private var adjustSheet: some View {
        NavigationStack {
            Form {
                Section {
                    adjustRow("Brightness", systemImage: "sun.max", value: $adjust.brightness, range: -0.4...0.4)
                    adjustRow("Contrast", systemImage: "circle.righthalf.filled", value: $adjust.contrast, range: 0.5...1.6)
                    adjustRow("Saturation", systemImage: "drop", value: $adjust.saturation, range: 0...2)
                    adjustRow("Hue", systemImage: "paintbrush", value: $adjust.hue, range: -180...180)
                    adjustRow("Warmth", systemImage: "thermometer.medium", value: $adjust.warmth, range: -1...1)
                    adjustRow("Softness", systemImage: "aqi.medium", value: $adjust.softness, range: 0...1)
                }
                Section {
                    Button("Reset Adjustments") {
                        recordUndoSnapshot()
                        adjust = CanvasAdjust()
                    }
                    .disabled(adjust.isNeutral)
                }
            }
            .navigationTitle("Adjust")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showAdjustSheet = false }
                }
            }
        }
    }

    private static let duotonePairs: [(Color, Color)] = [
        (Color(red: 0.12, green: 0.05, blue: 0.35), Color(red: 1, green: 0.55, blue: 0.45)),
        (Color(red: 0.0, green: 0.15, blue: 0.3), Color(red: 0.3, green: 1, blue: 0.8)),
        (Color(red: 0.25, green: 0.0, blue: 0.2), Color(red: 1, green: 0.85, blue: 0.3)),
        (Color(red: 0.05, green: 0.05, blue: 0.05), Color(red: 1, green: 0.2, blue: 0.3)),
        (Color(red: 0.1, green: 0.2, blue: 0.1), Color(red: 0.85, green: 1, blue: 0.6)),
        (Color(red: 0.2, green: 0.1, blue: 0.4), Color(red: 0.6, green: 0.85, blue: 1)),
    ]

    private var duotoneSheet: some View {
        NavigationStack {
            Form {
                Toggle("Duotone", isOn: Binding(get: { duotoneEnabled }, set: { recordUndoSnapshot(); duotoneEnabled = $0 }))
                if duotoneEnabled {
                    Section("Presets") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 10)], spacing: 10) {
                            ForEach(Array(Self.duotonePairs.enumerated()), id: \.offset) { _, pair in
                                Button {
                                    recordUndoSnapshot()
                                    duotoneShadow = pair.0
                                    duotoneHighlight = pair.1
                                    Haptics.selection()
                                } label: {
                                    LinearGradient(colors: [pair.0, pair.1], startPoint: .bottomLeading, endPoint: .topTrailing)
                                        .frame(width: 52, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    Section("Colors") {
                        ColorPicker("Shadows", selection: $duotoneShadow, supportsOpacity: false)
                        ColorPicker("Highlights", selection: $duotoneHighlight, supportsOpacity: false)
                    }
                }
            }
            .navigationTitle("Duotone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showDuotoneSheet = false }
                }
            }
        }
    }

    private var layersSheet: some View {
        NavigationStack {
            List {
                if textLayers.isEmpty && stickerLayers.isEmpty && imageLayers.isEmpty {
                    Text("Add labels, stickers or images to see them here.")
                        .foregroundStyle(AppTheme.subtle)
                }
                if !textLayers.isEmpty {
                    Section("Labels") {
                        ForEach(textLayers) { layer in
                            layerRow(title: layer.text.isEmpty ? "Label" : layer.text, systemImage: "textformat", selected: selection == .text(layer.id)) {
                                selection = .text(layer.id)
                            } center: {
                                if let index = textLayers.firstIndex(where: { $0.id == layer.id }) { recordUndoSnapshot(); textLayers[index].offset = .zero }
                            }
                        }
                        .onMove { recordUndoSnapshot(); textLayers.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { recordUndoSnapshot(); textLayers.remove(atOffsets: $0); selection = nil }
                    }
                }
                if !stickerLayers.isEmpty {
                    Section("Stickers") {
                        ForEach(stickerLayers) { layer in
                            layerRow(title: layer.isSymbol ? "Sticker" : layer.content, systemImage: layer.isSymbol ? layer.content : "face.smiling", selected: selection == .sticker(layer.id)) {
                                selection = .sticker(layer.id)
                            } center: {
                                if let index = stickerLayers.firstIndex(where: { $0.id == layer.id }) { recordUndoSnapshot(); stickerLayers[index].offset = .zero }
                            }
                        }
                        .onMove { recordUndoSnapshot(); stickerLayers.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { recordUndoSnapshot(); stickerLayers.remove(atOffsets: $0); selection = nil }
                    }
                }
                if !imageLayers.isEmpty {
                    Section("Images") {
                        ForEach(imageLayers) { layer in
                            layerRow(title: "Image", systemImage: "photo", selected: selection == .image(layer.id)) {
                                selection = .image(layer.id)
                            } center: {
                                if let index = imageLayers.firstIndex(where: { $0.id == layer.id }) { recordUndoSnapshot(); imageLayers[index].offset = .zero }
                            }
                        }
                        .onMove { recordUndoSnapshot(); imageLayers.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { recordUndoSnapshot(); imageLayers.remove(atOffsets: $0); selection = nil }
                        Button {
                            paletteFromPhoto()
                        } label: {
                            Label("Use Photo Colors for Background", systemImage: "eyedropper.halffull")
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showLayersSheet = false }
                }
            }
        }
    }

    private func layerRow(title: String, systemImage: String, selected: Bool, select: @escaping () -> Void, center: @escaping () -> Void) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: systemImage)
                .frame(width: 26)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            Text(title)
                .lineLimit(1)
            Spacer()
            Button {
                center()
                Haptics.selection()
            } label: {
                Image(systemName: "dot.circle.and.hand.point.up.left.fill")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Center layer")
        }
        .contentShape(Rectangle())
        .onTapGesture {
            select()
            showLayersSheet = false
        }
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

    // MARK: - Describe with Apple Intelligence

    static var describeOptionsForTools: ArtworkDescribeOptions {
        ArtworkDescribeOptions(
            templates: CoverTemplate.allCases.map(\.rawValue).joined(separator: ", "),
            looks: ArtworkLook.all.map(\.name).joined(separator: ", "),
            styles: BackgroundStyle.allCases.map(\.rawValue).joined(separator: ", "),
            patterns: BackgroundPattern.allCases.map(\.rawValue).joined(separator: ", "),
            frames: FrameStyle.allCases.map(\.rawValue).joined(separator: ", "),
            filters: ArtworkFilter.allCases.map(\.rawValue).joined(separator: ", "),
            fonts: LabelFontStyle.allCases.map(\.rawValue).joined(separator: ", "),
            alignments: TextAlignmentOption.allCases.map(\.rawValue).joined(separator: ", "),
            titles: QuickTitle.all.map(\.name).joined(separator: ", ")
        )
    }

    private func beginDescribe(_ rawPrompt: String) {
        guard !isDescribing else { return }
        let prompt = String(rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
        guard !prompt.isEmpty else { return }
        describeBackup = currentSnapshot()
        if undoStack.last != describeBackup {
            if let snapshot = describeBackup {
                undoStack.append(snapshot)
                if undoStack.count > 25 { undoStack.removeFirst() }
                describePushedUndo = true
            }
        } else {
            describePushedUndo = false
        }
        resetCanvasValues()
        isDescribing = true
        describeStatus = "Reading your idea…"
        let coordinator = ArtworkDescribeCoordinator()
        coordinator.apply = { operation in
            applyDescribeOperation(operation)
        }
        describeTask = Task { @MainActor in
            do {
                if #available(iOS 26.0, *) {
                    try await ArtworkDescribeEngine.generate(prompt: prompt, coordinator: coordinator)
                } else {
                    throw ArtworkDescribeError.unavailable
                }
                guard !Task.isCancelled else { throw CancellationError() }
                coordinator.apply = nil
                isDescribing = false
                describeTask = nil
                describeBackup = nil
                describePushedUndo = false
                Haptics.notification(.success)
            } catch is CancellationError {
                coordinator.apply = nil
                restoreAfterDescribeFailure()
            } catch {
                coordinator.apply = nil
                restoreAfterDescribeFailure()
                describeErrorMessage = error.localizedDescription
            }
        }
    }

    private func cancelDescribe() {
        describeTask?.cancel()
    }

    private func restoreAfterDescribeFailure() {
        if let backup = describeBackup {
            restoreSnapshot(backup)
            if describePushedUndo, undoStack.last == backup {
                undoStack.removeLast()
            }
        }
        describeBackup = nil
        describePushedUndo = false
        isDescribing = false
        describeStatus = ""
        describeTask = nil
    }

    private static func normalizeOptionName(_ raw: String) -> String {
        raw.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private func matchOption<T: CaseIterable & RawRepresentable>(_ raw: String, in type: T.Type) -> T? where T.RawValue == String {
        let target = Self.normalizeOptionName(raw)
        guard !target.isEmpty else { return nil }
        if let exact = T.allCases.first(where: { Self.normalizeOptionName($0.rawValue) == target }) {
            return exact
        }
        let matches = T.allCases.filter { option in
            let candidate = Self.normalizeOptionName(option.rawValue)
            return candidate.contains(target) || target.contains(candidate)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private func matchLook(_ raw: String) -> ArtworkLook? {
        let target = Self.normalizeOptionName(raw)
        guard !target.isEmpty else { return nil }
        if let exact = ArtworkLook.all.first(where: { Self.normalizeOptionName($0.name) == target }) {
            return exact
        }
        let matches = ArtworkLook.all.filter { look in
            let candidate = Self.normalizeOptionName(look.name)
            return candidate.contains(target) || target.contains(candidate)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private func clamped(_ value: Double?, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        guard let value, value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private func describeColor(_ raw: String?) -> Color? {
        guard let raw else { return nil }
        return Color(artworkColorDescription: raw)
    }

    private static func isEmojiContent(_ value: String) -> Bool {
        guard value.count <= 2 else { return false }
        return value.unicodeScalars.contains { scalar in
            scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x2000)
        }
    }

    private func applyDescribeOperation(_ operation: ArtworkDescribeOperation) -> ArtworkDescribeOutcome {
        let options = Self.describeOptionsForTools
        switch operation {
        case .template(let name):
            guard let template = matchOption(name, in: CoverTemplate.self) else {
                return .failure("Unknown template \"\(name)\". Valid templates: \(options.templates).")
            }
            describeStatus = "Using the \(template.rawValue) template"
            applyTemplate(template, recordUndo: false, haptics: false)
            return .success("Applied template \(template.rawValue).")

        case .look(let name):
            guard let look = matchLook(name) else {
                return .failure("Unknown look \"\(name)\". Valid looks: \(options.looks).")
            }
            describeStatus = "Applying the \(look.name) look"
            applyLook(look, recordUndo: false, haptics: false)
            return .success("Applied look \(look.name).")

        case let .background(colors, styleName, patternName, patternOpacity, angle, blur, invert, mirror):
            let resolvedStyle: BackgroundStyle? = styleName.flatMap { matchOption($0, in: BackgroundStyle.self) }
            if styleName != nil, resolvedStyle == nil {
                return .failure("Unknown background style \"\(styleName ?? "")\". Valid styles: \(options.styles).")
            }
            let resolvedPattern: BackgroundPattern? = patternName.flatMap { matchOption($0, in: BackgroundPattern.self) }
            if patternName != nil, resolvedPattern == nil {
                return .failure("Unknown pattern \"\(patternName ?? "")\". Valid patterns: \(options.patterns).")
            }
            var parsedColors: [Color] = []
            if !colors.isEmpty {
                parsedColors = colors.compactMap { Color(artworkColorDescription: $0) }
                guard !parsedColors.isEmpty else {
                    return .failure("No valid colors. Use hex like #FF8A3D or names like red, orange, gold, teal, blue, purple, pink, black, white.")
                }
            }
            var parts: [String] = []
            if !parsedColors.isEmpty {
                backgroundColors = Array(parsedColors.prefix(4))
                parts.append("colors")
            }
            if let resolvedStyle {
                backgroundStyle = resolvedStyle
                parts.append(resolvedStyle.rawValue)
            }
            if let resolvedPattern {
                backgroundPattern = resolvedPattern
                parts.append(resolvedPattern.rawValue)
            }
            if let patternOpacity {
                self.patternOpacity = clamped(patternOpacity, 0.05...0.55, fallback: self.patternOpacity)
                parts.append("pattern opacity")
            }
            if let angle {
                backgroundAngle = clamped(angle, 0...360, fallback: backgroundAngle)
                parts.append("angle")
            }
            if let blur {
                backgroundBlur = clamped(blur, 0...1, fallback: backgroundBlur)
                parts.append("blur")
            }
            if let invert { invertColors = invert }
            if let mirror { mirrored = mirror }
            guard !parts.isEmpty || invert != nil || mirror != nil else {
                return .failure("No background changes specified.")
            }
            describeStatus = "Shaping the background colors"
            return .success("Updated background: \(parts.isEmpty ? "mode" : parts.joined(separator: ", ")).")

        case let .frame(styleName, colorName, width):
            guard let style = matchOption(styleName, in: FrameStyle.self) else {
                return .failure("Unknown frame \"\(styleName)\". Valid frames: \(options.frames).")
            }
            var invalidColor: String?
            if let colorName, Color(artworkColorDescription: colorName) == nil { invalidColor = colorName }
            if let invalidColor {
                return .failure("Invalid frame color \"\(invalidColor)\". Use hex like #FFFFFF or a color name.")
            }
            frameStyle = style
            if let color = describeColor(colorName) { frameColor = color }
            if let width { frameWidth = CGFloat(clamped(width, 2...16, fallback: Double(frameWidth))) }
            describeStatus = style == .none ? "Clearing the frame" : "Adding the \(style.rawValue) frame"
            return .success("Set frame to \(style.rawValue).")

        case let .filter(filterName, strength):
            guard let filter = matchOption(filterName, in: ArtworkFilter.self) else {
                return .failure("Unknown filter \"\(filterName)\". Valid filters: \(options.filters).")
            }
            artworkFilter = filter
            if let strength { filterStrength = clamped(strength, 0...1, fallback: filterStrength) }
            describeStatus = "Adding the \(filter.rawValue) filter"
            return .success("Applied the \(filter.rawValue) filter.")

        case let .adjust(brightness, contrast, saturation, hue, warmth, softness):
            var changed: [String] = []
            if let brightness {
                adjust.brightness = clamped(brightness, -0.4...0.4, fallback: adjust.brightness)
                changed.append("brightness")
            }
            if let contrast {
                adjust.contrast = clamped(contrast, 0.5...1.6, fallback: adjust.contrast)
                changed.append("contrast")
            }
            if let saturation {
                adjust.saturation = clamped(saturation, 0...2, fallback: adjust.saturation)
                changed.append("saturation")
            }
            if let hue {
                adjust.hue = clamped(hue, -180...180, fallback: adjust.hue)
                changed.append("hue")
            }
            if let warmth {
                adjust.warmth = clamped(warmth, -1...1, fallback: adjust.warmth)
                changed.append("warmth")
            }
            if let softness {
                adjust.softness = clamped(softness, 0...1, fallback: adjust.softness)
                changed.append("softness")
            }
            guard !changed.isEmpty else { return .failure("No color adjustments specified.") }
            describeStatus = "Balancing brightness and color"
            return .success("Adjusted \(changed.joined(separator: ", ")).")

        case let .duotone(enabled, shadowName, highlightName):
            if let shadowName, Color(artworkColorDescription: shadowName) == nil {
                return .failure("Invalid shadow color \"\(shadowName)\". Use hex or a color name.")
            }
            if let highlightName, Color(artworkColorDescription: highlightName) == nil {
                return .failure("Invalid highlight color \"\(highlightName)\". Use hex or a color name.")
            }
            duotoneEnabled = enabled
            if let shadow = describeColor(shadowName) { duotoneShadow = shadow }
            if let highlight = describeColor(highlightName) { duotoneHighlight = highlight }
            describeStatus = enabled ? "Grading the artwork in two tones" : "Removing the duotone grade"
            return .success(enabled ? "Enabled duotone." : "Disabled duotone.")

        case let .effects(grain, vignette, glow, paper, lightLeak, scanlines):
            var changed: [String] = []
            if let grain {
                filmGrainIntensity = clamped(grain, 0...1, fallback: filmGrainIntensity)
                changed.append("grain")
            }
            if let vignette {
                vignetteIntensity = clamped(vignette, 0...1, fallback: vignetteIntensity)
                changed.append("vignette")
            }
            if let glow {
                glowIntensity = clamped(glow, 0...1, fallback: glowIntensity)
                changed.append("glow")
            }
            if let paper {
                paperIntensity = clamped(paper, 0...1, fallback: paperIntensity)
                changed.append("paper")
            }
            if let lightLeak {
                lightLeakIntensity = clamped(lightLeak, 0...0.9, fallback: lightLeakIntensity)
                changed.append("light leak")
            }
            if let scanlines {
                scanlineIntensity = clamped(scanlines, 0...1, fallback: scanlineIntensity)
                changed.append("scanlines")
            }
            guard !changed.isEmpty else { return .failure("No effect values specified.") }
            describeStatus = "Finishing with light and texture"
            return .success("Applied \(changed.joined(separator: ", ")).")

        case let .addLabel(text, colorName, size, fontName, alignmentName, bold, italic, letterSpacing, dropShadow, pill, pillColorName, scale, rotation, x, y):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure("Label text was empty.") }
            let resolvedFont: LabelFontStyle
            if let fontName {
                guard let font = matchOption(fontName, in: LabelFontStyle.self) else {
                    return .failure("Unknown font \"\(fontName)\". Valid fonts: \(options.fonts).")
                }
                resolvedFont = font
            } else {
                resolvedFont = .modernSans
            }
            let resolvedAlignment: TextAlignmentOption
            if let alignmentName {
                guard let alignment = matchOption(alignmentName, in: TextAlignmentOption.self) else {
                    return .failure("Unknown alignment \"\(alignmentName)\". Valid alignments: \(options.alignments).")
                }
                resolvedAlignment = alignment
            } else {
                resolvedAlignment = .center
            }
            var textColor = Color.white
            if let colorName {
                guard let parsed = describeColor(colorName) else {
                    return .failure("Invalid label color \"\(colorName)\". Use hex or a color name.")
                }
                textColor = parsed
            }
            var pillColor = Color.black.opacity(0.45)
            if let pillColorName {
                guard let parsed = describeColor(pillColorName) else {
                    return .failure("Invalid pill color \"\(pillColorName)\". Use hex or a color name.")
                }
                pillColor = parsed
            }
            let layer = TextLayer(
                text: String(trimmed.prefix(80)),
                color: textColor,
                fontSize: CGFloat(clamped(size, 16...72, fallback: 32)),
                fontStyle: resolvedFont,
                alignment: resolvedAlignment,
                isBold: bold ?? true,
                isItalic: italic ?? false,
                letterSpacing: CGFloat(clamped(letterSpacing, -2...10, fallback: 0)),
                hasDropShadow: dropShadow ?? true,
                hasPillBadge: pill ?? false,
                pillColor: pillColor,
                scale: CGFloat(clamped(scale, 0.5...2.2, fallback: 1)),
                rotationDegrees: clamped(rotation, -180...180, fallback: 0),
                offset: CGSize(
                    width: clamped(x, -150...150, fallback: 0),
                    height: clamped(y, -150...150, fallback: 0)
                )
            )
            textLayers.append(layer)
            describeStatus = "Adding the label “\(layer.text)”"
            return .success("Added label \"\(layer.text)\".")

        case let .addSticker(content, colorName, size, scale, rotation, opacity, x, y):
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure("Sticker was empty.") }
            let isEmoji = Self.isEmojiContent(trimmed)
            let isSymbol = !isEmoji && UIImage(systemName: trimmed) != nil
            guard isEmoji || isSymbol else {
                return .failure("Unknown sticker \"\(trimmed)\". Use an SF Symbol like music.note, sparkles, heart.fill or an emoji.")
            }
            var stickerColor = Color.white
            if let colorName {
                guard let parsed = describeColor(colorName) else {
                    return .failure("Invalid sticker color \"\(colorName)\". Use hex or a color name.")
                }
                stickerColor = parsed
            }
            let layer = StickerLayer(
                content: trimmed,
                isSymbol: isSymbol,
                color: stickerColor,
                size: CGFloat(clamped(size, 20...120, fallback: isEmoji ? 56 : 54)),
                scale: CGFloat(clamped(scale, 0.4...2.4, fallback: 1)),
                rotationDegrees: clamped(rotation, -180...180, fallback: 0),
                opacity: clamped(opacity, 0.15...1, fallback: 1),
                offset: CGSize(
                    width: clamped(x, -150...150, fallback: 0),
                    height: clamped(y, -150...150, fallback: 0)
                )
            )
            stickerLayers.append(layer)
            describeStatus = "Placing a sticker"
            return .success("Added sticker \(trimmed).")

        case .clearLayers(let kind):
            let key = Self.normalizeOptionName(kind)
            let clearsAll = key == "all" || key == "layers" || key == "everything" || key == "canvas"
            let clearsText = clearsAll || key == "labels" || key == "label" || key == "text" || key == "texts"
            let clearsStickers = clearsAll || key == "stickers" || key == "sticker"
            let clearsImages = clearsAll || key == "images" || key == "image"
            guard clearsText || clearsStickers || clearsImages else {
                return .failure("Unknown layer kind \"\(kind)\". Use labels, stickers, images or all.")
            }
            var cleared: [String] = []
            if clearsText, !textLayers.isEmpty {
                textLayers.removeAll()
                cleared.append("labels")
            }
            if clearsStickers, !stickerLayers.isEmpty {
                stickerLayers.removeAll()
                cleared.append("stickers")
            }
            if clearsImages, !imageLayers.isEmpty {
                imageLayers.removeAll()
                cleared.append("images")
            }
            if !cleared.isEmpty {
                selection = nil
                describeStatus = "Clearing the layers"
                return .success("Cleared \(cleared.joined(separator: ", ")).")
            }
            return .success("There were no layers to clear.")

        case let .titlePreset(name, text):
            guard let preset = QuickTitle.all.first(where: { Self.normalizeOptionName($0.name) == Self.normalizeOptionName(name) }) else {
                return .failure("Unknown title preset \"\(name)\". Valid presets: \(options.titles).")
            }
            let requested = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let labelText = requested.isEmpty
                ? (preset.name == "Minimal" ? "MY PLAYLIST" : "My Playlist")
                : String(requested.prefix(80))
            let layer = TextLayer(
                text: labelText,
                color: .white,
                fontSize: preset.size,
                fontStyle: preset.font,
                isBold: preset.font != .modernSans,
                isItalic: preset.italic,
                letterSpacing: preset.spacing,
                hasDropShadow: !preset.pill,
                hasPillBadge: preset.pill
            )
            textLayers.append(layer)
            describeStatus = "Styling a title"
            return .success("Added \(preset.name) title \"\(labelText)\".")

        case .resetCanvas:
            resetCanvasValues()
            describeStatus = "Starting fresh"
            return .success("Reset the canvas to the default background and removed all layers.")

        case .shuffle:
            describeStatus = "Shuffling colors and patterns"
            shuffleLook(recordUndo: false, haptics: false)
            return .success("Randomized the look.")
        }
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



// MARK: - Describe with Apple Intelligence

struct ArtworkDescribeOptions: Sendable {
    let templates: String
    let looks: String
    let styles: String
    let patterns: String
    let frames: String
    let filters: String
    let fonts: String
    let alignments: String
    let titles: String
}

struct ArtworkDescribeOutcome: Sendable {
    let message: String
    let applied: Bool

    static func success(_ message: String) -> ArtworkDescribeOutcome {
        ArtworkDescribeOutcome(message: message, applied: true)
    }

    static func failure(_ message: String) -> ArtworkDescribeOutcome {
        ArtworkDescribeOutcome(message: message, applied: false)
    }
}

enum ArtworkDescribeOperation: Sendable {
    case template(String)
    case look(String)
    case background(
        colors: [String], style: String?, pattern: String?,
        patternOpacity: Double?, angle: Double?, blur: Double?,
        invert: Bool?, mirror: Bool?
    )
    case frame(style: String, color: String?, width: Double?)
    case filter(String, strength: Double?)
    case adjust(
        brightness: Double?, contrast: Double?, saturation: Double?,
        hue: Double?, warmth: Double?, softness: Double?
    )
    case duotone(enabled: Bool, shadow: String?, highlight: String?)
    case effects(
        grain: Double?, vignette: Double?, glow: Double?,
        paper: Double?, lightLeak: Double?, scanlines: Double?
    )
    case addLabel(
        text: String, color: String?, size: Double?, font: String?,
        alignment: String?, bold: Bool?, italic: Bool?,
        letterSpacing: Double?, dropShadow: Bool?, pill: Bool?,
        pillColor: String?, scale: Double?, rotation: Double?,
        x: Double?, y: Double?
    )
    case addSticker(
        content: String, color: String?, size: Double?, scale: Double?,
        rotation: Double?, opacity: Double?, x: Double?, y: Double?
    )
    case titlePreset(String, String?)
    case resetCanvas
    case clearLayers(String)
    case shuffle
}

@MainActor
final class ArtworkDescribeCoordinator {
    var apply: ((ArtworkDescribeOperation) -> ArtworkDescribeOutcome)?
    private(set) var operationCount = 0

    func perform(_ operation: ArtworkDescribeOperation) -> String {
        let outcome = apply?(operation) ?? ArtworkDescribeOutcome.failure("No artwork handler.")
        if outcome.applied { operationCount += 1 }
        return outcome.message
    }

    func finish(_ summary: String) -> String {
        "Design complete: \(summary)"
    }
}

enum ArtworkDescribeError: LocalizedError {
    case unavailable
    case declined
    case tooLong
    case busy
    case noDesign
    case failed

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple Intelligence isn't available on this device. Turn on Apple Intelligence in Settings to describe artwork."
        case .declined:
            return "That description can't be turned into artwork. Try describing colors, a mood or a scene instead."
        case .tooLong:
            return "That description was too detailed. Try a shorter one."
        case .busy:
            return "Apple Intelligence is busy right now. Try again in a moment."
        case .noDesign:
            return "Apple Intelligence didn't produce a design. Try describing the artwork differently."
        case .failed:
            return "Apple Intelligence couldn't create this artwork. Try again."
        }
    }
}

@available(iOS 26.0, *)
@MainActor
enum ArtworkDescribeEngine {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func generate(prompt: String, coordinator: ArtworkDescribeCoordinator) async throws {
        guard isAvailable else { throw ArtworkDescribeError.unavailable }
        let options = ArtworkCustomizerView.describeOptionsForTools
        let tools: [any Tool] = [
            ArtworkUseTemplateTool(coordinator: coordinator, options: options),
            ArtworkUseLookTool(coordinator: coordinator, options: options),
            ArtworkSetBackgroundTool(coordinator: coordinator, options: options),
            ArtworkSetFrameTool(coordinator: coordinator, options: options),
            ArtworkSetFilterTool(coordinator: coordinator, options: options),
            ArtworkAdjustColorsTool(coordinator: coordinator),
            ArtworkSetDuotoneTool(coordinator: coordinator),
            ArtworkSetEffectsTool(coordinator: coordinator),
            ArtworkAddLabelTool(coordinator: coordinator, options: options),
            ArtworkAddTitlePresetTool(coordinator: coordinator, options: options),
            ArtworkAddStickerTool(coordinator: coordinator),
            ArtworkClearLayersTool(coordinator: coordinator),
            ArtworkResetCanvasTool(coordinator: coordinator),
            ArtworkShuffleStyleTool(coordinator: coordinator),
            ArtworkFinishDesignTool(coordinator: coordinator),
        ]
        let session = LanguageModelSession(tools: tools, instructions: instructions)
        do {
            var progressed = false
            for attempt in 0..<2 {
                let input = attempt == 0
                    ? "Create artwork from this description: \(prompt)"
                    : "Apply the artwork now by calling the design tools. Do not reply with prose."
                _ = try await session.respond(
                    to: input,
                    options: GenerationOptions(temperature: 0.75, maximumResponseTokens: 512)
                )
                try Task.checkCancellation()
                if coordinator.operationCount > 0 {
                    progressed = true
                    break
                }
            }
            guard progressed else { throw ArtworkDescribeError.noDesign }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ArtworkDescribeError {
            throw error
        } catch {
            if #available(iOS 27.0, *), let modelError = error as? LanguageModelError {
                switch modelError {
                case .guardrailViolation, .refusal:
                    throw ArtworkDescribeError.declined
                case .contextSizeExceeded:
                    throw ArtworkDescribeError.tooLong
                case .rateLimited, .timeout:
                    throw ArtworkDescribeError.busy
                default:
                    break
                }
            }
            throw ArtworkDescribeError.failed
        }
    }

    private static let instructions = """
    You are Listenify's artwork designer. You build a square playlist cover by calling the provided design tools. Every visual change must happen through a tool call; never just describe an idea or ask questions.

    Design rules:
    - Start with use_template or use_look when one matches the request; otherwise start with set_background.
    - Build a cohesive design using several tools: background or template, filter, frame, effects, and optional labels or stickers. You may call tools more than once.
    - Call use_template before adding labels or stickers, because templates replace existing layers.
    - Colors are hex strings like "#FF8A3D" or simple color names (red, orange, gold, teal, blue, purple, pink, black, white). Keep label text readable against the background.
    - Add at most two labels and three stickers. Do not add text unless it suits the description.
    - Follow the valid option lists in each tool's description.
    - Finish by calling finish_design with a short one-sentence summary.
    """
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for applying a cover template.")
struct ArtworkTemplateArgs {
    @Guide(description: "Template name from the tool description.")
    var template: String
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for applying a preset artwork look.")
struct ArtworkLookArgs {
    @Guide(description: "Look name from the tool description.")
    var look: String
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for setting the artwork background.")
struct ArtworkBackgroundArgs {
    @Guide(description: "One to four colors as hex strings or color names.")
    var colors: [String]
    var style: String?
    var pattern: String?
    var patternOpacity: Double?
    var angle: Double?
    var blur: Double?
    var invert: Bool?
    var mirror: Bool?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for setting the artwork frame.")
struct ArtworkFrameArgs {
    @Guide(description: "Frame style from the tool description.")
    var style: String
    var color: String?
    var width: Double?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for applying a color filter.")
struct ArtworkFilterArgs {
    @Guide(description: "Filter name from the tool description.")
    var filter: String
    var strength: Double?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for adjusting color and tone.")
struct ArtworkAdjustArgs {
    var brightness: Double?
    var contrast: Double?
    var saturation: Double?
    var hue: Double?
    var warmth: Double?
    var softness: Double?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for enabling or disabling duotone.")
struct ArtworkDuotoneArgs {
    var enabled: Bool
    var shadowColor: String?
    var highlightColor: String?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for setting light and texture effects.")
struct ArtworkEffectsArgs {
    var grain: Double?
    var vignette: Double?
    var glow: Double?
    var paper: Double?
    var lightLeak: Double?
    var scanlines: Double?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for adding a text label.")
struct ArtworkLabelArgs {
    @Guide(description: "Short label text, at most 80 characters.")
    var text: String
    var color: String?
    var size: Double?
    var font: String?
    var alignment: String?
    var bold: Bool?
    var italic: Bool?
    var letterSpacing: Double?
    var dropShadow: Bool?
    var pill: Bool?
    var pillColor: String?
    var scale: Double?
    var rotation: Double?
    var x: Double?
    var y: Double?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for adding a styled title preset.")
struct ArtworkTitlePresetArgs {
    @Guide(description: "Preset name from the tool description.")
    var preset: String
    var text: String?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for adding a sticker.")
struct ArtworkStickerArgs {
    @Guide(description: "An SF Symbol name or a single emoji.")
    var content: String
    var color: String?
    var size: Double?
    var scale: Double?
    var rotation: Double?
    var opacity: Double?
    var x: Double?
    var y: Double?
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for clearing artwork layers.")
struct ArtworkClearLayersArgs {
    @Guide(description: "labels, stickers, images or all.")
    var kind: String
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for resetting the canvas.")
struct ArtworkResetCanvasArgs {
    @Guide(description: "Pass true to reset the canvas.")
    var reset: Bool
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for shuffling the style.")
struct ArtworkShuffleArgs {
    @Guide(description: "A short note about the intended vibe.")
    var note: String
}

@available(iOS 26.0, *)
@Generable(description: "Arguments for finishing the design.")
struct ArtworkFinishArgs {
    @Guide(description: "One-sentence summary of the finished artwork.")
    var summary: String
}

@available(iOS 26.0, *)
struct ArtworkUseTemplateTool: Tool {
    typealias Arguments = ArtworkTemplateArgs
    typealias Output = String

    let name = "use_template"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Apply a complete cover template. Valid templates: \(options.templates)."
    }

    func call(arguments: ArtworkTemplateArgs) async throws -> String {
        await coordinator.perform(.template(arguments.template))
    }
}

@available(iOS 26.0, *)
struct ArtworkUseLookTool: Tool {
    typealias Arguments = ArtworkLookArgs
    typealias Output = String

    let name = "use_look"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Apply a preset artwork look (background, frame, filter and grain). Valid looks: \(options.looks)."
    }

    func call(arguments: ArtworkLookArgs) async throws -> String {
        await coordinator.perform(.look(arguments.look))
    }
}

@available(iOS 26.0, *)
struct ArtworkSetBackgroundTool: Tool {
    typealias Arguments = ArtworkBackgroundArgs
    typealias Output = String

    let name = "set_background"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Set the background. colors: 1-4 hex strings (#FF8A3D) or color names. Optional: style (\(options.styles)), pattern (\(options.patterns)), patternOpacity (0.05-0.55), angle (0-360), blur (0-1), invert (bool), mirror (bool)."
    }

    func call(arguments: ArtworkBackgroundArgs) async throws -> String {
        await coordinator.perform(.background(
            colors: arguments.colors,
            style: arguments.style,
            pattern: arguments.pattern,
            patternOpacity: arguments.patternOpacity,
            angle: arguments.angle,
            blur: arguments.blur,
            invert: arguments.invert,
            mirror: arguments.mirror
        ))
    }
}

@available(iOS 26.0, *)
struct ArtworkSetFrameTool: Tool {
    typealias Arguments = ArtworkFrameArgs
    typealias Output = String

    let name = "set_frame"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Set the frame style (\(options.frames)), with optional color (hex or name) and width (2-16)."
    }

    func call(arguments: ArtworkFrameArgs) async throws -> String {
        await coordinator.perform(.frame(style: arguments.style, color: arguments.color, width: arguments.width))
    }
}

@available(iOS 26.0, *)
struct ArtworkSetFilterTool: Tool {
    typealias Arguments = ArtworkFilterArgs
    typealias Output = String

    let name = "set_filter"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Apply a color filter (\(options.filters)), with optional strength 0-1."
    }

    func call(arguments: ArtworkFilterArgs) async throws -> String {
        await coordinator.perform(.filter(arguments.filter, strength: arguments.strength))
    }
}

@available(iOS 26.0, *)
struct ArtworkAdjustColorsTool: Tool {
    typealias Arguments = ArtworkAdjustArgs
    typealias Output = String

    let name = "adjust_colors"
    let description = "Adjust tone. All optional: brightness (-0.4 to 0.4), contrast (0.5-1.6), saturation (0-2), hue (-180 to 180), warmth (-1 to 1), softness (0-1)."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkAdjustArgs) async throws -> String {
        await coordinator.perform(.adjust(
            brightness: arguments.brightness,
            contrast: arguments.contrast,
            saturation: arguments.saturation,
            hue: arguments.hue,
            warmth: arguments.warmth,
            softness: arguments.softness
        ))
    }
}

@available(iOS 26.0, *)
struct ArtworkSetDuotoneTool: Tool {
    typealias Arguments = ArtworkDuotoneArgs
    typealias Output = String

    let name = "set_duotone"
    let description = "Turn duotone on or off, with optional shadowColor and highlightColor (hex or color names)."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkDuotoneArgs) async throws -> String {
        await coordinator.perform(.duotone(
            enabled: arguments.enabled,
            shadow: arguments.shadowColor,
            highlight: arguments.highlightColor
        ))
    }
}

@available(iOS 26.0, *)
struct ArtworkSetEffectsTool: Tool {
    typealias Arguments = ArtworkEffectsArgs
    typealias Output = String

    let name = "set_effects"
    let description = "Set optional effects: grain (0-1), vignette (0-1), glow (0-1), paper (0-1), lightLeak (0-0.9), scanlines (0-1)."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkEffectsArgs) async throws -> String {
        await coordinator.perform(.effects(
            grain: arguments.grain,
            vignette: arguments.vignette,
            glow: arguments.glow,
            paper: arguments.paper,
            lightLeak: arguments.lightLeak,
            scanlines: arguments.scanlines
        ))
    }
}

@available(iOS 26.0, *)
struct ArtworkAddLabelTool: Tool {
    typealias Arguments = ArtworkLabelArgs
    typealias Output = String

    let name = "add_label"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Add a text label. text required. Optional: color (hex/name), size (16-72), font (\(options.fonts)), alignment (\(options.alignments)), bold, italic, letterSpacing (-2 to 10), dropShadow, pill, pillColor, scale (0.5-2.2), rotation (-180 to 180), x and y (-150 to 150)."
    }

    func call(arguments: ArtworkLabelArgs) async throws -> String {
        await coordinator.perform(.addLabel(
            text: arguments.text,
            color: arguments.color,
            size: arguments.size,
            font: arguments.font,
            alignment: arguments.alignment,
            bold: arguments.bold,
            italic: arguments.italic,
            letterSpacing: arguments.letterSpacing,
            dropShadow: arguments.dropShadow,
            pill: arguments.pill,
            pillColor: arguments.pillColor,
            scale: arguments.scale,
            rotation: arguments.rotation,
            x: arguments.x,
            y: arguments.y
        ))
    }
}

@available(iOS 26.0, *)
struct ArtworkAddTitlePresetTool: Tool {
    typealias Arguments = ArtworkTitlePresetArgs
    typealias Output = String

    let name = "add_title_preset"
    let description: String
    let coordinator: ArtworkDescribeCoordinator

    init(coordinator: ArtworkDescribeCoordinator, options: ArtworkDescribeOptions) {
        self.coordinator = coordinator
        self.description = "Add a styled title preset (\(options.titles)), with optional custom text."
    }

    func call(arguments: ArtworkTitlePresetArgs) async throws -> String {
        await coordinator.perform(.titlePreset(arguments.preset, arguments.text))
    }
}

@available(iOS 26.0, *)
struct ArtworkAddStickerTool: Tool {
    typealias Arguments = ArtworkStickerArgs
    typealias Output = String

    let name = "add_sticker"
    let description = "Add a sticker using an SF Symbol name (for example music.note, sparkles, heart.fill, opticaldisc.fill) or a single emoji. Optional: color (hex/name), size (20-120), scale (0.4-2.4), rotation (-180 to 180), opacity (0.15-1), x and y (-150 to 150)."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkStickerArgs) async throws -> String {
        await coordinator.perform(.addSticker(
            content: arguments.content,
            color: arguments.color,
            size: arguments.size,
            scale: arguments.scale,
            rotation: arguments.rotation,
            opacity: arguments.opacity,
            x: arguments.x,
            y: arguments.y
        ))
    }
}

@available(iOS 26.0, *)
struct ArtworkClearLayersTool: Tool {
    typealias Arguments = ArtworkClearLayersArgs
    typealias Output = String

    let name = "clear_layers"
    let description = "Remove layers. kind must be labels, stickers, images or all."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkClearLayersArgs) async throws -> String {
        await coordinator.perform(.clearLayers(arguments.kind))
    }
}

@available(iOS 26.0, *)
struct ArtworkResetCanvasTool: Tool {
    typealias Arguments = ArtworkResetCanvasArgs
    typealias Output = String

    let name = "reset_canvas"
    let description = "Reset the canvas to the default background and remove all layers."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkResetCanvasArgs) async throws -> String {
        _ = arguments.reset
        return await coordinator.perform(.resetCanvas)
    }
}

@available(iOS 26.0, *)
struct ArtworkShuffleStyleTool: Tool {
    typealias Arguments = ArtworkShuffleArgs
    typealias Output = String

    let name = "shuffle_style"
    let description = "Randomize the background colors, gradient style and pattern."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkShuffleArgs) async throws -> String {
        _ = arguments.note
        return await coordinator.perform(.shuffle)
    }
}

@available(iOS 26.0, *)
struct ArtworkFinishDesignTool: Tool {
    typealias Arguments = ArtworkFinishArgs
    typealias Output = String

    let name = "finish_design"
    let description = "Call once last to finish the artwork with a short one-sentence summary."
    let coordinator: ArtworkDescribeCoordinator

    func call(arguments: ArtworkFinishArgs) async throws -> String {
        await coordinator.finish(arguments.summary)
    }
}



private struct ArtworkDescribeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @FocusState private var focused: Bool
    let onCreate: (String) -> Void

    private static let suggestions = [
        "Neon synthwave sunset over a city",
        "Golden hour desert glow",
        "Dreamy pastel clouds and stars",
        "Retro 90s mixtape collage",
        "Late-night jazz club, warm amber",
        "Minimal black and white editorial",
    ]

    private var trimmed: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var available: Bool {
        if #available(iOS 26.0, *) { return ArtworkDescribeEngine.isAvailable }
        return false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    HStack(alignment: .top, spacing: AppSpacing.sm) {
                        AppleIntelligenceGlyph(size: 28)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Describe Your Artwork")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(AppTheme.primaryText)
                            Text("Tell Apple Intelligence the colors, mood or scene you want. It builds a fresh cover with the same tools you can tap yourself — Undo restores your current artwork.")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }

                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        TextField("e.g. Sunset over a neon city, synthwave", text: $prompt, axis: .vertical)
                            .font(.body)
                            .lineLimit(3...5)
                            .padding(AppSpacing.sm)
                            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(createIfPossible)
                            .onChange(of: prompt) { _, newValue in
                                if newValue.count > 280 { prompt = String(newValue.prefix(280)) }
                            }
                        Text("\(prompt.count)/280")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppTheme.tertiaryText)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }

                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("Try one")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppSpacing.xs) {
                                ForEach(Self.suggestions, id: \.self) { suggestion in
                                    Button {
                                        prompt = suggestion
                                        Haptics.selection()
                                    } label: {
                                        Text(suggestion)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AppTheme.primaryText)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .liquidGlass(in: Capsule(), interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    if !available {
                        HStack(alignment: .top, spacing: AppSpacing.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Apple Intelligence isn't available on this device or is turned off in Settings. You can still customize the cover with the tools in the editor.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        .padding(AppSpacing.sm)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                    }

                    Button {
                        createIfPossible()
                    } label: {
                        HStack(spacing: 8) {
                            AppleIntelligenceGlyph(size: 17)
                            Text("Create Artwork")
                                .font(.headline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .liquidGlassButton(prominent: true)
                    .disabled(!available || trimmed.isEmpty)
                    .accessibilityIdentifier("artwork-describe-create")
                }
                .padding(AppSpacing.lg)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Describe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
    }

    private func createIfPossible() {
        guard available, !trimmed.isEmpty else { return }
        Haptics.selection()
        onCreate(trimmed)
        dismiss()
    }
}

private struct ArtworkGeneratingOverlay: View {
    let status: String
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy

    private var animates: Bool {
        !reduceMotion && renderingPolicy.animatesDecorations
    }

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.03, blue: 0.1).opacity(0.82)

            if animates {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    aurora(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                aurora(time: 0)
            }

            VStack(spacing: AppSpacing.md) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.12))
                        .frame(width: 78, height: 78)
                    Circle()
                        .strokeBorder(AppTheme.intelligenceGradient, lineWidth: 1.6)
                        .frame(width: 78, height: 78)
                    AppleIntelligenceGlyph(size: 32)
                }

                VStack(spacing: 5) {
                    Text("Designing your artwork")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(status.isEmpty ? "Mixing colors and shapes…" : status)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: status)
                        .frame(minHeight: 28)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Designing your artwork. \(status)")

                Button("Cancel", action: onCancel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .liquidGlass(in: Capsule(), interactive: true)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, AppSpacing.lg)
        }
        .accessibilityElement(children: .contain)
    }

    private func aurora(time: TimeInterval) -> some View {
        let phase = time.truncatingRemainder(dividingBy: 24) / 24 * 2 * .pi
        return ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [Color(red: 0.98, green: 0.36, blue: 0.56).opacity(0.78), .clear],
                    center: .center, startRadius: 0, endRadius: 130
                ))
                .frame(width: 240, height: 240)
                .offset(x: cos(phase) * 74, y: sin(phase) * 64 - 24)

            Circle()
                .fill(RadialGradient(
                    colors: [Color(red: 0.42, green: 0.36, blue: 0.98).opacity(0.78), .clear],
                    center: .center, startRadius: 0, endRadius: 130
                ))
                .frame(width: 240, height: 240)
                .offset(x: cos(phase + 2.1) * 78, y: sin(phase + 2.1) * 66 + 30)

            Circle()
                .fill(RadialGradient(
                    colors: [Color(red: 0.22, green: 0.72, blue: 0.98).opacity(0.7), .clear],
                    center: .center, startRadius: 0, endRadius: 140
                ))
                .frame(width: 250, height: 250)
                .offset(x: cos(phase + 4.2) * 68, y: sin(phase + 4.2) * 62)

            LinearGradient(colors: [.clear, .white.opacity(0.15), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 140, height: 460)
                .rotationEffect(.degrees(24))
                .offset(x: sin(phase) * 180)
                .blendMode(.plusLighter)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

private let artworkNamedColors: [String: Color] = [
    "black": Color(red: 0, green: 0, blue: 0),
    "white": Color(red: 1, green: 1, blue: 1),
    "red": Color(red: 0.92, green: 0.14, blue: 0.18),
    "orange": Color(red: 1, green: 0.58, blue: 0.05),
    "yellow": Color(red: 1, green: 0.9, blue: 0.12),
    "gold": Color(red: 1, green: 0.78, blue: 0.16),
    "green": Color(red: 0.18, green: 0.75, blue: 0.32),
    "mint": Color(red: 0.1, green: 0.8, blue: 0.64),
    "teal": Color(red: 0.05, green: 0.54, blue: 0.56),
    "cyan": Color(red: 0.1, green: 0.78, blue: 0.9),
    "blue": Color(red: 0.12, green: 0.45, blue: 0.95),
    "indigo": Color(red: 0.28, green: 0.18, blue: 0.74),
    "purple": Color(red: 0.6, green: 0.3, blue: 0.86),
    "pink": Color(red: 0.96, green: 0.4, blue: 0.65),
    "magenta": Color(red: 0.9, green: 0.05, blue: 0.72),
    "coral": Color(red: 1, green: 0.5, blue: 0.4),
    "crimson": Color(red: 0.86, green: 0.08, blue: 0.24),
    "maroon": Color(red: 0.5, green: 0.05, blue: 0.08),
    "navy": Color(red: 0.06, green: 0.12, blue: 0.32),
    "brown": Color(red: 0.52, green: 0.33, blue: 0.2),
    "beige": Color(red: 0.94, green: 0.89, blue: 0.78),
    "lavender": Color(red: 0.78, green: 0.72, blue: 0.96),
    "peach": Color(red: 1, green: 0.8, blue: 0.66),
    "olive": Color(red: 0.5, green: 0.52, blue: 0.1),
    "silver": Color(red: 0.76, green: 0.77, blue: 0.8),
    "gray": Color(red: 0.5, green: 0.5, blue: 0.52),
    "grey": Color(red: 0.5, green: 0.5, blue: 0.52),
]

extension Color {
    init?(artworkColorDescription raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if let named = artworkNamedColors[text] {
            self = named
            return
        }
        if text.hasPrefix("rgb(") || text.hasPrefix("rgba("), text.hasSuffix(")") {
            let body = text.dropFirst(text.hasPrefix("rgba(") ? 5 : 4).dropLast()
            let components = body.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard components.count >= 3,
                  let red = Self.artworkColorComponent(components[0]),
                  let green = Self.artworkColorComponent(components[1]),
                  let blue = Self.artworkColorComponent(components[2]) else { return nil }
            let alpha: Double
            if components.count >= 4, let parsedAlpha = Double(components[3]) {
                alpha = min(max(parsedAlpha, 0), 1)
            } else {
                alpha = 1
            }
            self = Color(red: red, green: green, blue: blue, opacity: alpha)
            return
        }
        var hex = text
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.hasPrefix("0x") { hex.removeFirst(2) }
        if hex.count == 3 || hex.count == 4 {
            hex = hex.map { "\($0)\($0)" }.joined()
        }
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
        let red, green, blue, alpha: Double
        if hex.count == 6 {
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
            alpha = 1
        } else {
            red = Double((value >> 24) & 0xFF) / 255
            green = Double((value >> 16) & 0xFF) / 255
            blue = Double((value >> 8) & 0xFF) / 255
            alpha = Double(value & 0xFF) / 255
        }
        self = Color(red: red, green: green, blue: blue, opacity: alpha)
    }

    private static func artworkColorComponent(_ raw: String) -> Double? {
        if raw.hasSuffix("%"), let value = Double(raw.dropLast()) {
            return min(max(value / 100, 0), 1)
        }
        guard let value = Double(raw) else { return nil }
        return min(max(value / 255, 0), 1)
    }
}

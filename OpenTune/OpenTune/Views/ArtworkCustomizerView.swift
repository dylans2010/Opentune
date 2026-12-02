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

    enum LabelFontStyle: String, CaseIterable, Identifiable, Sendable {
        case bold = "Bold"
        case rounded = "Rounded"
        case serif = "Serif"
        case mono = "Mono"

        var id: String { rawValue }

        func font(size: CGFloat) -> Font {
            switch self {
            case .bold: return .system(size: size, weight: .bold, design: .default)
            case .rounded: return .system(size: size, weight: .bold, design: .rounded)
            case .serif: return .system(size: size, weight: .bold, design: .serif)
            case .mono: return .system(size: size, weight: .bold, design: .monospaced)
            }
        }
    }

    struct TextLayer: Identifiable {
        let id = UUID()
        var text: String
        var color: Color
        var fontSize: CGFloat
        var fontStyle: LabelFontStyle
        var offset: CGSize
    }

    struct StickerLayer: Identifiable {
        let id = UUID()
        var content: String
        var isSymbol: Bool
        var color: Color
        var size: CGFloat
        var offset: CGSize
    }

    struct ImageLayer: Identifiable {
        let id = UUID()
        var image: UIImage
        var scale: CGFloat
        var opacity: Double
        var offset: CGSize
    }

    private enum ActiveSelection: Equatable {
        case text(UUID)
        case sticker(UUID)
        case image(UUID)
    }

    @State private var backgroundColors: [Color] = [
        Color(red: 0.36, green: 0.17, blue: 0.45),
        Color(red: 0.78, green: 0.28, blue: 0.38),
        Color(red: 0.95, green: 0.56, blue: 0.32),
    ]
    @State private var backgroundStyle: BackgroundStyle = .corners
    @State private var showBackgroundSheet = false
    @State private var newColor: Color = .purple

    @State private var textLayers: [TextLayer] = []
    @State private var stickerLayers: [StickerLayer] = []
    @State private var imageLayers: [ImageLayer] = []
    @State private var selection: ActiveSelection?

    @State private var showTextEditorSheet = false
    @State private var draftText = ""
    @State private var draftTextColor: Color = .white
    @State private var draftTextSize: CGFloat = 34
    @State private var draftTextFont: LabelFontStyle = .bold
    @State private var editingTextID: UUID?

    @State private var showStickerSheet = false
    @State private var draftStickerColor: Color = .white

    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?

    @State private var dragStartOffset: CGSize?

    private static let symbolStickers = [
        "music.note", "music.note.list", "headphones", "sparkles",
        "flame.fill", "heart.fill", "star.fill", "moon.stars.fill",
        "sun.max.fill", "bolt.fill", "waveform", "guitars.fill",
        "opticaldisc.fill", "mic.fill", "speaker.wave.3.fill", "crown.fill",
    ]

    private static let emojiStickers = [
        "🔥", "✨", "🎧", "💿", "🌙", "⚡️", "🖤", "🌊", "🌸", "🪩", "🎸", "🎹",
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
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                    .onTapGesture {
                        selection = nil
                    }

                selectedLayerControls
                    .frame(minHeight: 54)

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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { renderAndSave() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showBackgroundSheet) {
                backgroundSheet
                    .presentationDetents([.medium, .fraction(0.45)])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showTextEditorSheet) {
                textEditorSheet
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showStickerSheet) {
                stickerSheet
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data) {
                        let layer = ImageLayer(image: uiImage, scale: 0.65, opacity: 1.0, offset: .zero)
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
            backgroundFillView

            ForEach(imageLayers) { layer in
                let isSelected = interactive && selection == .image(layer.id)
                Image(uiImage: layer.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 240 * layer.scale, height: 240 * layer.scale)
                    .opacity(layer.opacity)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        }
                    }
                    .offset(layer.offset)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard interactive else { return }
                                selection = .image(layer.id)
                                if dragStartOffset == nil { dragStartOffset = layer.offset }
                                if let idx = imageLayers.firstIndex(where: { $0.id == layer.id }),
                                   let start = dragStartOffset {
                                    imageLayers[idx].offset = CGSize(
                                        width: start.width + value.translation.width,
                                        height: start.height + value.translation.height
                                    )
                                }
                            }
                            .onEnded { _ in dragStartOffset = nil }
                    )
                    .onTapGesture {
                        if interactive { selection = .image(layer.id) }
                    }
            }

            ForEach(stickerLayers) { layer in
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
                .padding(6)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    }
                }
                .offset(layer.offset)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            guard interactive else { return }
                            selection = .sticker(layer.id)
                            if dragStartOffset == nil { dragStartOffset = layer.offset }
                            if let idx = stickerLayers.firstIndex(where: { $0.id == layer.id }),
                               let start = dragStartOffset {
                                stickerLayers[idx].offset = CGSize(
                                    width: start.width + value.translation.width,
                                    height: start.height + value.translation.height
                                )
                            }
                        }
                        .onEnded { _ in dragStartOffset = nil }
                )
                .onTapGesture {
                    if interactive { selection = .sticker(layer.id) }
                }
            }

            ForEach(textLayers) { layer in
                let isSelected = interactive && selection == .text(layer.id)
                Text(layer.text)
                    .font(layer.fontStyle.font(size: layer.fontSize))
                    .foregroundStyle(layer.color)
                    .multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        }
                    }
                    .offset(layer.offset)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard interactive else { return }
                                selection = .text(layer.id)
                                if dragStartOffset == nil { dragStartOffset = layer.offset }
                                if let idx = textLayers.firstIndex(where: { $0.id == layer.id }),
                                   let start = dragStartOffset {
                                    textLayers[idx].offset = CGSize(
                                        width: start.width + value.translation.width,
                                        height: start.height + value.translation.height
                                    )
                                }
                            }
                            .onEnded { _ in dragStartOffset = nil }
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

    // MARK: - Selection Controls

    @ViewBuilder
    private var selectedLayerControls: some View {
        switch selection {
        case .text(let id):
            if let idx = textLayers.firstIndex(where: { $0.id == id }) {
                HStack(spacing: AppSpacing.md) {
                    Button {
                        openTextEditor(for: textLayers[idx])
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    Slider(value: $textLayers[idx].fontSize, in: 16...72)
                        .tint(AppTheme.accent)

                    Button(role: .destructive) {
                        textLayers.remove(at: idx)
                        selection = nil
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, AppSpacing.sm)
            }
        case .sticker(let id):
            if let idx = stickerLayers.firstIndex(where: { $0.id == id }) {
                HStack(spacing: AppSpacing.md) {
                    if stickerLayers[idx].isSymbol {
                        ColorPicker("", selection: $stickerLayers[idx].color, supportsOpacity: false)
                            .labelsHidden()
                    }

                    Slider(value: $stickerLayers[idx].size, in: 24...130)
                        .tint(AppTheme.accent)

                    Button(role: .destructive) {
                        stickerLayers.remove(at: idx)
                        selection = nil
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, AppSpacing.sm)
            }
        case .image(let id):
            if let idx = imageLayers.firstIndex(where: { $0.id == id }) {
                HStack(spacing: AppSpacing.md) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)

                    Slider(value: $imageLayers[idx].scale, in: 0.25...1.6)
                        .tint(AppTheme.accent)

                    Button(role: .destructive) {
                        imageLayers.remove(at: idx)
                        selection = nil
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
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
        HStack(spacing: AppSpacing.sm) {
            toolButton(title: "Labels", systemImage: "textformat") {
                editingTextID = nil
                draftText = ""
                draftTextColor = .white
                draftTextSize = 34
                draftTextFont = .bold
                showTextEditorSheet = true
            }

            toolButton(title: "Image", systemImage: "photo.on.rectangle") {
                showPhotoPicker = true
            }

            toolButton(title: "Stickers", systemImage: "face.smiling") {
                showStickerSheet = true
            }

            toolButton(title: "Background", systemImage: "paintpalette") {
                showBackgroundSheet = true
            }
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
                    .frame(width: 48, height: 48)
                    .liquidGlass(in: Circle(), interactive: true)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Background Sheet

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
                                            Button {
                                                backgroundColors.remove(at: index)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.white, .black.opacity(0.75))
                                            }
                                            .offset(x: 4, y: -4)
                                            .accessibilityLabel("Remove color")
                                        }
                                    }
                                }

                                Menu {
                                    ForEach(Array(Self.presetPalette.enumerated()), id: \.offset) { _, color in
                                        Button {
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
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Background")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showBackgroundSheet = false }
                }
            }
        }
    }

    // MARK: - Text Editor Sheet

    private var textEditorSheet: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    TextField("Enter label", text: $draftText)
                        .font(.headline)
                }

                Section("Appearance") {
                    Picker("Font", selection: $draftTextFont) {
                        ForEach(LabelFontStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    ColorPicker("Color", selection: $draftTextColor, supportsOpacity: false)

                    HStack {
                        Text("Size")
                        Slider(value: $draftTextSize, in: 16...72)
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
                        if let editingTextID, let idx = textLayers.firstIndex(where: { $0.id == editingTextID }) {
                            textLayers[idx].text = trimmed
                            textLayers[idx].color = draftTextColor
                            textLayers[idx].fontSize = draftTextSize
                            textLayers[idx].fontStyle = draftTextFont
                        } else {
                            let layer = TextLayer(
                                text: trimmed,
                                color: draftTextColor,
                                fontSize: draftTextSize,
                                fontStyle: draftTextFont,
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
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    ColorPicker("Symbol Color", selection: $draftStickerColor, supportsOpacity: false)
                        .font(.subheadline.weight(.semibold))

                    Text("Symbols")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: 4), spacing: AppSpacing.sm) {
                        ForEach(Self.symbolStickers, id: \.self) { symbol in
                            Button {
                                let layer = StickerLayer(
                                    content: symbol,
                                    isSymbol: true,
                                    color: draftStickerColor,
                                    size: 54,
                                    offset: .zero
                                )
                                stickerLayers.append(layer)
                                selection = .sticker(layer.id)
                                showStickerSheet = false
                            } label: {
                                Image(systemName: symbol)
                                    .font(.title2)
                                    .foregroundStyle(draftStickerColor)
                                    .frame(height: 52)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: AppRadius.md))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Emoji")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: 4), spacing: AppSpacing.sm) {
                        ForEach(Self.emojiStickers, id: \.self) { emoji in
                            Button {
                                let layer = StickerLayer(
                                    content: emoji,
                                    isSymbol: false,
                                    color: .white,
                                    size: 56,
                                    offset: .zero
                                )
                                stickerLayers.append(layer)
                                selection = .sticker(layer.id)
                                showStickerSheet = false
                            } label: {
                                Text(emoji)
                                    .font(.largeTitle)
                                    .frame(height: 52)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: AppRadius.md))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Stickers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showStickerSheet = false }
                }
            }
        }
    }

    // MARK: - Helpers

    private func openTextEditor(for layer: TextLayer) {
        editingTextID = layer.id
        draftText = layer.text
        draftTextColor = layer.color
        draftTextSize = layer.fontSize
        draftTextFont = layer.fontStyle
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

import Foundation
import WatchFaceKitCore
import SwiftUI
import UIKit

/// Default complication assignments used when a template is opened.
enum WFKFaceDefaults {
    static func complications(for template: WFKFaceTemplate) -> [WFKComplicationAssignment] {
        var assignments: [WFKComplicationAssignment] = []
        for slot in template.sortedComplicationSlots {
            let preferred: WFKComplicationKind
            switch slot.family {
            case .circular: preferred = .nowPlaying
            case .rectangular: preferred = .nowPlaying
            case .inline: preferred = .playbackStatus
            case .corner: preferred = .albumArtwork
            }
            if WFKValidationEngine.isCompatible(preferred, with: slot) {
                assignments.append(WFKComplicationAssignment(slot: slot, kind: preferred))
            } else if let fallback = WFKComplicationKind.allCases.first(where: { WFKValidationEngine.isCompatible($0, with: slot) }) {
                assignments.append(WFKComplicationAssignment(slot: slot, kind: fallback))
            }
        }
        return assignments
    }
}

/// Renders cached gallery thumbnails and editor previews with `ImageRenderer`.
/// Results are stored in a bounded `NSCache` so a lazily loaded gallery stays
/// responsive.
@MainActor
public final class WFKPreviewEngine {
    public static let shared = WFKPreviewEngine()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var generation = 0

    private init() {
        cache.countLimit = 160
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    /// Gallery preview for a template. Cached by template id, artwork presence
    /// and size.
    public func thumbnail(
        for template: WFKFaceTemplate,
        artwork: UIImage? = nil,
        artworkKey: String = "none",
        dark: Bool = true,
        size: CGSize = CGSize(width: 180, height: 216)
    ) async -> UIImage? {
        let design = WFKWatchFace(
            name: template.displayName,
            templateID: template.id,
            style: template.preview.style,
            complications: WFKFaceDefaults.complications(for: template)
        )
        return await preview(
            for: design,
            template: template,
            artwork: artwork,
            artworkKey: artworkKey,
            size: size,
            appearance: dark ? .dark : .light,
            dimmed: false
        )
    }

    public func preview(
        for design: WFKWatchFace,
        template: WFKFaceTemplate,
        artwork: UIImage?,
        artworkKey: String = "live",
        size: CGSize = CGSize(width: 220, height: 264),
        appearance: WFKPreviewAppearance = .dark,
        dimmed: Bool = false
    ) async -> UIImage? {
        let key = [
            "\(template.id)",
            "\(design.style.hashValue)",
            "\(design.complications.hashValue)",
            "\(Int(size.width))x\(Int(size.height))",
            appearance.rawValue,
            dimmed ? "dim" : "full",
            artwork == nil ? "noart" : artworkKey,
        ].joined(separator: "|") as NSString
        if let hit = cache.object(forKey: key) { return hit }
        if let running = inFlight[key as String] { return await running.value }

        let currentGeneration = generation
        let view = WFKFaceCanvasView(
            template: template,
            style: design.style,
            complications: design.complications,
            artworkImage: artwork,
            appearance: appearance,
            isDimmed: dimmed,
            useSampleData: true
        )
        .frame(width: size.width, height: size.height)

        let task = Task<UIImage?, Never> { @MainActor in
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            renderer.isOpaque = true
            return renderer.uiImage
        }
        inFlight[key as String] = task
        let image = await task.value
        inFlight.removeValue(forKey: key as String)
        if let image, currentGeneration == generation {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: key, cost: max(1, cost))
        }
        return image
    }

    /// Cancels queued renders and bumps the generation so late results are
    /// discarded. Called when the editor closes or the design changes quickly.
    public func cancelPending() {
        generation += 1
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    public func purge() {
        cancelPending()
        cache.removeAllObjects()
    }
}

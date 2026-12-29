import Foundation

/// Categories shown in the Player Animation picker. Order matches the catalog.
enum PTTransitionCategory: String, CaseIterable, Identifiable, Sendable {
    case native
    case cinematic
    case geometry
    case glass
    case expressive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .native: return String(localized: "Native & Fluid")
        case .cinematic: return String(localized: "Cinematic")
        case .geometry: return String(localized: "Geometry & Motion")
        case .glass: return String(localized: "Glass & Material")
        case .expressive: return String(localized: "Expressive")
        }
    }
}

/// The 32 selectable player transition styles. Raw values are stable
/// identifiers persisted in preferences; never rename an existing case.
enum PTTransitionStyle: String, CaseIterable, Identifiable, Sendable {
    // Native & Fluid
    case fluid
    case continuous
    case canvas
    case elevate
    case adaptive
    case liquid
    // Cinematic
    case cinematic
    case spotlight
    case horizon
    case parallax
    case focus
    case kenBurns
    // Geometry & Motion
    case morph
    case elastic
    case arc
    case cascade
    case unfold
    case orbit
    case magnetic
    case momentum
    // Glass & Material
    case glassBloom
    case refraction
    case prism
    case aurora
    case frost
    case ripple
    // Expressive
    case pulse
    case wave
    case float
    case gravity
    case shutter
    case dissolve

    static let defaultStyle: PTTransitionStyle = .fluid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fluid: return String(localized: "Fluid")
        case .continuous: return String(localized: "Continuous")
        case .canvas: return String(localized: "Canvas")
        case .elevate: return String(localized: "Elevate")
        case .adaptive: return String(localized: "Adaptive")
        case .liquid: return String(localized: "Liquid")
        case .cinematic: return String(localized: "Cinematic")
        case .spotlight: return String(localized: "Spotlight")
        case .horizon: return String(localized: "Horizon")
        case .parallax: return String(localized: "Parallax")
        case .focus: return String(localized: "Focus")
        case .kenBurns: return String(localized: "Ken Burns")
        case .morph: return String(localized: "Morph")
        case .elastic: return String(localized: "Elastic")
        case .arc: return String(localized: "Arc")
        case .cascade: return String(localized: "Cascade")
        case .unfold: return String(localized: "Unfold")
        case .orbit: return String(localized: "Orbit")
        case .magnetic: return String(localized: "Magnetic")
        case .momentum: return String(localized: "Momentum")
        case .glassBloom: return String(localized: "Glass Bloom")
        case .refraction: return String(localized: "Refraction")
        case .prism: return String(localized: "Prism")
        case .aurora: return String(localized: "Aurora")
        case .frost: return String(localized: "Frost")
        case .ripple: return String(localized: "Ripple")
        case .pulse: return String(localized: "Pulse")
        case .wave: return String(localized: "Wave")
        case .float: return String(localized: "Float")
        case .gravity: return String(localized: "Gravity")
        case .shutter: return String(localized: "Shutter")
        case .dissolve: return String(localized: "Dissolve")
        }
    }

    var detail: String {
        switch self {
        case .fluid: return String(localized: "The mini player grows into Now Playing while the artwork travels to its place.")
        case .continuous: return String(localized: "One surface changes layout while the content rearranges itself.")
        case .canvas: return String(localized: "The compact player unfolds into an album-colored canvas.")
        case .elevate: return String(localized: "The player rises above the app with growing size and depth.")
        case .adaptive: return String(localized: "Motion adapts to the mini player's size and the tab bar state.")
        case .liquid: return String(localized: "A glass surface stretches into the expanded player.")
        case .cinematic: return String(localized: "Artwork enlarges while the background gains depth and controls reveal in order.")
        case .spotlight: return String(localized: "The artwork becomes the focus while everything around it dims.")
        case .horizon: return String(localized: "A vertical lift with a horizontal reveal.")
        case .parallax: return String(localized: "Artwork, controls and background travel on separate depth layers.")
        case .focus: return String(localized: "The screen behind softens as the player comes forward.")
        case .kenBurns: return String(localized: "A restrained zoom and drift of the artwork during the transition.")
        case .morph: return String(localized: "The compact silhouette morphs into the expanded player shape.")
        case .elastic: return String(localized: "The surface stretches with spring resistance and settles exactly.")
        case .arc: return String(localized: "The artwork follows a curved path into place.")
        case .cascade: return String(localized: "Elements arrive one after another in an overlapping sequence.")
        case .unfold: return String(localized: "Expanding masks open up to show the content.")
        case .orbit: return String(localized: "The artwork swings in on a shallow orbital curve.")
        case .magnetic: return String(localized: "Content pulls toward its destination with damped motion.")
        case .momentum: return String(localized: "Motion follows the direction and speed of your gesture.")
        case .glassBloom: return String(localized: "Glass spreads outward and reveals album colors.")
        case .refraction: return String(localized: "Soft moving highlights pass over the surface.")
        case .prism: return String(localized: "Artwork colors spread across the background and gather back in.")
        case .aurora: return String(localized: "Soft color gradients develop behind the artwork.")
        case .frost: return String(localized: "A translucent layer clears as the expanded player appears.")
        case .ripple: return String(localized: "A ripple spreads from where you tapped.")
        case .pulse: return String(localized: "A small impulse comes just before the main expansion.")
        case .wave: return String(localized: "A wave-shaped edge reveals the player.")
        case .float: return String(localized: "The surface floats up with gentle depth and lands softly.")
        case .gravity: return String(localized: "The player accelerates and settles with natural weight.")
        case .shutter: return String(localized: "Panels open around the artwork and close back toward the mini player.")
        case .dissolve: return String(localized: "Artwork moves continuously while the surroundings crossfade.")
        }
    }

    var symbol: String {
        switch self {
        case .fluid: return "drop.fill"
        case .continuous: return "rectangle.stack.fill"
        case .canvas: return "photo.fill"
        case .elevate: return "square.3.layers.3d.top.filled"
        case .adaptive: return "rectangle.portrait.and.arrow.right"
        case .liquid: return "drop.circle.fill"
        case .cinematic: return "film.fill"
        case .spotlight: return "lightbulb.fill"
        case .horizon: return "sun.horizon.fill"
        case .parallax: return "square.stack.3d.up.fill"
        case .focus: return "camera.aperture"
        case .kenBurns: return "photo.on.rectangle.angled"
        case .morph: return "circle.square.fill"
        case .elastic: return "arrow.up.and.down.circle.fill"
        case .arc: return "arrow.turn.up.right"
        case .cascade: return "square.stack.3d.down.right.fill"
        case .unfold: return "rectangle.expand.vertical"
        case .orbit: return "circle.circle.fill"
        case .magnetic: return "bolt.fill"
        case .momentum: return "wind"
        case .glassBloom: return "sparkles"
        case .refraction: return "sun.max.fill"
        case .prism: return "hexagon.fill"
        case .aurora: return "moon.stars.fill"
        case .frost: return "snowflake"
        case .ripple: return "water.waves"
        case .pulse: return "waveform.path.ecg"
        case .wave: return "water.waves"
        case .float: return "arrow.up.to.line"
        case .gravity: return "arrow.down.to.line"
        case .shutter: return "rectangle.split.2x1.fill"
        case .dissolve: return "circle.lefthalf.filled"
        }
    }

    var category: PTTransitionCategory {
        switch self {
        case .fluid, .continuous, .canvas, .elevate, .adaptive, .liquid:
            return .native
        case .cinematic, .spotlight, .horizon, .parallax, .focus, .kenBurns:
            return .cinematic
        case .morph, .elastic, .arc, .cascade, .unfold, .orbit, .magnetic, .momentum:
            return .geometry
        case .glassBloom, .refraction, .prism, .aurora, .frost, .ripple:
            return .glass
        case .pulse, .wave, .float, .gravity, .shutter, .dissolve:
            return .expressive
        }
    }

    static func styles(in category: PTTransitionCategory) -> [PTTransitionStyle] {
        allCases.filter { $0.category == category }
    }
}

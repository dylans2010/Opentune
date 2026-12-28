import WatchKit

/// One place for watch haptics so every control feels the same and only public
/// WatchKit APIs are used.
enum LWHaptics {
    static func tap() {
        WKInterfaceDevice.current().play(.click)
    }

    static func success() {
        WKInterfaceDevice.current().play(.success)
    }

    static func failure() {
        WKInterfaceDevice.current().play(.failure)
    }

    static func scrubTick() {
        WKInterfaceDevice.current().play(.directionUp)
    }

    static func page() {
        WKInterfaceDevice.current().play(.directionDown)
    }
}

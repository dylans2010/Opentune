import Foundation
import WidgetKit

struct STNWidgetSnapshot: Codable, Equatable, Sendable {
    static let kind = "STN.daily"
    let title: String
    let artist: String
    let range: String
    let hue: Double
    let saturation: Double
    let brightness: Double

    static func read() -> Self? {
        guard let data = SCControlStateManager.shared.groupDefaults?.data(forKey: kind) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

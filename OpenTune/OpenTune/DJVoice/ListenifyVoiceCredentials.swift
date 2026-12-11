import Foundation

enum ListenifyVoiceCredentials {
    static let endpoint = URL(string: "https://api.fish.audio/v1/tts")
    static let catalogEndpoint = URL(string: "https://api.fish.audio/model")
    static let modelName = "s3-pro-free"

    static var apiKey: String {
        let mask = Self.mask
        let encoded = partA + partB + partC
        let bytes = encoded.enumerated().map { $0.element ^ mask[$0.offset % mask.count] }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let mask: [UInt8] = [76, 55, 110, 57, 102, 89, 45, 100, 74, 45, 118, 48, 105, 99, 51, 45, 84, 49, 109, 51, 108, 49, 110, 51]
    private static let partA: [UInt8] = [63, 92, 67, 95, 15, 42, 69, 73, 126, 85, 59, 120, 19, 18, 121, 105, 58, 90, 5, 74]
    private static let partB: [UInt8] = [54, 6, 56, 98, 117, 126, 3, 8, 14, 23, 93, 39, 28, 97, 24, 3, 61, 10, 107]
    private static let partC: [UInt8] = [25, 54, 71, 90, 64, 41, 64, 86, 10, 126, 89, 60, 8, 31, 17, 119, 16, 122]
}

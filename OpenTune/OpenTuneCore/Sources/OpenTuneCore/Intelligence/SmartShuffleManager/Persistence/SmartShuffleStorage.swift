import Foundation

public struct SmartShuffleStorage: Sendable {
    public var url: URL?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(url: URL?) {
        self.url = url
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    public func load() -> SmartShufflePortableState? {
        guard let url else { return nil }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return try? decoder.decode(SmartShufflePortableState.self, from: data)
    }

    public func save(_ state: SmartShufflePortableState) {
        guard let url else { return }
        guard let data = try? encoder.encode(state) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }
}

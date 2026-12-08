#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import OpenShareCore
import SwiftUI

actor ThirdPartyIcons {
    static let shared = ThirdPartyIcons()

    nonisolated(unsafe) private let memory: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 80
        return cache
    }()

    private var inFlight: [String: Task<CGImage?, Never>] = [:]
    private var failed: Set<String> = []

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    private static let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("OpenShare/ThirdPartyIcons", isDirectory: true)
    }()

    static func domain(for provider: OpenShareProviderID) -> String? {
        guard let service = OpenShareServiceCatalog.service(for: provider) else { return nil }
        return service.hosts.first { !$0.hasPrefix("m.") && !$0.hasPrefix("play.") && !$0.hasPrefix("itunes.") } ?? service.hosts.first
    }

    static func hasLogo(_ provider: OpenShareProviderID) -> Bool {
        provider != .file && provider.rawValue != "web" && domain(for: provider) != nil
    }

    nonisolated func cached(_ provider: OpenShareProviderID) -> CGImage? {
        memory.object(forKey: provider.rawValue as NSString)
    }

    func icon(for provider: OpenShareProviderID) async -> CGImage? {
        let key = provider.rawValue
        if let hit = memory.object(forKey: key as NSString) { return hit }
        guard !failed.contains(key), let domain = Self.domain(for: provider) else { return nil }
        if let running = inFlight[key] { return await running.value }
        let task = Task<CGImage?, Never> { [session] in
            let file = Self.directory.appendingPathComponent("\(key).png")
            if let data = try? Data(contentsOf: file), let image = Self.decode(data) { return image }
            var components = URLComponents(string: "https://www.google.com/s2/favicons")
            components?.queryItems = [URLQueryItem(name: "domain", value: domain), URLQueryItem(name: "sz", value: "256")]
            guard let url = components?.url,
                  let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = Self.decode(data), image.width >= 32 else { return nil }
            try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return image
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            memory.setObject(image, forKey: key as NSString)
        } else {
            failed.insert(key)
        }
        return image
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        var best: CGImage?
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            if image.width > (best?.width ?? 0) { best = image }
        }
        return best
    }
}

struct ThirdPartyIconView: View {
    let provider: OpenShareProviderID
    var size: CGFloat = 32

    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image = image ?? ThirdPartyIcons.shared.cached(provider) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 0.62, height: size * 0.62)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
                    .frame(width: size, height: size)
                    .background(provider.osBrandColor.opacity(0.14), in: Circle())
                    .overlay(Circle().strokeBorder(provider.osBrandColor.opacity(0.22), lineWidth: 0.5))
                    .transition(.opacity)
            } else {
                Image(systemName: provider.osSymbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(provider.osBrandColor)
                    .frame(width: size, height: size)
                    .background(provider.osBrandColor.opacity(0.14), in: Circle())
                    .overlay(Circle().strokeBorder(provider.osBrandColor.opacity(0.22), lineWidth: 0.5))
            }
        }
        .animation(.easeOut(duration: 0.2), value: image != nil)
        .task(id: provider) {
            guard ThirdPartyIcons.hasLogo(provider), image == nil else { return }
            image = await ThirdPartyIcons.shared.icon(for: provider)
        }
        .accessibilityHidden(true)
    }
}
#endif

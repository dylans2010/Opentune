import Foundation
import SwiftUI
import UIKit

/// Resolves a watch model identifier and loads its real product image from
/// AppleDB (https://github.com/littlebyteorg/appledb/blob/main/API.md).
/// Images are cached in memory and on disk so the card renders instantly on
/// later launches.
enum LCWWatchDeviceResolver {
    private static let simulatorNames: [String: String] = [
        "apple watch se 3 (40mm)": "Watch7,13",
        "apple watch se 3 (44mm)": "Watch7,14",
        "apple watch se 3 (40mm) cellular": "Watch7,15",
        "apple watch se 3 (44mm) cellular": "Watch7,16",
    ]

    /// Hardware identifiers look like `Watch7,14`. Simulators report `arm64`,
    /// so their device name is mapped to the matching hardware identifier.
    static func identifier(modelIdentifier: String?, deviceName: String) -> String? {
        if let model = modelIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           model.range(of: #"^Watch\d+,\d+$"#, options: .regularExpression) != nil {
            return model
        }
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = simulatorNames[name] {
            return exact
        }
        // "Apple Watch SE 3 (44mm) GPS + Cellular" and similar names.
        if name.contains("apple watch se 3"), name.contains("44mm") {
            return name.contains("cellular") || name.contains("gps + cellular") ? "Watch7,16" : "Watch7,14"
        }
        if name.contains("apple watch se 3"), name.contains("40mm") {
            return name.contains("cellular") || name.contains("gps + cellular") ? "Watch7,15" : "Watch7,13"
        }
        return nil
    }
}

@MainActor
final class LCWWatchDeviceImageLoader: ObservableObject {
    static let shared = LCWWatchDeviceImageLoader()

    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    @Published private(set) var image: UIImage?
    @Published private(set) var phase: Phase = .idle

    private static let memory = NSCache<NSString, UIImage>()
    private var currentIdentifier: String?
    private var task: Task<Void, Never>?

    private struct DeviceResponse: Decodable {
        struct ColorEntry: Decodable {
            let name: String?
        }
        let imageKey: String?
        let colors: [ColorEntry]?
    }

    private static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("OpenTune/WatchDeviceImages", isDirectory: true)
    }

    private static func cacheFile(for identifier: String) -> URL {
        cacheDirectory.appendingPathComponent("\(identifier.replacingOccurrences(of: ",", with: "_")).png")
    }

    func load(identifier: String?) {
        guard let identifier, !identifier.isEmpty else {
            task?.cancel()
            currentIdentifier = nil
            image = nil
            phase = .failed
            return
        }
        if currentIdentifier == identifier, phase == .loading || phase == .loaded {
            return
        }
        currentIdentifier = identifier
        task?.cancel()

        if let cached = Self.memory.object(forKey: identifier as NSString) {
            image = cached
            phase = .loaded
            return
        }
        let file = Self.cacheFile(for: identifier)
        if let data = try? Data(contentsOf: file), let diskImage = UIImage(data: data) {
            Self.memory.setObject(diskImage, forKey: identifier as NSString)
            image = diskImage
            phase = .loaded
            return
        }

        image = nil
        phase = .loading
        task = Task { [weak self] in
            let loaded = await Self.fetchImage(identifier: identifier)
            guard !Task.isCancelled else { return }
            guard let self, self.currentIdentifier == identifier else { return }
            if let loaded {
                Self.memory.setObject(loaded, forKey: identifier as NSString)
                self.image = loaded
                self.phase = .loaded
            } else {
                self.phase = .failed
            }
        }
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Listenify/1.0 (Apple Watch device image)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, image/png, image/*", forHTTPHeaderField: "Accept")
        return request
    }

    private static func fetchImage(identifier: String) async -> UIImage? {
        guard let encodedID = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let apiURL = URL(string: "https://api.appledb.dev/device/\(encodedID).json") else {
            return nil
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request(apiURL))
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let device = try? JSONDecoder().decode(DeviceResponse.self, from: data),
                  let imageKey = device.imageKey, !imageKey.isEmpty else {
                return nil
            }
            let colorNames = (device.colors ?? []).compactMap { $0.name }.filter { !$0.isEmpty }
            let candidates = colorNames.isEmpty ? ["Midnight"] : colorNames
            for color in candidates {
                guard let encodedColor = color.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let imageURL = URL(string: "https://img.appledb.dev/device@256/\(imageKey)/\(encodedColor).png") else {
                    continue
                }
                let (imageData, imageResponse) = try await URLSession.shared.data(for: request(imageURL))
                guard let imageHTTP = imageResponse as? HTTPURLResponse, (200..<300).contains(imageHTTP.statusCode),
                      let image = UIImage(data: imageData) else {
                    continue
                }
                let directory = cacheDirectory
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? imageData.write(to: cacheFile(for: identifier), options: .atomic)
                return image
            }
        } catch {
            NSLog("WSE_DEVICE_IMAGE failed id=%@ error=%@", identifier, String(describing: error))
        }
        return nil
    }
}

/// Renders the real Apple Watch product image for the paired device. The image
/// keeps its natural aspect ratio without tinting or symbol replacement.
struct LCWWatchDeviceImageView: View {
    let modelIdentifier: String?
    let deviceName: String
    var height: CGFloat = 72

    @StateObject private var loader = LCWWatchDeviceImageLoader.shared

    private var resolvedIdentifier: String? {
        LCWWatchDeviceResolver.identifier(modelIdentifier: modelIdentifier, deviceName: deviceName)
    }

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
            } else if loader.phase == .loading {
                ProgressView()
                    .controlSize(.small)
                    .tint(AppTheme.accent)
            } else {
                Image(systemName: "applewatch")
                    .font(.system(size: height * 0.58, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
            }
        }
        .frame(width: height * 0.76, height: height)
        .clipped()
        .onAppear { loader.load(identifier: resolvedIdentifier) }
        .onChange(of: resolvedIdentifier) { _, newValue in
            loader.load(identifier: newValue)
        }
        .accessibilityHidden(true)
    }
}

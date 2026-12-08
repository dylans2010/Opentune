import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreImage)
import CoreImage
#endif

public enum QRCodeCorrectionLevel: String, Sendable, Hashable, CaseIterable {
    case low = "L"
    case medium = "M"
    case quartile = "Q"
    case high = "H"
}

public struct QRCodeOptions: Sendable, Hashable {
    public var correctionLevel: QRCodeCorrectionLevel
    public var targetDimension: Double
    public var quietZoneModules: Int

    public init(
        correctionLevel: QRCodeCorrectionLevel = .medium,
        targetDimension: Double = 512,
        quietZoneModules: Int = 2
    ) {
        self.correctionLevel = correctionLevel
        self.targetDimension = max(64, targetDimension)
        self.quietZoneModules = max(0, quietZoneModules)
    }
}

public enum QRCodeGenerator: Sendable {
    public static let defaultBaseURL = URL(string: "https://opentune.app/social")!

    public static func sharedPlaylistURL(
        sessionId: String,
        joinCode: String? = nil,
        baseURL: URL = defaultBaseURL
    ) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("session").appendingPathComponent(sessionId), resolvingAgainstBaseURL: false)
        if let joinCode, !joinCode.isEmpty {
            components?.queryItems = [URLQueryItem(name: "code", value: joinCode)]
        }
        return components?.url ?? baseURL.appendingPathComponent("session").appendingPathComponent(sessionId)
    }

    public static func playlistURL(
        playlistId: String,
        shareToken: String? = nil,
        baseURL: URL = defaultBaseURL
    ) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("playlist").appendingPathComponent(playlistId), resolvingAgainstBaseURL: false)
        if let shareToken, !shareToken.isEmpty {
            components?.queryItems = [URLQueryItem(name: "token", value: shareToken)]
        }
        return components?.url ?? baseURL.appendingPathComponent("playlist").appendingPathComponent(playlistId)
    }

    public static func profileURL(
        username: String,
        baseURL: URL = defaultBaseURL
    ) -> URL {
        let cleaned = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return baseURL.appendingPathComponent("u").appendingPathComponent(cleaned)
    }

    public static func invitationURL(
        invitation: SocialInvitation,
        baseURL: URL = defaultBaseURL
    ) -> URL {
        var components = URLComponents(
            url: baseURL
                .appendingPathComponent("invite")
                .appendingPathComponent(invitation.kind.rawValue)
                .appendingPathComponent(invitation.targetId),
            resolvingAgainstBaseURL: false
        )
        var items: [URLQueryItem] = [URLQueryItem(name: "id", value: invitation.id)]
        if let token = invitation.token, !token.isEmpty {
            items.append(URLQueryItem(name: "token", value: token))
        }
        components?.queryItems = items
        return components?.url ?? baseURL.appendingPathComponent("invite").appendingPathComponent(invitation.id)
    }

    #if canImport(CoreImage) && canImport(CoreGraphics)
    public static func generate(
        from string: String,
        options: QRCodeOptions = QRCodeOptions()
    ) -> CGImage? {
        guard !string.isEmpty, let payload = string.data(using: .utf8) else {
            return nil
        }

        guard let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(payload, forKey: "inputMessage")
        filter.setValue(options.correctionLevel.rawValue, forKey: "inputCorrectionLevel")

        guard let rawOutput = filter.outputImage else {
            return nil
        }

        let extent = rawOutput.extent.integral
        guard extent.width > 0, extent.height > 0 else {
            return nil
        }

        let quietZone = CGFloat(options.quietZoneModules)
        let paddedExtent = CGRect(
            x: extent.origin.x - quietZone,
            y: extent.origin.y - quietZone,
            width: extent.width + quietZone * 2,
            height: extent.height + quietZone * 2
        )

        let whiteBackground = CIImage(color: .white).cropped(to: paddedExtent)
        let composited = rawOutput.composited(over: whiteBackground)

        let targetSize = CGFloat(options.targetDimension)
        let scaleX = targetSize / paddedExtent.width
        let scaleY = targetSize / paddedExtent.height
        let scale = max(1.0, min(scaleX, scaleY))

        let scaledImage = composited
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(scaledImage, from: scaledImage.extent)
    }

    public static func generate(
        from url: URL,
        options: QRCodeOptions = QRCodeOptions()
    ) -> CGImage? {
        generate(from: url.absoluteString, options: options)
    }

    public static func generateForSharedPlaylist(
        sessionId: String,
        joinCode: String? = nil,
        baseURL: URL = defaultBaseURL,
        options: QRCodeOptions = QRCodeOptions()
    ) -> CGImage? {
        generate(from: sharedPlaylistURL(sessionId: sessionId, joinCode: joinCode, baseURL: baseURL), options: options)
    }

    public static func generateForPlaylist(
        playlistId: String,
        shareToken: String? = nil,
        baseURL: URL = defaultBaseURL,
        options: QRCodeOptions = QRCodeOptions()
    ) -> CGImage? {
        generate(from: playlistURL(playlistId: playlistId, shareToken: shareToken, baseURL: baseURL), options: options)
    }

    public static func generateForProfile(
        username: String,
        baseURL: URL = defaultBaseURL,
        options: QRCodeOptions = QRCodeOptions()
    ) -> CGImage? {
        generate(from: profileURL(username: username, baseURL: baseURL), options: options)
    }

    public static func generateForInvitation(
        invitation: SocialInvitation,
        baseURL: URL = defaultBaseURL,
        options: QRCodeOptions = QRCodeOptions()
    ) -> CGImage? {
        generate(from: invitationURL(invitation: invitation, baseURL: baseURL), options: options)
    }
    #endif
}

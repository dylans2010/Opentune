#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct FeatureNeedsAccountView: View {
    public let featureName: String
    public let systemImage: String
    public let detailText: String?

    @State private var showingAccountBoard = false

    public init(
        featureName: String,
        systemImage: String = "person.crop.circle.badge.plus",
        detailText: String? = nil
    ) {
        self.featureName = featureName
        self.systemImage = systemImage
        self.detailText = detailText
    }

    public nonisolated static func title(for featureName: String) -> String {
        "\(featureName) needs you to have a Listenify account."
    }

    public nonisolated static func defaultDetailText(for featureName: String) -> String {
        "Sign in or create an Listenify account to use \(featureName). You can keep listening to your local library without an account."
    }

    private static let internalSymbolNames: [String: String] = [
        "person.crop.circle": "person.crop.circle.badge.music.fill",
        "person.crop.circle.fill": "person.crop.circle.badge.music.fill",
        "person.crop.circle.badge.plus": "person.crop.circle.badge.music.fill",
        "person.2": "music.on.person",
        "person.2.fill": "music.on.person",
        "person.3.fill": "music.on.person"
    ]

    private var symbolImage: Image {
        #if os(iOS)
        if let internalName = Self.internalSymbolNames[systemImage],
           let glyphs = Bundle(path: "/System/Library/CoreServices/CoreGlyphsPrivate.bundle"),
           UIImage(named: internalName, in: glyphs, with: nil) != nil {
            return Image(_internalSystemName: internalName)
        }
        #endif
        return Image(systemName: systemImage)
    }

    private var resolvedDetailText: String {
        if let detailText, !detailText.isEmpty {
            return detailText
        }
        return Self.defaultDetailText(for: featureName)
    }

    public var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 24)

            symbolImage
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(.tint)
                .padding(20)
                .background(.regularMaterial, in: Circle())

            VStack(spacing: 10) {
                Text(Self.title(for: featureName))
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)

                Text(resolvedDetailText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 380)

            Button {
                showingAccountBoard = true
            } label: {
                Text("Sign In or Create Account")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)

            Spacer(minLength: 24)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showingAccountBoard) {
            OpenTuneAccountBoard(featureContext: featureName)
        }
    }
}

public struct OpenAuthGate<Content: View>: View {
    @EnvironmentObject private var authManager: OpenAuthManager

    public let featureName: String
    public let systemImage: String
    public let detailText: String?
    private let content: () -> Content

    public init(
        featureName: String,
        systemImage: String = "person.crop.circle.badge.plus",
        detailText: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.featureName = featureName
        self.systemImage = systemImage
        self.detailText = detailText
        self.content = content
    }

    public var body: some View {
        if authManager.isAuthenticated {
            content()
        } else {
            FeatureNeedsAccountView(
                featureName: featureName,
                systemImage: systemImage,
                detailText: detailText
            )
        }
    }
}
#endif

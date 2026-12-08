import SwiftUI

public struct AESettingsPlatformContainer<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        #if os(macOS)
        ScrollView {
            content
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.vertical, 8)
        }
        #else
        content
        #endif
    }
}

public enum AESettingsPlatform {
    public static var supportsExclusiveHardwareAccess: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    public static var supportsHeadTracking: Bool {
        #if os(iOS) || os(macOS)
        true
        #else
        false
        #endif
    }
}

import SwiftUI

/// Platform-specific chrome for the settings hierarchy.
///
/// iOS uses a grouped list inside the host's navigation stack; macOS uses the same sections in a
/// scrollable form with a wider content column. The section content is shared, so there is exactly
/// one implementation of every control.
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

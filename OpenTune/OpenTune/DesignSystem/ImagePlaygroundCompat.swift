import SwiftUI

/// Reads the Image Playground capability on iOS 18.1 and later.
/// Earlier iOS 18 releases report `false`, so the entry point stays hidden.
struct ImagePlaygroundSupport<Content: View>: View {
    @ViewBuilder var content: (Bool) -> Content

    var body: some View {
        if #available(iOS 18.1, *) {
            ImagePlaygroundSupportBridge(content: content)
        } else {
            content(false)
        }
    }
}

@available(iOS 18.1, *)
private struct ImagePlaygroundSupportBridge<Content: View>: View {
    @Environment(\.supportsImagePlayground) private var supportsImagePlayground
    @ViewBuilder var content: (Bool) -> Content

    var body: some View {
        content(supportsImagePlayground)
    }
}

/// Presents the system Image Playground sheet on iOS 18.1 and later.
struct ImagePlaygroundSheetModifier: ViewModifier {
    @Binding var isPresented: Bool
    let onCompletion: (URL) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.1, *) {
            content.imagePlaygroundSheet(isPresented: $isPresented, onCompletion: onCompletion)
        } else {
            content
        }
    }
}

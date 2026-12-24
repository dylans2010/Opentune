import AdKit
import SwiftUI

/// Separate presentation host so AdKit's full-screen cover does not share the
/// root view's modifier chain with the existing video full-screen cover.
struct AdKitPresentationHostView: View {
    var body: some View {
        ZStack {
            Color.clear
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .akAdPresentationHost()
    }
}

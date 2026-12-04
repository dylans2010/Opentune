import SwiftUI

// The iOS 26 SDK replaced `Section(_:content:footer:)` with
// `Section(content:header:footer:)`. Existing views use the old
// title + content + footer form, so this shim keeps those call sites
// source-compatible without touching every view.

extension Section where Parent == Text, Content: View, Footer: View {
    init(
        _ titleKey: LocalizedStringKey,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(content: content, header: { Text(titleKey) }, footer: footer)
    }
}

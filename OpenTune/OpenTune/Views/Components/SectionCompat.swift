import SwiftUI

extension Section where Parent == Text, Content: View, Footer: View {
    init(
        _ titleKey: LocalizedStringKey,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(content: content, header: { Text(titleKey) }, footer: footer)
    }
}

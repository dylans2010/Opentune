// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

struct IntroSkipButton: View {
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency

    let label: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, 4)
                .foregroundStyle(.white)
        }
        .introButtonStyle(prominent: false, reducesTransparency: reducesTransparency)
        .controlSize(.regular)
        .environment(\.colorScheme, .dark)
        .accessibilityHint(Text("Skips the welcome and opens the app.", bundle: .module))
    }
}

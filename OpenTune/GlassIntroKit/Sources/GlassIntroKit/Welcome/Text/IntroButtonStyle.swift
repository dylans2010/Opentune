// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

extension View {
    func introButtonStyle(prominent: Bool, reducesTransparency: Bool) -> some View {
        modifier(IntroButtonStyleModifier(prominent: prominent, flattensGlass: reducesTransparency))
    }
}

private struct IntroButtonStyleModifier: ViewModifier {
    let prominent: Bool
    let flattensGlass: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, visionOS 26.0, *), !flattensGlass {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

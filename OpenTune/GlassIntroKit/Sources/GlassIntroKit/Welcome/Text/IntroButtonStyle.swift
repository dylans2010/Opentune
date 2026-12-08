// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

extension View {
    @ViewBuilder
    func introButtonStyle(prominent: Bool, reducesTransparency: Bool) -> some View {
        switch (prominent, reducesTransparency) {
        case (true, false):
            buttonStyle(.glassProminent)
        case (true, true):
            buttonStyle(.borderedProminent)
        case (false, false):
            buttonStyle(.glass)
        case (false, true):
            buttonStyle(.bordered)
        }
    }
}

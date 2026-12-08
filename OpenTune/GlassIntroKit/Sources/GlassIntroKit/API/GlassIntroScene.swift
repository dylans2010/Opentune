// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated public struct GlassIntroScene: Sendable {
    public enum Shape: CaseIterable, Hashable, Sendable {
        case cube
        case sphere
        case ring
        case capsule
        case cylinder
    }

    public struct Motion: Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            case turntable
            case tumble
            case float
            case still
        }

        let kind: Kind
        let speed: Double

        public static let turntable = Motion(kind: .turntable, speed: 0.32)
        public static func turntable(speed: Double) -> Motion {
            Motion(kind: .turntable, speed: speed)
        }
        public static let tumble = Motion(kind: .tumble, speed: 0.45)
        public static let float = Motion(kind: .float, speed: 0.22)
        public static let still = Motion(kind: .still, speed: 0)
    }

    public var shape: Shape
    public var color: Color
    public var motion: Motion
    public var revealsRendering: Bool
    public var isDraggable: Bool

    public init(
        shape: Shape = .cube,
        color: Color = Color(red: 0.91, green: 0.90, blue: 0.88),
        motion: Motion = .turntable,
        revealsRendering: Bool = true,
        isDraggable: Bool = true
    ) {
        self.shape = shape
        self.color = color
        self.motion = motion
        self.revealsRendering = revealsRendering
        self.isDraggable = isDraggable
    }
}

// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import Foundation

public struct GlassIntroStorage {
    public let defaults: UserDefaults
    public let key: String

    public init(defaults: UserDefaults = .standard, key: String = "GlassIntro.hasSeenWelcome") {
        self.defaults = defaults
        self.key = key
    }

    public static var standard: GlassIntroStorage {
        GlassIntroStorage()
    }

    public var hasSeenWelcome: Bool {
        get { defaults.bool(forKey: key) }
        nonmutating set { defaults.set(newValue, forKey: key) }
    }
}

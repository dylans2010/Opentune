// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

public struct GlassIntro {
    public enum WelcomeSchedule: Sendable {
        case firstLaunchOnly
        case everyLaunch
        case never
    }

    public enum Opening: Sendable {
        case mark
        case stage
    }

    public var appName: String
    public var mark: GlassIntroMark
    public var pages: [GlassIntroPage]
    public var finale: [String]
    public var startTitle: Text
    public var startButton: Text
    public var continueButton: Text
    public var showsSkipButton: Bool
    public var skipButton: Text
    public var tint: Color
    public var background: Color
    public var welcome: WelcomeSchedule
    public var opening: Opening
    public var playsLaunchAnimation: Bool
    public var storage: GlassIntroStorage
    public var onEvent: (@MainActor (GlassIntroEvent) -> Void)?

    public init(
        appName: String,
        mark: GlassIntroMark = .standard,
        pages: [GlassIntroPage],
        finale: [String]? = nil,
        startTitle: Text? = nil,
        startButton: Text? = nil,
        continueButton: Text? = nil,
        showsSkipButton: Bool = true,
        skipButton: Text? = nil,
        tint: Color = .accentColor,
        background: Color = GlassIntro.defaultBackground,
        welcome: WelcomeSchedule = .firstLaunchOnly,
        opening: Opening = .mark,
        playsLaunchAnimation: Bool = true,
        storage: GlassIntroStorage = .standard
    ) {
        self.appName = appName
        self.mark = mark
        self.pages = pages
        self.finale = finale ?? Self.defaultFinale(appName: appName)
        self.startTitle = startTitle ?? Text("Let's Begin", bundle: .module)
        self.startButton = startButton ?? Text("Get Started", bundle: .module)
        self.continueButton = continueButton ?? Text("Continue", bundle: .module)
        self.showsSkipButton = showsSkipButton
        self.skipButton = skipButton ?? Text("Skip", bundle: .module)
        self.tint = tint
        self.background = background
        self.welcome = welcome
        self.opening = opening
        self.playsLaunchAnimation = playsLaunchAnimation
        self.storage = storage
    }

    public static var defaultBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    public static func resetWelcome(storage: GlassIntroStorage = .standard) {
        storage.hasSeenWelcome = false
    }

    nonisolated static func defaultFinale(appName: String) -> [String] {
        ["Welcome", "to", appName]
    }

    var isWelcomePending: Bool {
        guard !pages.isEmpty else {
            return false
        }
        switch welcome {
        case .firstLaunchOnly:
            return !storage.hasSeenWelcome
        case .everyLaunch:
            return true
        case .never:
            return false
        }
    }
}

import XCTest

/// Verifies every Library layout style renders by launching the app with
/// `-library.layoutStyle` / `-library.tab` argument-domain overrides
/// (UserDefaults argument domain beats AppStorage) and attaching a
/// screenshot per style. The view publishes its effective style via the
/// `library-layout-<rawValue>` accessibility identifier, which the test
/// reads back to prove the override took effect.
final class LibraryLayoutUITests: XCTestCase {
    private let styles: [(name: String, raw: String)] = [
        ("List", "list"), ("Compact List", "compactList"), ("Dense List", "denseList"),
        ("Large List", "largeList"), ("XL List", "bigList"), ("Circle List", "circleList"),
        ("Mini Grid", "miniGrid"), ("Tiny Grid", "tinyGrid"), ("Compact Grid", "compactGrid"),
        ("Gallery Grid", "galleryGrid"), ("Grid", "grid"), ("Sharp Grid", "sharpGrid"),
        ("Rounded Grid", "roundedGrid"), ("Poster Grid", "posterGrid"),
        ("Showcase Grid", "showcaseGrid"), ("Framed Grid", "framedGrid"),
        ("Large Grid", "largeGrid"), ("Circle Grid", "circleGrid"),
        ("Circle Compact", "circleCompactGrid"), ("Circle Large", "circleLargeGrid"),
    ]

    private func renderedStyle(in app: XCUIApplication) -> String {
        for style in styles {
            if app.descendants(matching: .any)["library-layout-\(style.raw)"].exists {
                return style.raw
            }
        }
        return "none"
    }

    func testAllLayoutStylesRender() throws {
        let app = XCUIApplication()

        addUIInterruptionMonitor(withDescription: "System permission alerts") { alert in
            for label in ["Allow", "Allow While Using App", "OK", "Continue"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        var mismatches: [String] = []

        for style in styles {
            app.launchArguments = ["-library.layoutStyle", style.raw, "-library.tab", "Songs"]
            app.launch()
            sleep(4)
            if app.state != .runningForeground {
                app.activate()
                sleep(3)
            }

            let rendered = renderedStyle(in: app)
            print("LAYOUT-TEST requested=\(style.raw) rendered=\(rendered)")
            if rendered != style.raw {
                mismatches.append("\(style.raw) -> \(rendered)")
            }

            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "layout-\(style.name.replacingOccurrences(of: " ", with: "-"))"
            attachment.lifetime = .keepAlways
            add(attachment)

            app.terminate()
        }

        XCTAssertTrue(mismatches.isEmpty, "Styles that did not render as requested: \(mismatches)")
    }
}

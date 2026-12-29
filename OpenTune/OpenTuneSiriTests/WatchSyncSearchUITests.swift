import XCTest

/// Drives the real Search tab on the iPhone simulator: types a song query,
/// waits for live catalogue results, opens the song's menu and adds it to the
/// Library. Used to seed real songs before testing Watch sync.
final class WatchSyncSearchUITests: XCTestCase {
    /// Taps through every "What's New" sheet so they do not cover the pairing
    /// screen during simulator validation.
    func testDismissWhatsNewSheets() throws {
        let app = XCUIApplication()
        app.launch()
        sleep(4)
        for _ in 0..<20 {
            let button = app.buttons.matching(identifier: "Continue").firstMatch
            if button.waitForExistence(timeout: 1), button.isHittable {
                button.tap()
                sleep(1)
            } else {
                sleep(1)
            }
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSearchAndAddSongsToLibrary() throws {
        let app = XCUIApplication()
        app.launch()

        addUIInterruptionMonitor(withDescription: "System permission alerts") { alert in
            for label in ["Allow", "Allow While Using App", "OK", "Continue", "Not Now"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        // Dismiss onboarding or welcome sheets if present. Some pages expose
        // more than one Continue button, so take the first hittable match.
        for _ in 0..<12 {
            var tapped = false
            for label in ["Not Now", "Maybe Later", "Skip", "Get Started", "Continue"] {
                let matches = app.buttons.matching(identifier: label)
                for index in 0..<min(matches.count, 3) {
                    let button = matches.element(boundBy: index)
                    if button.exists && button.isHittable {
                        button.tap()
                        tapped = true
                        usleep(600_000)
                        break
                    }
                }
                if tapped { break }
            }
            if !tapped { break }
        }

        let searchTab = app.tabBars.buttons["Search"]
        if !searchTab.waitForExistence(timeout: 10) {
            let iconTab = app.tabBars.buttons["magnifyingglass"]
            XCTAssertTrue(iconTab.waitForExistence(timeout: 10), "Search tab not found")
            iconTab.tap()
        } else {
            searchTab.tap()
        }

        let queries = [
            "Stick Talk Future",
            "Where Ya At Future",
            "Commas Future",
            "March Madness Future",
            "SICKO MODE Travis Scott",
            "God's Plan Drake",
        ]

        // Dismiss any "What's New" or feature tour sheet that appears on top of
        // the tabs (for example "What's New with Search").
        func dismissTopSheets() {
            for _ in 0..<6 {
                let matches = app.buttons.matching(identifier: "Continue")
                var tapped = false
                for index in 0..<min(matches.count, 3) {
                    let button = matches.element(boundBy: index)
                    if button.exists && button.isHittable {
                        button.tap()
                        usleep(700_000)
                        tapped = true
                        break
                    }
                }
                if !tapped { break }
            }
        }
        sleep(2)
        dismissTopSheets()
        sleep(1)
        dismissTopSheets()

        sleep(3)
        var added = 0
        for query in queries {
            let field = app.searchFields.firstMatch
            guard field.waitForExistence(timeout: 10) else {
                XCTFail("Search field not found")
                return
            }
            field.tap()
            sleep(2)
            if !app.keyboards.firstMatch.exists {
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                sleep(2)
            }
            let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40)
            field.typeText(deletes + query + "\n")
            sleep(6)

            let top = app.buttons["search-top-result"]
            if top.waitForExistence(timeout: 8) {
                top.press(forDuration: 1.2)
                let add = app.buttons["Add to Library"]
                if add.waitForExistence(timeout: 3) {
                    add.tap()
                    added += 1
                    print("WATCHSYNC_UI added via top result: \(query)")
                    sleep(1)
                    continue
                }
                // Dismiss any menu that opened without the expected entry.
                app.tap()
            }

            // Fall back to the first song row in the results list.
            let songCell = app.cells.containing(NSPredicate(format: "label CONTAINS[c] 'Song'")).firstMatch
            if songCell.waitForExistence(timeout: 4) {
                songCell.press(forDuration: 1.2)
                let add = app.buttons["Add to Library"]
                if add.waitForExistence(timeout: 3) {
                    add.tap()
                    added += 1
                    print("WATCHSYNC_UI added via row: \(query)")
                    sleep(1)
                } else {
                    app.tap()
                }
            }
        }
        print("WATCHSYNC_UI totalAdded=\(added)")
        XCTAssertGreaterThan(added, 0, "No songs were added from Search")
        XCTAssertEqual(app.state, .runningForeground, "App must stay alive")
    }
}

import XCTest

/// Drives the Generate Playlist dictation flow through the real UI on device.
/// The microphone button used to crash the app; this test taps it, lets
/// dictation run, stops it, and asserts the app is still alive afterwards.
final class DictationFlowUITests: XCTestCase {
    func testGeneratePlaylistDictationDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launch()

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

        let searchTab = app.tabBars.buttons["magnifyingglass"]
        XCTAssertTrue(searchTab.waitForExistence(timeout: 15), "Search tab not found")
        searchTab.tap()

        let generateButton = app.buttons["Generate Playlist"]
        XCTAssertTrue(generateButton.waitForExistence(timeout: 10), "Generate Playlist button not found")
        generateButton.tap()

        let micButton = app.buttons["Dictate prompt"]
        XCTAssertTrue(micButton.waitForExistence(timeout: 10), "Dictate prompt button not found")
        micButton.tap()

        // Let dictation run — permission prompts and recognizer startup happen here.
        sleep(8)

        // Stop dictation if the button is still in the recording state.
        let stopButton = app.buttons["Stop dictation"]
        if stopButton.waitForExistence(timeout: 2) {
            stopButton.tap()
        } else if micButton.exists {
            micButton.tap()
        }
        sleep(2)

        XCTAssertEqual(app.state, .runningForeground, "App died during dictation")
    }
}

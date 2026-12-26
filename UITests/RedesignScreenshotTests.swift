import XCTest

/// Build 58: one picture of each redesigned screen (Liquid Glass controls, OpenArt artwork), dark
/// and light, for the owner's review. It checks only that each screen opens; the pictures are the result.
final class RedesignScreenshotTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = true; executionTimeAllowance = 900 }

    /// Main screens by `--screen`, sheets by `--sheet` (any `Session.Sheet` raw value).
    private let screens = ["projects", "grid", "jam", "mixer", "settings"]
    private let sheets = ["assistant", "aiComposer", "beatMachine", "studioMix", "backing", "restyle", "rhythmTrainer", "lyrics", "whatsNew", "gettingStarted", "palettes", "export"]

    @MainActor func testCaptureRedesignScreens() {
        for appearance in ["dark", "light"] {
            for screen in screens { capture(name: "\(screen)-\(appearance)", args: ["--screen", screen], appearance: appearance) }
            for sheet in sheets { capture(name: "\(sheet)-\(appearance)", args: ["--sheet", sheet], appearance: appearance) }
        }
    }

    @MainActor private func capture(name: String, args: [String], appearance: String) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--ai-fixture", "--project-store-id", UUID().uuidString, "--appearance", appearance,
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"] + args
        app.keepLogQuiet(); app.launch()
        guard app.buttons["perform.transport"].waitForExistence(timeout: 30) else {
            XCTFail("The app did not open for \(name)"); return
        }
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Redesign58-" + name
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
    }
}

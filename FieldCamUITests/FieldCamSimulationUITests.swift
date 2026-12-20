import XCTest

/// End-to-end UI test for the signed Simulator build.
/// Launches FieldCam in Simulator Mode, drives the deterministic sensor channel through the
/// camera HUD, takes a photo through the real capture pipeline, and checks library/detail/tab navigation.
final class FieldCamSimulationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FIELDCAM_SIMULATION"] = "1"
        app.launchEnvironment["FIELDCAM_SIM_SCENARIO"] = "walk"
        app.launchEnvironment["FIELDCAM_SIM_SEED"] = "24680"
        app.launchEnvironment["FIELDCAM_SIM_RATE"] = "20"
        app.launchEnvironment["FIELDCAM_SIM_LAT"] = "10.7769"
        app.launchEnvironment["FIELDCAM_SIM_LON"] = "106.7009"
        app.launchEnvironment["FIELDCAM_SIM_NOISE"] = "1.0"
        app.launch()
    }

    override func tearDownWithError() throws {
        if app.state != .notRunning {
            app.terminate()
        }
    }

    func testSimulatedSensorChannelCaptureFlow() throws {
        // 1. Camera screen shows the simulated feed through the real capture UI.
        let modeLine = require([
            app.staticTexts["camera.modeLine"],
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "SIMULATED", "PHOTO")).firstMatch,
        ], "simulated camera mode line", timeout: 60)
        XCTAssertTrue(modeLine.label.contains("SIMULATED"), "Simulator Mode should be active, got: \(modeLine.label)")

        let feedBadge = require([
            app.staticTexts["hud.streamBadge"],
            app.staticTexts["LIVE SIM FEED"],
        ], "live simulated feed badge", timeout: 30)
        XCTAssertEqual(feedBadge.label, "LIVE SIM FEED")

        let location = require([
            app.staticTexts["hud.location"],
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "10.77", ", 106.70")).firstMatch,
        ], "simulated GPS HUD value", timeout: 20)
        let heading = require([
            app.staticTexts["hud.heading"],
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "HDG ")).firstMatch,
        ], "simulated heading HUD value", timeout: 20)
        let motion = require([
            app.staticTexts["hud.motion"],
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "ACC ")).firstMatch,
        ], "simulated motion HUD value", timeout: 20)
        XCTAssertFalse(location.label.isEmpty)
        XCTAssertFalse(heading.label.isEmpty)
        XCTAssertFalse(motion.label.isEmpty)

        // The stream is live, not a one-shot static placeholder.
        let firstLocation = location.label
        Thread.sleep(forTimeInterval: 2.0)
        XCTAssertNotEqual(firstLocation, location.label, "Simulated GPS channel should update live")
        attachScreenshot("01-camera-simulated-feed")

        // 2. Shutter runs the real simulated-photo and ZIP packaging pipeline.
        let shutter = require([
            app.buttons["camera.shutter"],
            app.buttons["Take photo"],
        ], "camera shutter", timeout: 20)
        shutter.tap()
        let savedToast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo saved as ZIP")).firstMatch
        XCTAssertTrue(savedToast.waitForExistence(timeout: 60), "Simulated photo should be packaged and saved")
        attachScreenshot("02-photo-saved")

        // 3. Library shows the simulated capture.
        let openLibrary = require([
            app.buttons["camera.openLibrary"],
            app.buttons["Open capture library"],
        ], "open capture library button", timeout: 20)
        openLibrary.tap()
        XCTAssertTrue(app.staticTexts["CAPTURE ARCHIVE"].waitForExistence(timeout: 30), "Library should render")
        XCTAssertTrue(app.staticTexts["1 capture"].waitForExistence(timeout: 20), "One capture should be stored")
        attachScreenshot("03-library")

        // 4. Open the capture detail and check the simulated badge.
        let card = require([
            app.buttons["library.captureCard"],
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Open capture ")).firstMatch,
        ], "capture card", timeout: 20)
        for _ in 0..<3 where !card.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(card.isHittable, "Capture card should be reachable")
        card.tap()
        XCTAssertTrue(app.navigationBars["Capture"].waitForExistence(timeout: 30), "Capture detail should open")
        XCTAssertTrue(app.staticTexts["SIMULATED"].firstMatch.waitForExistence(timeout: 20), "Detail should show the simulated badge")
        attachScreenshot("04-capture-overview")

        // Go back to the library using the navigation bar.
        app.navigationBars["Capture"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["CAPTURE ARCHIVE"].waitForExistence(timeout: 20), "Back should return to the library")

        // 5. The tab bar is a live navigation surface; reach Settings -> Simulation Lab.
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 20), "Settings tab should exist")
        settingsTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 20), "Settings tab should open")
        attachScreenshot("05-settings")

        let openLab = require([
            app.buttons["settings.openSimulationLab"],
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Open Simulation Lab")).firstMatch,
        ], "Open Simulation Lab link", timeout: 20)
        for _ in 0..<6 where !openLab.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(openLab.isHittable, "Simulation Lab link should be reachable")
        openLab.tap()
        XCTAssertTrue(app.navigationBars["Simulation Lab"].waitForExistence(timeout: 20), "Simulation Lab should open")
        XCTAssertTrue(app.staticTexts["LIVE SIMULATED SENSOR FEED"].waitForExistence(timeout: 20), "Simulation Lab feed should render")
        let seedLine = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Walking loop", "seed")).firstMatch
        XCTAssertTrue(seedLine.waitForExistence(timeout: 20), "Simulation Lab should show the running simulation")
        let seedDigits = seedLine.label.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        XCTAssertTrue(seedDigits.contains("24680"), "Launch channel should configure seed 24680, got: \(seedLine.label)")
        attachScreenshot("06-simulation-lab")
    }

    /// Waits for the first candidate that exists, preferring the earlier (identifier-based) query.
    private func waitForAny(_ candidates: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for candidate in candidates where candidate.exists {
                return candidate
            }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return nil
    }

    private func require(_ candidates: [XCUIElement], _ description: String, timeout: TimeInterval) -> XCUIElement {
        if let found = waitForAny(candidates, timeout: timeout) {
            return found
        }
        attachDiagnostics("missing-\(description.replacingOccurrences(of: " ", with: "-"))")
        XCTFail("Missing UI element: \(description). See the attached hierarchy/screenshot.")
        return candidates[0]
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachDiagnostics(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "\(name)-screenshot"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "\(name)-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }
}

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
        let modeLine = app.staticTexts["camera.modeLine"]
        XCTAssertTrue(modeLine.waitForExistence(timeout: 60), "Camera should launch")
        XCTAssertTrue(modeLine.label.contains("SIMULATED"), "Simulator Mode should be active, got: \(modeLine.label)")

        let feedBadge = app.staticTexts["hud.streamBadge"]
        XCTAssertTrue(feedBadge.waitForExistence(timeout: 30), "Live HUD should appear")
        XCTAssertEqual(feedBadge.label, "LIVE SIM FEED")

        let location = app.staticTexts["hud.location"]
        let heading = app.staticTexts["hud.heading"]
        let motion = app.staticTexts["hud.motion"]
        XCTAssertTrue(location.waitForExistence(timeout: 20), "GPS channel should produce coordinates")
        XCTAssertTrue(heading.waitForExistence(timeout: 20), "Heading channel should produce attitude")
        XCTAssertTrue(motion.waitForExistence(timeout: 20), "Motion channel should produce samples")
        XCTAssertFalse(location.label.isEmpty)
        XCTAssertFalse(heading.label.isEmpty)
        XCTAssertFalse(motion.label.isEmpty)

        // The stream is live, not a one-shot static placeholder.
        let firstLocation = location.label
        Thread.sleep(forTimeInterval: 2.0)
        XCTAssertNotEqual(firstLocation, location.label, "Simulated GPS channel should update live")
        attachScreenshot("01-camera-simulated-feed")

        // 2. Shutter runs the real simulated-photo and ZIP packaging pipeline.
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 20), "Shutter should be available")
        shutter.tap()
        let savedToast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo saved as ZIP")).firstMatch
        XCTAssertTrue(savedToast.waitForExistence(timeout: 60), "Simulated photo should be packaged and saved")
        attachScreenshot("02-photo-saved")

        // 3. Library shows the simulated capture.
        let openLibrary = app.buttons["camera.openLibrary"]
        XCTAssertTrue(openLibrary.waitForExistence(timeout: 20))
        openLibrary.tap()
        XCTAssertTrue(app.staticTexts["CAPTURE ARCHIVE"].waitForExistence(timeout: 30), "Library should render")
        XCTAssertTrue(app.staticTexts["1 capture"].waitForExistence(timeout: 20), "One capture should be stored")
        XCTAssertTrue(app.staticTexts["SIM"].firstMatch.waitForExistence(timeout: 20), "Capture should be tagged simulated")
        attachScreenshot("03-library")

        // 4. Open the capture detail and check the simulated badge.
        let card = app.buttons["library.captureCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Capture card should exist")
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

        let openLab = app.buttons["settings.openSimulationLab"]
        XCTAssertTrue(openLab.waitForExistence(timeout: 20), "Simulation Lab link should exist")
        for _ in 0..<6 where !openLab.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(openLab.isHittable, "Simulation Lab link should be reachable")
        openLab.tap()
        XCTAssertTrue(app.navigationBars["Simulation Lab"].waitForExistence(timeout: 20), "Simulation Lab should open")
        XCTAssertTrue(app.staticTexts["LIVE SIMULATED SENSOR FEED"].waitForExistence(timeout: 20), "Simulation Lab feed should render")
        let seedLine = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "seed 24680")).firstMatch
        XCTAssertTrue(seedLine.waitForExistence(timeout: 20), "Launch channel should configure the generator seed")
        attachScreenshot("06-simulation-lab")
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

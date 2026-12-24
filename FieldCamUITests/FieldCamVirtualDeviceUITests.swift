import XCTest

/// End-to-end UI test for the separate FieldCamVirtualDevice app.
/// The production FieldCam target has no simulation mode: this target supplies virtual camera,
/// location, motion and permission devices behind the same device-facing APIs the real app uses.
/// The test captures through the app's real capture pipeline and checks library/detail/navigation.
final class FieldCamVirtualDeviceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "com.fieldcam.app.virtual")
        app.launchEnvironment["FIELDCAM_VDEV_SCENARIO"] = "walk"
        app.launchEnvironment["FIELDCAM_VDEV_SEED"] = "24680"
        app.launchEnvironment["FIELDCAM_VDEV_RATE"] = "20"
        app.launchEnvironment["FIELDCAM_VDEV_LAT"] = "10.7769"
        app.launchEnvironment["FIELDCAM_VDEV_LON"] = "106.7009"
        app.launchEnvironment["FIELDCAM_VDEV_NOISE"] = "1.0"
        app.launch()
    }

    override func tearDownWithError() throws {
        if app.state != .notRunning {
            app.terminate()
        }
    }

    func testVirtualDeviceCaptureFlow() throws {
        // 1. Camera screen shows the virtual-device feed through the normal capture UI.
        let modeLine = require([
            app.staticTexts["camera.modeLine"],
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "SIMULATED", "PHOTO")).firstMatch,
        ], "simulated camera mode line", timeout: 60)
        XCTAssertTrue(modeLine.label.contains("SIMULATED"), "Virtual device provenance should be shown, got: \(modeLine.label)")

        let feedBadge = require([
            app.staticTexts["hud.streamBadge"],
            app.staticTexts["LIVE SIM FEED"],
        ], "live simulated feed badge", timeout: 30)
        XCTAssertEqual(feedBadge.label, "LIVE SIM FEED")

        let location = require([
            app.staticTexts["hud.location"],
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "10.77", ", 106.70")).firstMatch,
        ], "virtual GPS HUD value", timeout: 20)
        let heading = require([
            app.staticTexts["hud.heading"],
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "HDG ")).firstMatch,
        ], "virtual heading HUD value", timeout: 20)
        let motion = require([
            app.staticTexts["hud.motion"],
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "ACC ")).firstMatch,
        ], "virtual motion HUD value", timeout: 20)
        XCTAssertFalse(location.label.isEmpty)
        XCTAssertFalse(heading.label.isEmpty)
        XCTAssertFalse(motion.label.isEmpty)

        // The stream is live, not a one-shot static placeholder.
        let firstLocation = location.label
        Thread.sleep(forTimeInterval: 2.0)
        XCTAssertNotEqual(firstLocation, location.label, "Virtual GPS channel should update live")
        // The Photo/Video slider is on the camera screen (not inside the controls sheet) and
        // switches the live mode both ways without creating extra captures.
        let modeSlider = app.descendants(matching: .any)["camera.modeSlider"]
        XCTAssertTrue(modeSlider.waitForExistence(timeout: 20), "Photo/Video mode slider should be on the camera screen")
        XCTAssertTrue(modeSlider.isHittable, "Photo/Video mode slider should be tappable")
        XCTAssertEqual(modeSlider.value as? String, "Photo")
        modeSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["VIDEO · SIMULATED"].waitForExistence(timeout: 10), "Tapping the slider should enter Video mode")
        modeSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["PHOTO · SIMULATED"].waitForExistence(timeout: 10), "Tapping the slider back should return to Photo mode")
        attachScreenshot("01-camera-simulated-feed")

        // 2. Shutter runs the app's photo and ZIP packaging pipeline.
        let shutter = require([
            app.buttons["camera.shutter"],
            app.buttons["Take photo"],
        ], "camera shutter", timeout: 20)
        shutter.tap()
        let savedToast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo saved as ZIP")).firstMatch
        XCTAssertTrue(savedToast.waitForExistence(timeout: 60), "Virtual-device photo should be packaged and saved")
        attachScreenshot("02-photo-saved")

        // 3. Library shows the capture produced from virtual devices.
        let openLibrary = require([
            app.buttons["camera.openLibrary"],
            app.buttons["Open capture library"],
        ], "open capture library button", timeout: 20)
        openLibrary.tap()
        XCTAssertTrue(app.staticTexts["CAPTURE ARCHIVE"].waitForExistence(timeout: 30), "Library should render")
        XCTAssertTrue(app.staticTexts["1 capture"].waitForExistence(timeout: 20), "One capture should be stored")
        attachScreenshot("03-library")

        // 4. Open the capture detail and check the provenance badge.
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
        XCTAssertTrue(app.staticTexts["SIMULATED"].firstMatch.waitForExistence(timeout: 20), "Detail should show the simulated provenance badge")
        attachScreenshot("04-capture-overview")

        // Go back to the library using the navigation bar.
        app.navigationBars["Capture"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["CAPTURE ARCHIVE"].waitForExistence(timeout: 20), "Back should return to the library")

        // 5. The production Settings surface identifies the virtual device and has no simulation UI.
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 20), "Settings tab should exist")
        settingsTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 20), "Settings tab should open")
        XCTAssertFalse(app.buttons["settings.openSimulationLab"].exists, "The app must not embed a simulation lab")
        XCTAssertFalse(app.staticTexts["Simulation Lab"].exists, "The app must not embed a simulation lab")
        attachScreenshot("05-settings")

        let deviceModel = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "iPhone 12 Pro Max")).firstMatch
        for _ in 0..<8 where !deviceModel.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(deviceModel.waitForExistence(timeout: 20), "Settings should identify the virtual device")
        XCTAssertTrue(deviceModel.isHittable, "The virtual-device About row should be visible after scrolling")
        attachScreenshot("06-virtual-device-about")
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

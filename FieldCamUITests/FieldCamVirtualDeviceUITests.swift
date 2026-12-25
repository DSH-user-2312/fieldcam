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
        app.launchEnvironment["FIELDCAM_DISABLE_CRASH_PROMPT"] = "1"
        app.launchEnvironment["FIELDCAM_VDEV_SEED"] = "24680"
        app.launchEnvironment["FIELDCAM_VDEV_RATE"] = "20"
        app.launchEnvironment["FIELDCAM_VDEV_LAT"] = "10.7769"
        app.launchEnvironment["FIELDCAM_VDEV_LON"] = "106.7009"
        app.launchEnvironment["FIELDCAM_VDEV_NOISE"] = "1.0"
    }

    override func tearDownWithError() throws {
        if app.state != .notRunning {
            app.terminate()
        }
    }

    func testVirtualDeviceCaptureFlow() throws {
        launchApp()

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
        enableEstimatedSpeedAndCheckHUD()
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
        checkAltitudeAnalysis()

        // Capture detail is a navigation destination in the portrait-only Library flow. Even with
        // a physical simulator rotation and system orientation lock off it must stay upright.
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.0)
        waitForPortrait(app.windows.firstMatch)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.5)

        // 4b. The Share with Data Overlay picker offers the photo-only camera fields and
        // can render them together with the telemetry fields.
        checkRenderedPhotoCameraFields()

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

    /// Enables the opt-in pedometer-based speed estimate and checks that the HUD identifies
    /// its source separately from GPS. This also makes the saved capture include velocity sidecars.
    private func enableEstimatedSpeedAndCheckHUD() {
        let menu = app.buttons["camera.controlsMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "Camera controls menu should exist")
        menu.tap()
        XCTAssertTrue(app.navigationBars["FieldCam Controls"].waitForExistence(timeout: 20), "FieldCam Controls should open")
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Est. speed")).firstMatch
        for _ in 0..<4 where !tile.isHittable { app.swipeUp() }
        XCTAssertTrue(tile.isHittable, "Est. speed toggle should be reachable")
        tile.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Est. speed, On")).firstMatch.waitForExistence(timeout: 10),
                      "Est. speed should toggle on")
        app.navigationBars["FieldCam Controls"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 20), "Done should return to the camera")

        let estimated = app.staticTexts["hud.estimatedSpeed"]
        XCTAssertTrue(estimated.waitForExistence(timeout: 20), "HUD should show the independent estimated speed")
        let described = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "PEDOMETER", "m/s")
        let expecting = XCTNSPredicateExpectation(predicate: described, object: estimated)
        XCTAssertEqual(XCTWaiter().wait(for: [expecting], timeout: 20), .completed,
                       "Estimated speed HUD should identify the pedometer source and show m/s")
        XCTAssertTrue(estimated.label.contains("WALK/RUN"), "Pedometer estimate should be labeled walking/running, not general velocity")
        let gpsSpeed = app.staticTexts["hud.gpsSpeed"]
        XCTAssertTrue(gpsSpeed.waitForExistence(timeout: 10), "GPS speed should remain a separate HUD reading")
        XCTAssertTrue(gpsSpeed.label.hasPrefix("GPS speed"), "GPS speed should have its own source label: \(gpsSpeed.label)")
    }

    /// Opens the burned-in overlay picker for the photo and verifies the new camera fields.
    private func checkRenderedPhotoCameraFields() {
        let open = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Share with Data Overlay")).firstMatch
        for _ in 0..<3 where !open.isHittable { app.swipeUp() }
        XCTAssertTrue(open.isHittable, "Share with Data Overlay should be reachable on the photo detail")
        open.tap()
        XCTAssertTrue(app.navigationBars["Share with Data"].waitForExistence(timeout: 20), "Rendered overlay picker should open")

        for title in ["Camera & lens", "Zoom", "Aperture", "Focal length", "Shutter speed", "ISO"] {
            let field = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            for _ in 0..<5 where !field.isHittable { app.swipeUp() }
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Photo overlay should offer the \(title) camera field")
            XCTAssertTrue(field.isHittable, "The \(title) camera field should be visible in the picker")
        }

        let render = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Render & Share Photo")).firstMatch
        for _ in 0..<3 where !render.isHittable { app.swipeUp() }
        XCTAssertTrue(render.isHittable, "The photo render button should be reachable after scrolling the camera fields")
        render.tap()
        XCTAssertTrue(app.buttons["renderedShare.saveToPhotos"].waitForExistence(timeout: 60),
                      "Rendering the photo with camera fields should finish")
        XCTAssertTrue(app.descendants(matching: .any)["renderedShare.preview"].waitForExistence(timeout: 20),
                      "The rendered photo preview should appear")
        attachScreenshot("09-rendered-photo-camera-fields")

        app.navigationBars["Share with Data"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Capture"].waitForExistence(timeout: 20), "Done should return to capture detail")
    }

    /// Runs the optional phase-1 altitude reconstruction from the detail screen and verifies that
    /// the UI reports the persisted result. The simulator validator checks the derived files.
    private func checkAltitudeAnalysis() {
        let tab = app.buttons["detail.tab.analysis"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "Capture detail should offer the altitude analysis tab")
        for _ in 0..<4 where !tab.isHittable { app.swipeUp() }
        XCTAssertTrue(tab.isHittable, "The altitude analysis tab should be reachable")
        tab.tap()

        let run = app.buttons["analysis.runAltitude"]
        XCTAssertTrue(run.waitForExistence(timeout: 20), "Altitude analysis should offer a run action")
        for _ in 0..<3 where !run.isHittable { app.swipeUp() }
        XCTAssertTrue(run.isHittable, "The altitude analysis run button should be hittable")
        XCTAssertFalse(app.staticTexts["analysis.result"].exists, "A fresh capture should not show an altitude result before analysis")
        run.tap()

        XCTAssertTrue(app.staticTexts["analysis.result"].waitForExistence(timeout: 60),
                      "Altitude fusion should complete and show its reconstructed-altitude result")
        XCTAssertTrue(app.staticTexts["analysis.result"].label.contains("Reconstructed altitude"),
                      "The analysis result heading should identify the reconstructed altitude")
        attachScreenshot("04b-altitude-analysis")

        let overview = app.buttons["detail.tab.overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 10), "Overview tab should remain reachable after analysis")
        for _ in 0..<6 where !overview.isHittable { app.swipeDown() }
        XCTAssertTrue(overview.isHittable, "The Overview tab should be reachable after the result appears")
        overview.tap()
        // Restore the top-of-page scroll position expected by the subsequent Share with Data checks.
        for _ in 0..<6 { app.swipeDown() }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(app.staticTexts["SIMULATED"].firstMatch.waitForExistence(timeout: 20),
                      "Overview should return after the altitude analysis completes")
    }

    /// The Simulator cannot generate CoreMotion rotation. The virtual target maps this launch
    /// environment value through the same interface-orientation request path as a real turn.
    func testLandscapeControlsStayCompact() throws {
        launchApp(orientation: "landscapeLeft")
        _ = require([
            app.staticTexts["camera.modeLine"],
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "SIMULATED")).firstMatch,
        ], "simulated camera mode line", timeout: 60)

        waitForLandscape(app.windows.firstMatch)
        let window = app.windows.firstMatch
        let shutter = require([
            app.buttons["camera.shutter"],
            app.buttons["Take photo"],
        ], "landscape camera shutter", timeout: 20)
        let modeSlider = app.descendants(matching: .any)["camera.modeSlider"]
        XCTAssertTrue(modeSlider.waitForExistence(timeout: 20), "Landscape rail should include the Photo/Video slider")
        XCTAssertTrue(modeSlider.isHittable, "Landscape Photo/Video slider should remain hittable")
        let zoomOne = app.buttons["Zoom 1 times"].firstMatch
        XCTAssertTrue(zoomOne.waitForExistence(timeout: 20), "Landscape rail should include the zoom chips")
        XCTAssertTrue(zoomOne.isHittable, "Landscape zoom chips should remain hittable")

        // The lower controls are one horizontal rail rather than three stacked rows.
        XCTAssertLessThan(abs(modeSlider.frame.midY - zoomOne.frame.midY), 24,
                          "Zoom chips and Photo/Video slider should share one landscape row")
        XCTAssertLessThan(shutter.frame.midX, window.frame.width * 0.22,
                          "Landscape-left shutter should stay on the left charging-port edge")
        XCTAssertFalse(shutter.frame.intersects(modeSlider.frame),
                       "Shutter must not cover the landscape control rail")

        // Opening exposure compensation must not restore the old nearly full-width bar.
        let exposureButton = app.buttons["camera.exposureButton"]
        XCTAssertTrue(exposureButton.waitForExistence(timeout: 20), "Exposure button should exist")
        exposureButton.tap()
        let exposureSlider = app.sliders.firstMatch
        XCTAssertTrue(exposureSlider.waitForExistence(timeout: 5), "Exposure slider should appear")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertLessThan(exposureSlider.frame.width, 280,
                          "Landscape exposure slider should have a compact control width")
        XCTAssertFalse(shutter.frame.intersects(exposureSlider.frame),
                       "Exposure control must not overlap the charging-port shutter in landscape")
        attachScreenshot("07-landscape-compact-left")

        // Only Camera is gravity-driven. Leaving the landscape camera for Library or Settings
        // must force portrait, even though the virtual orientation input remains landscape.
        let openLibrary = require([
            app.buttons["camera.openLibrary"],
            app.buttons["Open capture library"],
        ], "open capture library from landscape", timeout: 20)
        openLibrary.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 20), "Library should open from landscape camera")
        waitForPortrait(app.windows.firstMatch)
        attachScreenshot("07b-library-portrait")
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 20), "Settings tab should be present from Library")
        settingsTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 20), "Settings should open")
        waitForPortrait(app.windows.firstMatch)
        let cameraTab = app.tabBars.buttons["Camera"]
        XCTAssertTrue(cameraTab.waitForExistence(timeout: 20), "Camera tab should be reachable from Settings")
        cameraTab.tap()
        waitForLandscape(app.windows.firstMatch)

        // Rotate the other way: the shutter follows the charging port to the trailing edge.
        app.terminate()
        app.launchEnvironment["FIELDCAM_VDEV_ORIENTATION"] = "landscapeRight"
        app.launch()
        _ = require([
            app.staticTexts["camera.modeLine"],
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "SIMULATED")).firstMatch,
        ], "simulated camera mode line", timeout: 60)
        waitForLandscape(app.windows.firstMatch)
        let rightWindow = app.windows.firstMatch
        let rightShutter = require([
            app.buttons["camera.shutter"],
            app.buttons["Take photo"],
        ], "landscape-right camera shutter", timeout: 20)
        XCTAssertGreaterThan(rightShutter.frame.midX, rightWindow.frame.width * 0.78,
                              "Landscape-right shutter should stay on the right charging-port edge")
        attachScreenshot("08-landscape-compact-right")
    }

    private func launchApp(orientation: String? = nil) {
        if let orientation {
            app.launchEnvironment["FIELDCAM_VDEV_ORIENTATION"] = orientation
        }
        app.launch()
    }

    private func waitForLandscape(_ window: XCUIElement) {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && window.frame.width <= window.frame.height {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertGreaterThan(window.frame.width, window.frame.height,
                             "Virtual orientation override should rotate the camera interface into landscape")
    }

    private func waitForPortrait(_ window: XCUIElement) {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && window.frame.width > window.frame.height {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertLessThanOrEqual(window.frame.width, window.frame.height,
                                 "Library, Settings and capture detail must remain portrait even while the camera orientation input is landscape")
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

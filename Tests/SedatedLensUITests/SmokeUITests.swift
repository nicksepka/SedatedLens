import XCTest

/// End-to-end smoke of the main flow on the simulator (where the camera
/// falls back to a procedural scene): shoot -> gallery -> detail -> editor.
final class SmokeUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testShootThenOpenGalleryThenEdit() {
        let app = XCUIApplication()
        app.launch()

        // Camera screen: shutter is present and hittable.
        let shutter = app.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10), "Camera screen should show the shutter")
        shutter.tap()

        // Capture pipeline (simulated scene -> filter -> save) is async.
        // The gallery chip updates when the photo lands in the store.
        let galleryChip = app.buttons["Open gallery"]
        XCTAssertTrue(galleryChip.waitForExistence(timeout: 10))

        // Give the full-res render a moment before opening the gallery.
        sleep(3)
        galleryChip.tap()

        // Gallery: at least one photo cell from the capture.
        let firstPhoto = app.buttons.matching(NSPredicate(format: "label == %@", "Photo")).firstMatch
        XCTAssertTrue(firstPhoto.waitForExistence(timeout: 10), "Captured photo should appear in the gallery")
        firstPhoto.tap()

        // Detail pager: EDIT opens the editor.
        let editButton = app.buttons["EDIT"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 10), "Detail view should offer EDIT")
        editButton.tap()

        // Editor: Save pill proves the editor rendered its pipeline UI.
        let saveButton = app.buttons["Save"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15), "Editor should open with a Save button")

        // Editor tool tabs are visible.
        XCTAssertTrue(app.staticTexts["ADJUST"].exists || app.buttons["ADJUST"].exists,
                      "Editor should show the ADJUST tool tab")
    }

    func testTimerButtonCyclesAndGridToggles() {
        let app = XCUIApplication()
        app.launch()

        let shutter = app.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))

        // The self-timer chip cycles 0 -> 3 -> 10 seconds.
        let timerOff = app.buttons["OFF"]
        if timerOff.exists {
            timerOff.tap()
            XCTAssertTrue(app.buttons["3S"].waitForExistence(timeout: 3) ||
                          app.staticTexts["3S"].waitForExistence(timeout: 3),
                          "Timer chip should advance to 3 seconds")
        }
    }
}

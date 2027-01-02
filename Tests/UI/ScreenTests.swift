import XCTest

final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-seedRoll", "-look", "porch", "-reel", "VHS", "-pickedBody", "YES"]
        app.launch()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = board.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// `up` is up for a standing wheel, and left for one lying flat.
    private func roll(_ wheel: XCUIElement, up: Bool, flat: Bool = false) {
        func spot(_ t: CGFloat) -> XCUICoordinate {
            wheel.coordinate(withNormalizedOffset: flat ? CGVector(dx: t, dy: 0.5) : CGVector(dx: 0.5, dy: t))
        }
        spot(up ? 0.85 : 0.15).press(forDuration: 0.05, thenDragTo: spot(up ? 0.35 : 0.65), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    func testCameraScreen() {
        XCTAssertTrue(element("Take photo").waitForExistence(timeout: 10))
        snap("1 portrait")
        let names = ["Take photo", "Gallery", "Look", "Exposure", "Lens", "Flash", "Controls", "Manual controls"]
        let places = names.map { element($0).frame }
        for name in names { XCTAssertTrue(element(name).isHittable, "\(name) should be reachable") }

        let wheel = element("Exposure")
        roll(wheel, up: true)
        snap("2 exposure scale")
        let raised = wheel.value as? String ?? ""
        XCTAssertTrue(raised.hasPrefix("+"), "rolling up should brighten, got \(raised)")
        roll(wheel, up: false)
        roll(wheel, up: false)
        XCTAssertTrue((wheel.value as? String ?? "").hasPrefix("-"), "rolling down should darken")
        let look = element("Look")
        let before = look.value as? String
        roll(look, up: true, flat: true)
        XCTAssertNotEqual(before, look.value as? String)

        // Turning the phone leaves every control where it was.
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        XCTAssertLessThan(app.frame.width, app.frame.height, "the camera screen stays put")
        for (name, old) in zip(names, places) {
            let now = element(name).frame
            XCTAssertEqual(now.midX, old.midX, accuracy: 1, name)
            XCTAssertEqual(now.midY, old.midY, accuracy: 1, name)
        }
        roll(wheel, up: true)
        snap("3 landscape")
        element("Manual controls").tap()
        XCTAssertTrue(element("ISO setting").waitForExistence(timeout: 2))
        element("ISO setting").tap()
        sleep(1)
        XCTAssertTrue(element("ISO").exists, "the right wheel should follow the chosen setting")
        snap("C manual landscape")
        element("Controls").tap()
        sleep(1)
        XCTAssertTrue(element("Settings").isHittable && element("Video mode").isHittable)
        snap("D tray landscape")
        element("Controls").tap()
        XCUIDevice.shared.orientation = .landscapeRight
        sleep(1)
        roll(look, up: false, flat: true)
        snap("4 landscape other side")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        snap("E manual")
        element("Manual controls").tap()

        let lens = element("Lens")
        for _ in 0..<4 where lens.value as? String != "Selfie" { lens.tap() }
        XCTAssertEqual(lens.value as? String, "Selfie")
        element("Flash").tap()
        sleep(1)
        XCTAssertEqual(element("Flash").value as? String, "torch")
        snap("5 selfie light")
        element("Flash").tap()
        element("Controls").tap()
        sleep(1)
        snap("F tray")
        element("Video mode").tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if board.buttons["Allow"].waitForExistence(timeout: 3) { board.buttons["Allow"].tap() }
        XCTAssertTrue(element("Record video").waitForExistence(timeout: 3))
        for reel in ["Clean", "VHS", "Super 8", "MiniDV", "Tube TV"] { XCTAssertTrue(element("\(reel) video").isHittable, reel) }
        sleep(1)
        snap("M video tray")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        XCTAssertTrue(element("Tube TV video").isHittable && element("Settings").isHittable && element("Photo mode").isHittable)
        snap("N video tray landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        element("Controls").tap()
        XCTAssertTrue(element("Tape wear setting").waitForExistence(timeout: 2))
        let style = element("Video style")
        XCTAssertEqual(style.value as? String, "VHS")
        roll(style, up: true, flat: true)
        XCTAssertNotEqual(style.value as? String, "VHS", "the top wheel should change the style")
        snap("O style wheel")
        element("Controls").tap()
        sleep(1)
        element("Super 8 video").tap()
        element("Controls").tap()
        XCTAssertEqual(style.value as? String, "Super 8")
        XCTAssertTrue(element("Film wear setting").waitForExistence(timeout: 2))
        sleep(1)
        snap("A video")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        snap("B video landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        element("Controls").tap()
        element("Settings").tap()
        sleep(1)
        snap("6 settings")
        element("Choose your camera").tap()
        XCTAssertTrue(element("Pick Up").waitForExistence(timeout: 3))
        sleep(1)
        snap("G picker")
        // Each tap brings the next card into view.
        for name in ["Lagoon", "Chalk", "Plum", "Moss"] {
            app.buttons[name].tap()
            sleep(1)
        }
        sleep(1)
        snap("H moss")
        element("Pick Up").tap()
        app.buttons["Done"].tap()
        sleep(1)
        snap("I moss camera")
    }

    func testLab() {
        element("Gallery").tap()
        let photo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        snap("7 gallery")
        photo.tap()
        XCTAssertTrue(app.buttons["Save a copy to Photos"].waitForExistence(timeout: 5))
        // The camera screen behind has buttons with the same names.
        let bayou = app.buttons.matching(identifier: "Bayou").allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(bayou)
        bayou?.tap()
        sleep(2)
        snap("8 lab")
        app.buttons["Save a copy to Photos"].tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if board.buttons["Allow"].waitForExistence(timeout: 5) { board.buttons["Allow"].tap() }
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 10), "the copy should reach Photos")
        app.buttons["Color"].tap()
        let warmth = element("Warmth")
        XCTAssertTrue(warmth.waitForExistence(timeout: 2))
        roll(warmth, up: true, flat: true)
        XCTAssertNotEqual(warmth.value as? String, "0")
        sleep(1)
        snap("J lab colour")
        app.buttons["Crop"].tap()
        sleep(1)
        snap("K lab crop")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "the gallery turns with the phone")
        snap("9 lab landscape")
        XCTAssertLessThanOrEqual(element("Keep changes").frame.maxY, app.frame.maxY, "the tick should fit sideways")
        element("Keep changes").tap()
        app.buttons["Camera"].tap()
        sleep(2)
        XCTAssertLessThan(app.frame.width, app.frame.height, "the camera screen stands upright again")
        snap("L back from gallery")
    }
}

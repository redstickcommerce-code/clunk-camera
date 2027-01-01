import XCTest

final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-seedRoll", "-look", "porch"]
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

    private func roll(_ wheel: XCUIElement, up: Bool) {
        let a = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.85 : 0.15))
        let b = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.25 : 0.75))
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    func testCameraScreen() {
        let exposure = element("Exposure")
        XCTAssertTrue(element("Take photo").waitForExistence(timeout: 10))
        snap("1 portrait")

        let wheel = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Exposure' AND value != nil AND value != ''")).firstMatch
        XCTAssertTrue(exposure.exists && wheel.exists)
        roll(wheel, up: true)
        let raised = wheel.value as? String ?? ""
        XCTAssertTrue(raised.hasPrefix("+"), "rolling up should brighten, got \(raised)")
        roll(wheel, up: false)
        roll(wheel, up: false)
        XCTAssertTrue((wheel.value as? String ?? "").hasPrefix("-"), "rolling down should darken")
        let look = element("Look")
        let before = look.value as? String
        roll(look, up: true)
        XCTAssertNotEqual(before, look.value as? String)
        element("Manual controls").tap()
        snap("2 manual")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "screen should turn")
        for name in ["Take photo", "Gallery", "Settings", "Look", "Manual controls"] {
            XCTAssertTrue(element(name).isHittable, "\(name) should be reachable sideways")
        }
        let middle = app.frame.midX
        XCTAssertLessThan(element("Look").frame.maxX, middle)
        XCTAssertGreaterThan(element("Take photo").frame.minX, middle)
        // The lens and selfie buttons sit in the middle of the picture.
        let lens = element("1 times lens").frame, selfie = element("Switch to selfie camera").frame
        XCTAssertEqual((lens.minX + selfie.maxX) / 2, middle, accuracy: 20, "picture should be centred")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Exposure'")).firstMatch.isHittable,
                      "the chosen setting should be in view after turning")
        snap("3 landscape")
        XCUIDevice.shared.orientation = .landscapeRight
        sleep(1)
        snap("4 landscape other side")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        element("Switch to selfie camera").tap()
        XCTAssertTrue(element("Switch to back camera").waitForExistence(timeout: 2))
        element("Flash, off").tap()
        sleep(1)
        snap("5 selfie light")
        element("Flash, torch").tap()
        element("Video mode").tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if board.buttons["Allow"].waitForExistence(timeout: 3) { board.buttons["Allow"].tap() }
        XCTAssertTrue(element("Record video").waitForExistence(timeout: 3))
        XCTAssertTrue(element("VHS filter").isHittable)
        snap("A video")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        XCTAssertTrue(element("Video mode").isHittable && element("Record video").isHittable)
        snap("B video landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        element("Settings").tap()
        sleep(1)
        snap("6 settings")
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
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        snap("9 lab landscape")
    }
}

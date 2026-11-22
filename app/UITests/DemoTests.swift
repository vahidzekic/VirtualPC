import XCTest

final class DemoTests: XCTestCase {
    func testCreateAndStart() throws {
        let app = XCUIApplication()
        app.launch()
        if ProcessInfo.processInfo.environment["LANDSCAPE"] == "1" {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(2)
            print("ORIENT after L: \(XCUIDevice.shared.orientation.rawValue) window \(app.windows.firstMatch.frame)")
            if app.windows.firstMatch.frame.width < app.windows.firstMatch.frame.height {
                XCUIDevice.shared.orientation = .landscapeRight
                sleep(2)
                print("ORIENT after R: \(XCUIDevice.shared.orientation.rawValue) window \(app.windows.firstMatch.frame)")
            }
        }
        let t0 = Date()
        print("WINDOW \(app.windows.firstMatch.frame.size)")
        sleep(1)
        let pred = NSPredicate(format: "label CONTAINS[c] 'add' OR label CONTAINS[c] 'dodaj' OR identifier == 'plus' OR label == 'plus'")
        let plus = app.buttons.matching(pred).firstMatch
        if !plus.waitForExistence(timeout: 5) { print("TREE\n" + app.debugDescription) }
        plus.tap()
        let napravi = app.buttons["Napravi"]
        XCTAssertTrue(napravi.waitForExistence(timeout: 5))
        napravi.tap()
        let row = app.staticTexts["Novi VM"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let pokreni = app.buttons["Pokreni"]
        XCTAssertTrue(pokreni.waitForExistence(timeout: 5))
        print("TIMING open-detail: \(Date().timeIntervalSince(t0))s")
        pokreni.tap()
        for i in 0..<app.navigationBars.count { print("NAVBAR \(app.navigationBars.element(boundBy: i).frame)") }
        print("WINDOW-NOW \(app.windows.firstMatch.frame)")
        sleep(3)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT"] ?? "/tmp/shot.png"))
        print("TIMING total: \(Date().timeIntervalSince(t0))s")
    }
}

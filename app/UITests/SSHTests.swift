import XCTest

final class SSHTests: XCTestCase {
    func testUbuntuSSH() throws {
        let app = XCUIApplication()
        app.launch()
        sleep(1)
        let pred = NSPredicate(format: "label CONTAINS[c] 'add' OR label CONTAINS[c] 'dodaj' OR identifier == 'plus' OR label == 'plus'")
        app.buttons.matching(pred).firstMatch.tap()
        let tpl = app.buttons["Šablon: Ubuntu Server sa SSH-om"]
        XCTAssertTrue(tpl.waitForExistence(timeout: 5))
        tpl.tap()
        app.buttons["Napravi"].tap()
        let row = app.staticTexts["Ubuntu Server"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let ssh = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ssh -p'")).firstMatch
        XCTAssertTrue(ssh.waitForExistence(timeout: 5))
        print("SSHCMD \(ssh.label)")
        app.buttons["Pokreni"].tap()
        sleep(3)
        let fwd = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'hostfwd=tcp::2222-:22'")).firstMatch
        print("HOSTFWD \(fwd.exists)")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT"] ?? "/tmp/ssh.png"))
        XCTAssertTrue(fwd.exists)
    }
}

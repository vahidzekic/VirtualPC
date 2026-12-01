import XCTest

/// "Ubuntu Server u par klikova" od početka do kraja: + meni -> Ubuntu Server u par klikova,
/// podrazumevano (ubuntu / virtualpc), "Napravi", pa čeka VM ekran.
/// Okruženje (TEST_RUNNER_ prefiks za xcodebuild):
///   SHOTS      folder za screenshotove (podrazumevano /tmp)
///   WAIT_SSH   sekunde čekanja na "SSH je spreman" (0 = ne čekaj, npr. na simulatoru bez QEMU-a)
final class UbuntuQuickTests: XCTestCase {
    private var shots: String { ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp" }

    private func shot(_ name: String) {
        let url = URL(fileURLWithPath: shots).appendingPathComponent(name)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        print("SHOT \(url.path)")
    }

    func testUbuntuQuickSetup() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        // + meni (toolbar) -> "Ubuntu Server u par klikova"
        let plus = app.buttons.matching(NSPredicate(format: "identifier == 'plus' OR label == 'plus' OR label CONTAINS[c] 'add' OR label CONTAINS[c] 'dodaj'")).firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        plus.tap()
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ubuntu Server u par klikova'")).firstMatch
        if !item.waitForExistence(timeout: 5) { print(app.debugDescription) }
        XCTAssertTrue(item.exists)
        item.tap()

        let create = app.buttons["ubuntuCreate"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        XCTAssertEqual((app.textFields["ubuntuUser"].value as? String), "ubuntu")
        shot("ubuntu-setup.png")
        XCTAssertTrue(create.isEnabled)

        let t0 = Date()
        create.tap()
        sleep(2)
        shot("ubuntu-progress.png")

        // Preuzimanje (~600 MB) + SHA256 + pravljenje VM-a; ekran se zatvara kad je gotovo.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: create)
        waitForExpectations(timeout: 1800)
        print("CREATED after \(Int(Date().timeIntervalSince(t0))) s")

        // VM ekran: ssh komanda
        let ssh = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ssh -p'")).firstMatch
        if !ssh.waitForExistence(timeout: 10) {
            let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'ubuntu'")).firstMatch
            if row.waitForExistence(timeout: 5) { row.tap() }
        }
        XCTAssertTrue(ssh.waitForExistence(timeout: 15))
        print("SSHCMD \(ssh.label)")
        shot("ubuntu-vm.png")

        let waitSSH = Double(ProcessInfo.processInfo.environment["WAIT_SSH"] ?? "0") ?? 0
        guard waitSSH > 0 else { return }
        let tBoot = Date()
        let ready = app.staticTexts["SSH je spreman"]
        let ok = ready.waitForExistence(timeout: waitSSH)
        print("SSHREADY \(ok) after \(Int(Date().timeIntervalSince(tBoot))) s (total \(Int(Date().timeIntervalSince(t0))) s)")
        shot("ubuntu-vm-ready.png")
        XCTAssertTrue(ok)
    }
}

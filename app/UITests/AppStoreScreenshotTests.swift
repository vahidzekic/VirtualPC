import XCTest

/// App Store screenshots from the Debug demo data (see App/UIDemo.swift). No QEMU needed.
/// Environment (TEST_RUNNER_ prefix for xcodebuild):
///   SHOTS  output folder (default /tmp/appstore-shots)
/// Build with NO_JIT (as the App Store build) so the JIT row is hidden:
///   SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG NO_JIT" EXCLUDED_SOURCE_FILE_NAMES="JITBridge.S JITBridge.c"
/// Run with the simulator in English (en, US) and the status bar overridden
/// (xcrun simctl status_bar <udid> override --time 9:41 --batteryState charged --batteryLevel 100).
final class AppStoreScreenshotTests: XCTestCase {
    private var shots: String { ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp/appstore-shots" }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-uiDemo"] + extra
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        sleep(2)
        let url = URL(fileURLWithPath: shots).appendingPathComponent(name)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        print("SHOT \(url.path)")
    }

    private func openAddMenu(_ app: XCUIApplication, item: String) {
        let menu = app.buttons["addMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.press(forDuration: 1.0)
        let button = app.buttons.matching(NSPredicate(format: "label == %@", item)).firstMatch
        if !button.waitForExistence(timeout: 5) { print(app.debugDescription) }
        button.tap()
    }

    func test01List() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Ubuntu Server"].waitForExistence(timeout: 10))
        shot("01-vm-list.png")
    }

    func test02UbuntuQuickSetup() {
        let app = launch()
        openAddMenu(app, item: "Ubuntu Server in a few taps")
        XCTAssertTrue(app.buttons["ubuntuCreate"].waitForExistence(timeout: 10))
        shot("02-ubuntu-quick-setup.png")
    }

    func test03Detail() {
        let app = launch(["-uiSelect", "Ubuntu Server"])
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10))
        shot("03-vm-detail.png")
    }

    func test04NewVM() {
        let app = launch()
        openAddMenu(app, item: "New VM")
        XCTAssertTrue(app.buttons["ubuntuQuick"].waitForExistence(timeout: 10))
        shot("04-new-vm.png")
    }

    func test05Import() {
        let app = launch(["-uiDemoImport"])
        XCTAssertTrue(app.navigationBars["Import VM"].waitForExistence(timeout: 15))
        shot("05-import.png")
    }

    func test06About() {
        let app = launch()
        let about = app.buttons["aboutButton"]
        XCTAssertTrue(about.waitForExistence(timeout: 10))
        about.tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 10))
        shot("06-about.png")
    }

    /// iPad only: the split view (list + detail) appears in landscape.
    func test07SplitView() throws {
        try XCTSkipUnless(isPad, "split view is iPad-only")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch(["-uiSelect", "Ubuntu Server"])
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 10))
        shot("07-split-view.png")
        XCUIDevice.shared.orientation = .portrait
    }
}

import XCTest

/// Test VNC ekrana u simulatoru. Na Mac-u mora da radi QEMU sa "-vnc unix:<putanja>"
/// (npr. qemu-system-i386 -M pc -vga cirrus -display none -vnc unix:/tmp/vpc-vnc.sock -usb -device usb-tablet).
/// Putanja: env VNC_SOCKET (podrazumevano /tmp/vpc-vnc.sock); snimci ekrana: env SHOTDIR.
/// Bez soketa test proverava samo da se pojavi ekran VM-a sa porukom čekanja.
final class VNCDisplayTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var socket: String { env["VNC_SOCKET"] ?? "/tmp/vpc-vnc.sock" }
    private var shotDir: String { env["SHOTDIR"] ?? NSTemporaryDirectory() }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        try? FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: shotDir).appendingPathComponent("\(name).png"))
    }

    /// Udeo piksela koji nisu (skoro) crni: QEMU/SeaBIOS slika ima beli tekst na crnom.
    private func brightFraction(_ image: UIImage) -> Double {
        guard let cg = image.cgImage else { return 0 }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var bright = 0
        for i in stride(from: 0, to: buf.count, by: 4) where Int(buf[i]) + Int(buf[i + 1]) + Int(buf[i + 2]) > 300 {
            bright += 1
        }
        return Double(bright) / Double(w * h)
    }

    func testVNCDisplay() throws {
        let app = XCUIApplication()
        let haveSocket = FileManager.default.fileExists(atPath: socket)
        if haveSocket { app.launchArguments += ["-VNCTestSocket", socket] }
        app.launch()

        // Nova VM iz šablona Windows XP (grafički ekran, USB tablet).
        let plus = app.buttons.matching(NSPredicate(format:
            "label CONTAINS[c] 'add' OR label CONTAINS[c] 'dodaj' OR identifier == 'plus' OR label == 'plus'")).firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        plus.tap()
        let template = app.buttons["Šablon: Windows XP"]
        XCTAssertTrue(template.waitForExistence(timeout: 5))
        template.tap()
        let napravi = app.buttons["Napravi"]
        XCTAssertTrue(napravi.waitForExistence(timeout: 5))
        napravi.tap()
        let row = app.staticTexts["Windows XP"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let pokreni = app.buttons["Pokreni"]
        XCTAssertTrue(pokreni.waitForExistence(timeout: 5))
        pokreni.tap()

        let screen = app.descendants(matching: .any)["vmScreen"].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "vmScreen se nije pojavio")

        guard haveSocket else {
            XCTAssertTrue(app.staticTexts["Čekam ekran VM-a…"].waitForExistence(timeout: 5)
                          || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'QEMU'")).firstMatch.exists)
            shot("01-placeholder")
            return
        }

        // Slika iz QEMU-a: poruka čekanja nestaje, a na ekranu ima svetlog teksta.
        let waiting = app.staticTexts["Čekam ekran VM-a…"]
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: waiting)
        wait(for: [gone], timeout: 20)
        sleep(2)
        shot("01-qemu-screen")
        let frac = brightFraction(screen.screenshot().image)
        print("VNC bright pixel fraction: \(frac)")
        XCTAssertGreaterThan(frac, 0.002, "ekran VM-a je prazan (nema slike iz QEMU-a)")

        // Dodir na ekran (klik).
        screen.tap()
        sleep(1)

        // Lepljivi Ctrl.
        let ctrl = app.buttons["Ctrl"]
        XCTAssertTrue(ctrl.exists)
        XCTAssertFalse(ctrl.isSelected)
        ctrl.tap()
        XCTAssertTrue(ctrl.waitForSelected(true), "Ctrl nije označen posle dodira")
        shot("02-ctrl-latched")
        ctrl.tap()
        XCTAssertTrue(ctrl.waitForSelected(false), "Ctrl je ostao označen")

        // Zum štipanjem → pojavi se "Uklopi ekran".
        let fit = app.buttons["Uklopi ekran"]
        XCTAssertFalse(fit.exists)
        screen.pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(fit.waitForExistence(timeout: 5), "posle zuma nema dugmeta Uklopi ekran")
        shot("03-zoomed")
        fit.tap()
        let fitGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: fit)
        wait(for: [fitGone], timeout: 5)

        // Tastatura: dugme menja ikonicu, na ekranu se otvara tastatura (ako simulator ne koristi Mac tastaturu).
        let kb = app.buttons["Tastatura"]
        XCTAssertTrue(kb.exists)
        kb.tap()
        sleep(2)
        print("keyboards after toggle on: \(app.keyboards.count)")
        shot("04-keyboard-on")
        kb.tap()
        sleep(2)
        print("keyboards after toggle off: \(app.keyboards.count)")
        XCTAssertEqual(app.keyboards.count, 0, "tastatura nije sklonjena")
        shot("05-keyboard-off")
    }
}

private extension XCUIElement {
    func waitForSelected(_ selected: Bool, timeout: TimeInterval = 3) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if isSelected == selected { return true }
            usleep(200_000)
        }
        return isSelected == selected
    }
}

import SwiftUI

/// Ekran jednog pokrenutog VM-a: drži VNC vezu, poslednju sliku i stanje miša.
/// Deli se između ugrađenog prikaza u detaljima VM-a i prikaza preko celog ekrana.
@MainActor
final class VNCSession: ObservableObject {
    enum Status: Equatable { case connecting, connected, closed(String?) }

    @Published private(set) var image: CGImage?
    @Published private(set) var status: Status = .connecting
    @Published private(set) var screenSize = CGSize(width: 640, height: 480)
    /// true: tablet (tap = klik na tom mestu). false: PS/2 miš, prst radi kao touchpad.
    @Published private(set) var absolutePointer = false
    @Published var soundEnabled = true {
        didSet {
            if !soundEnabled { audio.stop() }
            onSoundToggle?(soundEnabled)
        }
    }
    /// Kad zvuk ne ide kroz VNC nego nativno (QEMU coreaudio), dugme za zvuk utišava QEMU.
    var onSoundToggle: ((Bool) -> Void)?

    private var client: VNCClient?
    private let audio = VNCAudioPlayer()
    private var buttons: UInt8 = 0
    private var cursor = CGPoint.zero           // procena položaja kursora u apsolutnom modu

    func connect(socket: URL) {
        disconnect()
        status = .connecting
        var cb = VNCClient.Callbacks()
        cb.onConnected = { [weak self] w, h, _ in
            Task { @MainActor in self?.status = .connected; self?.screenSize = CGSize(width: w, height: h) }
        }
        cb.onFrame = { [weak self] img in
            Task { @MainActor in
                self?.image = img
                self?.screenSize = CGSize(width: img.width, height: img.height)
            }
        }
        cb.onPointerMode = { [weak self] abs in Task { @MainActor in self?.absolutePointer = abs } }
        let audio = audio
        cb.onAudioStart = { [weak self] in
            Task { @MainActor in if self?.soundEnabled == true { audio.start() } }
        }
        cb.onAudio = { data in audio.enqueue(data) }
        cb.onAudioStop = { audio.stop() }
        cb.onDisconnected = { [weak self] err in
            audio.stop()
            Task { @MainActor in self?.status = .closed(err) }
        }
        let c = VNCClient(socketPath: socket.path, callbacks: cb)
        client = c
        c.start()
    }

    /// Kad nema pravog QEMU-a (simulacija), ekran odmah kaže zašto je prazan.
    func markUnavailable(_ reason: String) {
        disconnect()
        status = .closed(reason)
    }

    func disconnect() {
        client?.stop()
        client = nil
        audio.stop()
    }

    // MARK: - Tastatura

    func tap(_ keysym: UInt32) {
        client?.key(keysym, down: true)
        client?.key(keysym, down: false)
    }

    func key(_ keysym: UInt32, down: Bool) { client?.key(keysym, down: down) }

    /// Kombinacija (npr. Ctrl+Alt+Del): pritisni redom, pusti obrnutim redom.
    func combo(_ keys: [UInt32]) {
        keys.forEach { client?.key($0, down: true) }
        keys.reversed().forEach { client?.key($0, down: false) }
    }

    func type(_ text: String) {
        for ch in text {
            guard let k = Keysym.forCharacter(ch) else { continue }
            if k.shift { client?.key(Keysym.shift, down: true) }
            tap(k.keysym)
            if k.shift { client?.key(Keysym.shift, down: false) }
        }
    }

    // MARK: - Miš

    /// Touchpad: pomeri kursor za (dx, dy) piksela ekrana VM-a.
    func moveBy(dx: CGFloat, dy: CGFloat) {
        if absolutePointer {
            cursor.x = min(max(0, cursor.x + dx), screenSize.width - 1)
            cursor.y = min(max(0, cursor.y + dy), screenSize.height - 1)
            sendPointer()
        } else {
            let c = VNCClient.relativeCenter
            // Win98 sam ubrzava miš, pa šaljemo male korake da kretanje ostane glatko.
            var rx = Int(dx.rounded()), ry = Int(dy.rounded())
            while rx != 0 || ry != 0 {
                let sx = max(-32, min(32, rx)), sy = max(-32, min(32, ry))
                client?.pointer(buttons: buttons, x: c + sx, y: c + sy)
                rx -= sx; ry -= sy
            }
        }
    }

    /// Tablet: postavi kursor tačno na tačku ekrana VM-a.
    func moveTo(_ p: CGPoint) {
        cursor = p
        if absolutePointer { sendPointer() }
    }

    func setButton(_ mask: UInt8, down: Bool) {
        if down { buttons |= mask } else { buttons &= ~mask }
        sendPointer()
    }

    func click(_ mask: UInt8) {
        setButton(mask, down: true)
        setButton(mask, down: false)
    }

    /// Točkić: 8 gore, 16 dole (QEMU šalje kao IntelliMouse točkić).
    func scroll(up: Bool) {
        let mask: UInt8 = up ? 8 : 16
        client?.pointer(buttons: buttons | mask, x: pointerX, y: pointerY)
        client?.pointer(buttons: buttons, x: pointerX, y: pointerY)
    }

    private var pointerX: Int { absolutePointer ? Int(cursor.x) : VNCClient.relativeCenter }
    private var pointerY: Int { absolutePointer ? Int(cursor.y) : VNCClient.relativeCenter }

    private func sendPointer() {
        client?.pointer(buttons: buttons, x: pointerX, y: pointerY)
    }
}

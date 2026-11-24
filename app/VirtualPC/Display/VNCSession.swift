import SwiftUI

/// Ekran jednog pokrenutog VM-a: drži VNC vezu, poslednju sliku i stanje miša i tastature.
/// Deli se između ugrađenog prikaza u detaljima VM-a i prikaza preko celog ekrana.
@MainActor
final class VNCSession: ObservableObject {
    enum Status: Equatable { case connecting, connected, closed(String?) }

    /// Kako prst upravlja mišem kad gost ima apsolutni pokazivač (USB tablet, npr. Windows XP).
    /// Sa PS/2 mišem (Win98) uvek je touchpad, jer gost sam pomera i ubrzava kursor.
    enum TouchMode: String { case direct, trackpad }

    /// Poslednja slika ekrana. Namerno nije @Published: slike idu direktno površinama
    /// (addFrameObserver), da SwiftUI ne bi ponovo crtao trake sa tasterima na svaki frejm.
    private(set) var image: CGImage?
    @Published private(set) var hasImage = false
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
    @Published var touchMode: TouchMode = TouchMode(rawValue: UserDefaults.standard.string(forKey: "vnc.touchMode") ?? "")
        ?? .direct {
        didSet { UserDefaults.standard.set(touchMode.rawValue, forKey: "vnc.touchMode") }
    }
    /// "Lepljivi" modifikatori sa trake (Ctrl, Alt, Shift, Win): drže se do sledećeg tastera ili klika.
    @Published private(set) var latched: [UInt32] = []

    /// Prst pokazuje tačno mesto na ekranu VM-a (samo kad gost ima tablet).
    var directTouch: Bool { absolutePointer && touchMode == .direct }

    private var client: VNCClient?
    private let audio = VNCAudioPlayer()
    private let mailbox = FrameMailbox()
    private var frameObservers: [ObjectIdentifier: (CGImage) -> Void] = [:]
    private var buttons: UInt8 = 0
    private var cursor = CGPoint.zero           // procena položaja kursora u apsolutnom modu

    func connect(socket: URL) {
        disconnect()
        status = .connecting
        var cb = VNCClient.Callbacks()
        cb.onConnected = { [weak self] w, h, _ in
            Task { @MainActor in self?.status = .connected; self?.setScreenSize(w, h) }
        }
        // Nit za čitanje može da napravi više frejmova nego što glavna nit stigne da prikaže;
        // tada se prikazuje samo najnoviji, a stari se preskaču.
        let mailbox = mailbox
        cb.onFrame = { [weak self] img in
            guard mailbox.put(img) else { return }
            Task { @MainActor in
                guard let self, let img = mailbox.take() else { return }
                self.show(img)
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
        latched = []
        buttons = 0
    }

    // MARK: - Slika

    /// Površina (VNCSurfaceView) dobija svaki novi frejm; odmah dobija i poslednji.
    func addFrameObserver(_ owner: AnyObject, _ onFrame: @escaping (CGImage) -> Void) {
        frameObservers[ObjectIdentifier(owner)] = onFrame
        if let image { onFrame(image) }
    }

    func removeFrameObserver(_ owner: AnyObject) {
        frameObservers[ObjectIdentifier(owner)] = nil
    }

    private func show(_ img: CGImage) {
        image = img
        if !hasImage { hasImage = true }
        setScreenSize(img.width, img.height)
        frameObservers.values.forEach { $0(img) }
    }

    private func setScreenSize(_ w: Int, _ h: Int) {
        let s = CGSize(width: w, height: h)
        if s != screenSize { screenSize = s }
    }

    // MARK: - Tastatura

    func tap(_ keysym: UInt32) {
        client?.key(keysym, down: true)
        client?.key(keysym, down: false)
        releaseLatched()
    }

    /// Taster sa hardverske tastature (pritisak i puštanje stižu odvojeno).
    func key(_ keysym: UInt32, down: Bool) {
        client?.key(keysym, down: down)
        if !down && !Keysym.modifiers.contains(keysym) { releaseLatched() }
    }

    /// Kombinacija (npr. Ctrl+Alt+Del): pritisni redom, pusti obrnutim redom.
    func combo(_ keys: [UInt32]) {
        keys.forEach { client?.key($0, down: true) }
        keys.reversed().forEach { client?.key($0, down: false) }
        releaseLatched()
    }

    func type(_ text: String) {
        let shiftHeld = latched.contains(Keysym.shift)
        for ch in text {
            guard let k = Keysym.forCharacter(ch) else { continue }
            let addShift = k.shift && !shiftHeld
            if addShift { client?.key(Keysym.shift, down: true) }
            client?.key(k.keysym, down: true)
            client?.key(k.keysym, down: false)
            if addShift { client?.key(Keysym.shift, down: false) }
        }
        releaseLatched()
    }

    /// Ctrl/Alt/Shift/Win sa trake: prvi dodir drži taster u gostu, drugi ga pušta.
    func toggleLatch(_ keysym: UInt32) {
        if let i = latched.firstIndex(of: keysym) {
            latched.remove(at: i)
            client?.key(keysym, down: false)
        } else {
            latched.append(keysym)
            client?.key(keysym, down: true)
        }
    }

    private func releaseLatched() {
        guard !latched.isEmpty else { return }
        latched.reversed().forEach { client?.key($0, down: false) }
        latched = []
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
        if !down { releaseLatched() }           // Ctrl/Shift+klik: modifikator važi za jedan klik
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

/// Jedno mesto za najnoviji frejm između niti za čitanje i glavne niti.
private final class FrameMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: CGImage?

    /// Vraća true ako glavnu nit tek treba obavestiti (inače već čeka i uzeće ovaj frejm).
    func put(_ img: CGImage) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let wasEmpty = pending == nil
        pending = img
        return wasEmpty
    }

    func take() -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        let img = pending
        pending = nil
        return img
    }
}

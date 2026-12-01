import Foundation
import CoreGraphics

/// Minimalan VNC (RFB 3.8) klijent za QEMU-ov ugrađeni VNC server preko unix socketa (-vnc unix:<putanja>).
/// QEMU na iOS-u radi u istom procesu, pa ekran ide kroz lokalni socket, bez mreže i bez lozinke.
///
/// Podržano: raw i CopyRect slika, promena rezolucije (DesktopSize), QEMU proširenja za
/// relativni miš (PointerTypeChange, za PS/2 miš u Win98) i zvuk (QEMU audio, za SB16).
/// Svi pozivi ka spolja (onFrame, onAudio, ...) stižu sa pozadinske niti za čitanje.
final class VNCClient {
    struct Callbacks {
        var onConnected: (_ width: Int, _ height: Int, _ name: String) -> Void = { _, _, _ in }
        var onFrame: (CGImage) -> Void = { _ in }
        var onPointerMode: (_ absolute: Bool) -> Void = { _ in }
        var onAudioStart: () -> Void = {}
        var onAudio: (Data) -> Void = { _ in }
        var onAudioStop: () -> Void = {}
        var onDisconnected: (_ error: String?) -> Void = { _ in }
    }

    /// Format zvuka koji tražimo od QEMU-a: 16-bit signed, stereo, 44,1 kHz.
    static let audioSampleRate = 44_100
    static let audioChannels = 2

    private let path: String
    private let callbacks: Callbacks
    private var fd: Int32 = -1
    private let writeLock = NSLock()
    private var cancelled = false

    // Framebuffer (BGRX, 4 bajta po pikselu), pišemo ga samo sa niti za čitanje.
    private var width = 0
    private var height = 0
    private var fb: UnsafeMutablePointer<UInt8>?
    private var stride: Int { width * 4 }

    init(socketPath: String, callbacks: Callbacks) {
        self.path = socketPath
        self.callbacks = callbacks
    }

    deinit { fb?.deallocate() }

    // MARK: - Povezivanje

    /// Pokreće nit koja se povezuje (QEMU otvara socket tek posle qemu_init, pa pokušavamo ~30 s).
    func start() {
        let t = Thread { [self] in run() }
        t.name = "VNC"
        t.qualityOfService = .userInteractive
        t.start()
    }

    func stop() {
        writeLock.lock()
        cancelled = true
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        writeLock.unlock()
    }

    private func run() {
        var lastError = String(localized: "nema ekrana")
        for _ in 0..<60 {
            if isCancelled { return }
            if let s = Self.connectUnix(path) {
                writeLock.lock(); fd = s; writeLock.unlock()
                do {
                    try handshake()
                    try readLoop()
                    lastError = ""
                } catch {
                    lastError = "\(error)"
                }
                writeLock.lock(); close(fd); fd = -1; writeLock.unlock()
                callbacks.onDisconnected(isCancelled || lastError.isEmpty ? nil : lastError)
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        callbacks.onDisconnected(lastError)
    }

    private var isCancelled: Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        return cancelled
    }

    private static func connectUnix(_ path: String) -> Int32? {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(s); return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        if !ok { close(s); return nil }
        return s
    }

    // MARK: - RFB rukovanje

    struct ProtocolError: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    private func handshake() throws {
        let version = try readBytes(12)
        guard String(decoding: version, as: UTF8.self).hasPrefix("RFB 003.") else {
            throw ProtocolError(String(localized: "nije VNC server"))
        }
        try send(Array("RFB 003.008\n".utf8))

        let count = Int(try readU8())
        if count == 0 {
            let len = Int(try readU32())
            throw ProtocolError(String(decoding: try readBytes(len), as: UTF8.self))
        }
        let types = try readBytes(count)
        guard types.contains(1) else { throw ProtocolError(String(localized: "VNC traži lozinku (očekivano bez nje)")) }
        try send([1])                                   // Security: None
        guard try readU32() == 0 else { throw ProtocolError(String(localized: "VNC odbio vezu")) }

        try send([1])                                   // ClientInit: deljena sesija
        let w = Int(try readU16()), h = Int(try readU16())
        _ = try readBytes(16)                           // serverov format piksela (menjamo ga ispod)
        let nameLen = Int(try readU32())
        let name = String(decoding: try readBytes(nameLen), as: UTF8.self)
        resize(w, h)
        callbacks.onConnected(w, h, name)

        // SetPixelFormat: 32 bpp, dubina 24, little-endian, true color, R<<16 G<<8 B → u memoriji B,G,R,X.
        var pf: [UInt8] = [0, 0, 0, 0]
        pf += [32, 24, 0, 1]
        pf += be16(255) + be16(255) + be16(255)
        pf += [16, 8, 0, 0, 0, 0]
        try send(pf)

        // SetEncodings. Raw je dovoljno brz preko lokalnog socketa, a ne troši CPU na kompresiju.
        let encodings: [Int32] = [
            1,      // CopyRect
            0,      // Raw
            -223,   // DesktopSize (Win98 menja 640x480 → 800x600 → ...)
            -257,   // QEMU PointerTypeChange (relativni PS/2 miš ili apsolutni tablet)
            -259,   // QEMU Audio
        ]
        var msg: [UInt8] = [2, 0] + be16(UInt16(encodings.count))
        for e in encodings { msg += be32(UInt32(bitPattern: e)) }
        try send(msg)
        try requestUpdate(incremental: false)
    }

    private func requestUpdate(incremental: Bool) throws {
        try send([3, incremental ? 1 : 0] + be16(0) + be16(0) + be16(UInt16(width)) + be16(UInt16(height)))
    }

    private func readLoop() throws {
        while !isCancelled {
            switch try readU8() {
            case 0: try readFramebufferUpdate()
            case 1:                                     // SetColourMapEntries (ne koristimo paletu)
                _ = try readBytes(3)
                let n = Int(try readU16())
                _ = try readBytes(n * 6)
            case 2: break                               // Bell
            case 3:                                     // ServerCutText
                _ = try readBytes(3)
                _ = try readBytes(Int(try readU32()))
            case 255: try readQEMUMessage()
            case let t: throw ProtocolError(String(localized: "nepoznata VNC poruka \(t)"))
            }
        }
    }

    private func readFramebufferUpdate() throws {
        _ = try readU8()
        let rects = Int(try readU16())
        var resized = false
        for _ in 0..<rects {
            let x = Int(try readU16()), y = Int(try readU16())
            let w = Int(try readU16()), h = Int(try readU16())
            let enc = Int32(bitPattern: try readU32())
            switch enc {
            case 0:
                guard x + w <= width, y + h <= height, let fb else { throw ProtocolError(String(localized: "raw van ekrana")) }
                for row in 0..<h {
                    try readInto(fb + (y + row) * stride + x * 4, count: w * 4)
                }
            case 1:
                let sx = Int(try readU16()), sy = Int(try readU16())
                copyRect(from: (sx, sy), to: (x, y), w: w, h: h)
            case -223:
                resize(w, h)
                resized = true
            case -257:
                callbacks.onPointerMode(x != 0)
            case -259:
                try enableAudio()                       // server potvrdio da ima zvuk (-vnc ...,audiodev=)
            default:
                throw ProtocolError(String(localized: "nepodržano VNC kodiranje \(enc)"))
            }
        }
        if let image = makeImage() { callbacks.onFrame(image) }
        try requestUpdate(incremental: !resized)
    }

    private func readQEMUMessage() throws {
        let sub = try readU8()
        guard sub == 1 else { throw ProtocolError(String(localized: "nepoznata QEMU poruka \(sub)")) }
        switch try readU16() {
        case 0: callbacks.onAudioStop()
        case 1: callbacks.onAudioStart()
        case 2:
            let len = Int(try readU32())
            callbacks.onAudio(Data(try readBytes(len)))
        case let op: throw ProtocolError(String(localized: "nepoznata audio poruka \(op)"))
        }
    }

    private func enableAudio() throws {
        // SET_FORMAT: S16 (3), kanali, frekvencija; zatim ENABLE.
        try send([255, 1] + be16(2) + [3, UInt8(Self.audioChannels)] + be32(UInt32(Self.audioSampleRate)))
        try send([255, 1] + be16(0))
    }

    // MARK: - Framebuffer

    private func resize(_ w: Int, _ h: Int) {
        fb?.deallocate()
        width = max(w, 1); height = max(h, 1)
        fb = .allocate(capacity: width * height * 4)
        fb!.initialize(repeating: 0, count: width * height * 4)
    }

    private func copyRect(from src: (Int, Int), to dst: (Int, Int), w: Int, h: Int) {
        guard let fb, src.0 + w <= width, src.1 + h <= height, dst.0 + w <= width, dst.1 + h <= height else { return }
        // Redovi se mogu preklapati, pa kopiramo odozdo kad se pomera nadole.
        let rows = dst.1 > src.1 ? Array((0..<h).reversed()) : Array(0..<h)
        for r in rows {
            memmove(fb + (dst.1 + r) * stride + dst.0 * 4, fb + (src.1 + r) * stride + src.0 * 4, w * 4)
        }
    }

    /// Pravi nezavisnu kopiju slike (framebuffer se odmah dalje menja).
    private func makeImage() -> CGImage? {
        guard let fb else { return nil }
        let data = Data(bytes: fb, count: width * height * 4) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: - Unos (sa glavne niti)

    /// Taster po X11 keysym kodu (vidi VNCKeys).
    func key(_ keysym: UInt32, down: Bool) {
        try? send([4, down ? 1 : 0, 0, 0] + be32(keysym))
    }

    /// Miš: dugmad su bitovi (1 levo, 2 srednje, 4 desno, 8/16 točkić gore/dole).
    /// U apsolutnom modu x/y su pikseli ekrana VM-a; u relativnom QEMU čita pomeraj kao x-0x7FFF.
    func pointer(buttons: UInt8, x: Int, y: Int) {
        let cx = UInt16(clamping: max(0, x)), cy = UInt16(clamping: max(0, y))
        try? send([5, buttons] + be16(cx) + be16(cy))
    }

    static let relativeCenter = 0x7FFF

    // MARK: - Socket pomoćne funkcije

    private func send(_ bytes: [UInt8]) throws {
        writeLock.lock(); defer { writeLock.unlock() }
        guard fd >= 0 else { throw ProtocolError(String(localized: "nije povezan")) }
        var off = 0
        while off < bytes.count {
            let n = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + off, bytes.count - off, 0) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw ProtocolError(String(localized: "veza prekinuta")) }
            off += n
        }
    }

    private func readInto(_ ptr: UnsafeMutableRawPointer, count: Int) throws {
        var off = 0
        while off < count {
            let n = recv(fd, ptr + off, count - off, 0)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw ProtocolError(String(localized: "VM je zatvorio ekran")) }
            off += n
        }
    }

    private func readBytes(_ count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        var buf = [UInt8](repeating: 0, count: count)
        try buf.withUnsafeMutableBytes { try readInto($0.baseAddress!, count: count) }
        return buf
    }

    private func readU8() throws -> UInt8 { try readBytes(1)[0] }
    private func readU16() throws -> UInt16 { let b = try readBytes(2); return UInt16(b[0]) << 8 | UInt16(b[1]) }
    private func readU32() throws -> UInt32 {
        let b = try readBytes(4)
        return UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
    }
}

private func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xff)] }
private func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }

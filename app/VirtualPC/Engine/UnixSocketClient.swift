import Foundation

/// Klijent za QEMU unix sokete (serijska konzola i QMP). QEMU je server (server=on,wait=off),
/// pa se klijent kači tek kad qemu_init otvori soket: pokušava dok ne uspe ili ne istekne rok.
final class UnixSocketClient {
    private let path: String
    private let queue: DispatchQueue
    private var fd: Int32 = -1
    private var closed = false
    var onData: ((Data) -> Void)?
    var onDisconnect: (() -> Void)?

    init(path: String, label: String) {
        self.path = path
        self.queue = DispatchQueue(label: "vpc.socket.\(label)")
    }

    /// Kači se u pozadini; `timeout` u sekundama (TCI boot zna da potraje pre nego što soket postoji).
    func connect(timeout: TimeInterval = 60, onConnected: (() -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(timeout)
            while !self.closed && Date() < deadline {
                if self.tryConnect() {
                    onConnected?()
                    self.readLoop()
                    return
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
            self.onDisconnect?()
        }
    }

    private func tryConnect() -> Bool {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(s); return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, len) == 0 }
        }
        if ok { fd = s } else { close(s) }
        return ok
    }

    private func readLoop() {
        var buf = [UInt8](repeating: 0, count: 4096)
        while !closed {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            onData?(Data(buf[0..<n]))
        }
        if fd >= 0 { close(fd); fd = -1 }
        onDisconnect?()
    }

    func send(_ data: Data) {
        let s = fd
        guard s >= 0 else { return }
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(s, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { break }
                off += n
            }
        }
    }

    func send(_ text: String) { send(Data(text.utf8)) }

    func disconnect() {
        closed = true
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }
}

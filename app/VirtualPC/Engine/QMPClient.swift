import Foundation

/// QMP (QEMU Machine Protocol) klijent preko unix soketa: JSON poruke, jedna po redu.
/// Posle pozdrava QEMU-a šalje qmp_capabilities; komande poslate pre toga čekaju u redu.
/// Svaka komanda nosi "id", pa odgovor stiže svom pozivaocu (async/await), a događaji (STOP, RESUME…)
/// idu u `onEvent`.
final class QMPClient {
    struct QMPError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let socket: UnixSocketClient
    private let lock = NSLock()
    private var buffer = Data()
    private var ready = false
    private var queued: [Data] = []
    private var nextID = 1
    private var pending: [Int: (Result<Any, Error>) -> Void] = [:]
    private var closed = false

    /// Pozvano na pozadinskoj niti soketa.
    var onEvent: ((String, [String: Any]) -> Void)?
    var onDisconnect: (() -> Void)?

    init(socket path: URL) {
        socket = UnixSocketClient(path: path.path, label: "qmp")
        socket.onData = { [weak self] in self?.receive($0) }
        socket.onDisconnect = { [weak self] in self?.handleDisconnect() }
    }

    /// `timeout`: koliko dugo čekamo da QEMU otvori soket (TCI boot zna da potraje).
    func connect(timeout: TimeInterval = 120) {
        socket.connect(timeout: timeout) { [weak self] in
            self?.socket.send(Self.encode(["execute": "qmp_capabilities", "id": 0]))
        }
    }

    func disconnect() { socket.disconnect() }

    /// Pošalji komandu i ne čekaj odgovor (npr. quit, kad QEMU ionako zatvara soket).
    func send(_ command: String, _ arguments: [String: Any]? = nil) {
        enqueue(command, arguments, completion: nil)
    }

    /// Pošalji komandu i sačekaj "return" (ili grešku iz "error").
    @discardableResult
    func execute(_ command: String, _ arguments: [String: Any]? = nil) async throws -> Any {
        try await withCheckedThrowingContinuation { cont in
            enqueue(command, arguments) { cont.resume(with: $0) }
        }
    }

    /// HMP komanda kroz QMP (savevm, loadvm, delvm nemaju jednostavne sinhrone QMP parnjake).
    /// HMP vraća tekst: prazan znači uspeh, a sve ostalo je poruka o grešci.
    func human(_ commandLine: String) async throws {
        let out = try await execute("human-monitor-command", ["command-line": commandLine])
        let text = (out as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { throw QMPError(message: text) }
    }

    // MARK: - Unutra

    private func enqueue(_ command: String, _ arguments: [String: Any]?, completion: ((Result<Any, Error>) -> Void)?) {
        lock.lock()
        if closed {
            lock.unlock()
            completion?(.failure(QMPError(message: String(localized: "QEMU monitor nije dostupan"))))
            return
        }
        let id = nextID
        nextID += 1
        var msg: [String: Any] = ["execute": command, "id": id]
        if let arguments { msg["arguments"] = arguments }
        if let completion { pending[id] = completion }
        let data = Self.encode(msg)
        let sendNow = ready
        if !sendNow { queued.append(data) }
        lock.unlock()
        if sendNow { socket.send(data) }
    }

    private func receive(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer[buffer.startIndex..<nl])
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        lock.unlock()
        for line in lines { handle(line) }
    }

    private func handle(_ line: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed])) as? [String: Any]
        else { return }
        if let event = obj["event"] as? String {
            onEvent?(event, obj["data"] as? [String: Any] ?? [:])
            return
        }
        guard let id = obj["id"] as? Int else { return }   // pozdrav {"QMP": ...} nema id
        if id == 0 {
            // qmp_capabilities prošao: sad smemo da šaljemo komande iz reda.
            lock.lock()
            ready = true
            let toSend = queued
            queued = []
            lock.unlock()
            toSend.forEach { socket.send($0) }
            return
        }
        lock.lock()
        let completion = pending.removeValue(forKey: id)
        lock.unlock()
        if let err = obj["error"] as? [String: Any] {
            completion?(.failure(QMPError(message: err["desc"] as? String ?? String(localized: "QMP greška"))))
        } else {
            completion?(.success(obj["return"] ?? [:]))
        }
    }

    private func handleDisconnect() {
        lock.lock()
        closed = true
        let waiting = pending
        pending = [:]
        queued = []
        lock.unlock()
        waiting.values.forEach { $0(.failure(QMPError(message: String(localized: "Veza sa QEMU-om je prekinuta")))) }
        onDisconnect?()
    }

    private static func encode(_ obj: [String: Any]) -> Data {
        var d = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        d.append(0x0A)
        return d
    }
}

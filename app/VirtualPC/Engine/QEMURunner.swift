import Foundation

/// Učitava libqemu-<arch>-softmmu.dylib iz Frameworks/ i poziva qemu_init + qemu_main_loop u posebnoj niti.
/// QEMU drži globalno stanje, pa u jednom procesu može da radi samo JEDAN VM, i to jednom po pokretanju
/// aplikacije (posle gašenja VM-a aplikacija mora da se ponovo pokrene). To je MVP ograničenje, kao kod UTM-a
/// pre nego što je QEMU prebacio u poseban XPC proces (što na iOS-u nije moguće).
final class QEMURunner {
    static let shared = QEMURunner()
    private var thread: Thread?
    private(set) var hasRunThisLaunch = false
    private var qmp: UnixSocketClient?

    /// Putanja do QEMU biblioteke za arhitekturu, ako je ugrađena u aplikaciju.
    static func libraryPath(for arch: String) -> String? {
        guard let dir = Bundle.main.privateFrameworksPath else { return nil }
        let path = dir + "/libqemu-\(arch)-softmmu.dylib"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    static func isAvailable(arch: String) -> Bool { libraryPath(for: arch) != nil }

    func run(arguments: [String], jitRegion: JITRegion?, log: @escaping (String) -> Void,
             completion: @escaping (Int32) -> Void) {
        let arch = arguments[0].replacingOccurrences(of: "qemu-system-", with: "")
        guard let lib = Self.libraryPath(for: arch) else {
            log("QEMU biblioteka za \(arch) nije u aplikaciji.\n"); completion(-1); return
        }
        guard !hasRunThisLaunch else {
            log("QEMU je već radio u ovom pokretanju. Ugasi aplikaciju (prevuci nagore) i otvori je ponovo.\n")
            completion(-2); return
        }
        hasRunThisLaunch = true
        thread = Thread {
            guard let handle = dlopen(lib, RTLD_NOW) else {
                log("dlopen nije uspeo: \(String(cString: dlerror()))\n"); completion(-3); return
            }
            guard let initSym = dlsym(handle, "qemu_init"),
                  let loopSym = dlsym(handle, "qemu_main_loop") else {
                log("U biblioteci nema qemu_init/qemu_main_loop.\n"); completion(-4); return
            }
            // JIT: QEMU dobija region koji je odobrio debugger (RX) i RW alias za upis (split W^X).
            // Bez regiona QEMU radi kao TCI interpreter (sporo, ali bez JIT-a).
            if let r = jitRegion, let setSym = dlsym(handle, "qemu_ios_set_jit_region") {
                typealias SetRegion = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, Int) -> Void
                unsafeBitCast(setSym, to: SetRegion.self)(r.rx, r.rw, r.size)
            }
            typealias Init = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Void
            typealias Loop = @convention(c) () -> Int32
            var cargs = arguments.map { strdup($0) } + [nil]
            unsafeBitCast(initSym, to: Init.self)(Int32(arguments.count), &cargs)
            let code = unsafeBitCast(loopSym, to: Loop.self)()
            if let cleanupSym = dlsym(handle, "qemu_cleanup") {
                typealias Cleanup = @convention(c) (Int32) -> Void
                unsafeBitCast(cleanupSym, to: Cleanup.self)(code)
            }
            completion(code)
        }
        thread?.name = "qemu-main"
        thread?.stackSize = 8 * 1024 * 1024
        thread?.start()
    }

    /// QMP: posle pozdrava šaljemo qmp_capabilities, pa komandu (npr. system_powerdown ili quit).
    func connectQMP(socket: URL) {
        let c = UnixSocketClient(path: socket.path, label: "qmp")
        c.connect(timeout: 120) { c.send(#"{"execute":"qmp_capabilities"}"# + "\n") }
        qmp = c
    }

    func sendQMP(_ command: String) {
        qmp?.send(#"{"execute":"\#(command)"}"# + "\n")
    }
}

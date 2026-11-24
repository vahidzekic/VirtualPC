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

    /// Ugrađena QEMU varijanta. Aplikacija nosi dve (Scripts/embed-qemu.sh):
    ///   libqemu-<arch>-softmmu.dylib      JIT build (treba region od StikDebug-a, split-wx)
    ///   libqemu-<arch>-softmmu-tci.dylib  TCI interpreter (radi bez JIT-a, sporije)
    struct Variant { let path: String; let jit: Bool }

    /// Build faza pakuje svaki dylib kao framework (App Store ne prima gole dylib-ove):
    /// Frameworks/<ime>.framework/<ime>. Stari raspored (Frameworks/<ime>.dylib) i dalje radi.
    private static func path(_ name: String) -> String? {
        guard let dir = Bundle.main.privateFrameworksPath else { return nil }
        let base = (name as NSString).deletingPathExtension
        for p in [dir + "/\(base).framework/\(base)", dir + "/" + name]
        where FileManager.default.fileExists(atPath: p) { return p }
        return nil
    }

    /// JIT build samo kad je JIT stvarno uključen; inače TCI. JIT build bez JIT-a bi pao na TXM uređajima.
    static func variant(arch: String, jitReady: Bool) -> Variant? {
        if jitReady, let p = path("libqemu-\(arch)-softmmu.dylib") { return Variant(path: p, jit: true) }
        if let p = path("libqemu-\(arch)-softmmu-tci.dylib") { return Variant(path: p, jit: false) }
        return nil
    }

    /// Ima li ikakvog pravog QEMU-a za arhitekturu (ako nema, radi simulacija).
    static func isAvailable(arch: String) -> Bool {
        path("libqemu-\(arch)-softmmu.dylib") != nil || path("libqemu-\(arch)-softmmu-tci.dylib") != nil
    }

    /// Ima li QEMU build nativni iOS zvuk (audiodev "coreaudio" preko RemoteIO, qemu/patches/qemu-ios-coreaudio.patch).
    /// Stariji build-ovi ga nemaju; tada zvuk ide kroz VNC. dlopen je ovde bezbedan: biblioteka se samo učita
    /// (isti handle kasnije koristi run), a QEMU se ne pokreće.
    static func hasNativeAudio(_ variant: Variant?) -> Bool {
        guard let variant, let handle = dlopen(variant.path, RTLD_NOW) else { return false }
        return dlsym(handle, "qemu_ios_audio_set_muted") != nil
    }

    private static func audioSymbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)   // RTLD_DEFAULT: već učitan libqemu
    }

    /// Dugme za zvuk u ekranu VM-a: gost nastavlja da svira normalnom brzinom, samo se ne čuje.
    static func setNativeAudioMuted(_ muted: Bool) {
        guard let sym = audioSymbol("qemu_ios_audio_set_muted") else { return }
        typealias SetMuted = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: SetMuted.self)(muted)
    }

    /// Posle prekida (poziv, Siri, alarm) iOS zaustavi RemoteIO i ne pokreće ga sam.
    static func resumeNativeAudio() {
        guard let sym = audioSymbol("qemu_ios_audio_resume") else { return }
        typealias Resume = @convention(c) () -> Void
        unsafeBitCast(sym, to: Resume.self)()
    }

    func run(arguments: [String], variant: Variant?, jitRegion: JITRegion?, log: @escaping (String) -> Void,
             completion: @escaping (Int32) -> Void) {
        let arch = arguments[0].replacingOccurrences(of: "qemu-system-", with: "")
        guard let variant else {
            log("Za \(arch) postoji samo JIT verzija QEMU-a, a JIT nije uključen. Uključi JIT (StikDebug) pa pokreni ponovo.\n")
            completion(-1); return
        }
        let lib = variant.path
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
            if variant.jit, let r = jitRegion, let setSym = dlsym(handle, "qemu_ios_set_jit_region") {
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

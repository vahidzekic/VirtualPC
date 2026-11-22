#if WITH_QEMU
import Foundation

/// Učitava libqemu-<arch>-softmmu.dylib iz Frameworks/ i poziva qemu_init + qemu_main_loop.
/// QEMU drži globalno stanje, pa u jednom procesu može da radi samo jedan VM istovremeno (MVP ograničenje).
final class QEMURunner {
    static let shared = QEMURunner()
    private var thread: Thread?

    func run(arguments: [String], jitRegion: JITRegion?, completion: @escaping (Int32) -> Void) {
        let arch = arguments[0].replacingOccurrences(of: "qemu-system-", with: "")
        let lib = Bundle.main.privateFrameworksPath! + "/libqemu-\(arch)-softmmu.dylib"
        thread = Thread {
            guard let handle = dlopen(lib, RTLD_NOW),
                  let initSym = dlsym(handle, "qemu_init"),
                  let loopSym = dlsym(handle, "qemu_main_loop") else {
                completion(-1); return
            }
            // JIT: QEMU dobija region koji je odobrio debugger (RX) i RW alias za upis (split W^X).
            // Bez regiona QEMU mora da radi kao TCI interpreter.
            // Ugovor sa qemu/ granom: void qemu_ios_set_jit_region(void *rx, void *rw, size_t size).
            if let r = jitRegion, let setSym = dlsym(handle, "qemu_ios_set_jit_region") {
                typealias SetRegion = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, Int) -> Void
                unsafeBitCast(setSym, to: SetRegion.self)(r.rx, r.rw, r.size)
            }
            typealias Init = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Void
            typealias Loop = @convention(c) () -> Int32
            var cargs = arguments.map { strdup($0) } + [nil]
            unsafeBitCast(initSym, to: Init.self)(Int32(arguments.count), &cargs)
            let code = unsafeBitCast(loopSym, to: Loop.self)()
            completion(code)
        }
        thread?.stackSize = 8 * 1024 * 1024
        thread?.start()
    }

    func sendQMP(_ json: String) {
        // TODO: povezati se na qmp.sock, poslati {"execute":"qmp_capabilities"} pa komandu.
    }
}
#endif

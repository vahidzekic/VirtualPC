#if WITH_QEMU
import Foundation

final class QEMURunner {
    static let shared = QEMURunner()
    private var thread: Thread?

    func run(arguments: [String], completion: @escaping (Int32) -> Void) {
        let arch = arguments[0].replacingOccurrences(of: "qemu-system-", with: "")
        let lib = Bundle.main.privateFrameworksPath! + "/libqemu-\(arch)-softmmu.dylib"
        thread = Thread {
            guard let handle = dlopen(lib, RTLD_NOW),
                  let initSym = dlsym(handle, "qemu_init"),
                  let loopSym = dlsym(handle, "qemu_main_loop") else {
                completion(-1); return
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
        // TODO: QMP preko qmp.sock
    }
}
#endif

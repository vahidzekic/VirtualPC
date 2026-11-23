// Suggested replacement for VirtualPC/Engine/QEMURunner.swift (WITH_QEMU only).
#if WITH_QEMU
import Foundation

final class QEMURunner {
    static let shared = QEMURunner()
    private let qemu = VPCQemu.shared
    private(set) var jitRegion: JITRegion?

    var canStart: Bool { qemu.canStart }

    /// - Parameters:
    ///   - useJIT: JITStatus.isAvailable; if the RX mapping still fails we fall back to TCI.
    ///   - onSerial: decoded guest console text (reader thread).
    ///   - completion: QEMU exit code (QEMU thread).
    func run(arguments: [String], useJIT: Bool, serialSocket: URL,
             onSerial: @escaping (String) -> Void,
             completion: @escaping (Int32) -> Void) async throws {
        let arch = arguments[0].replacingOccurrences(of: "qemu-system-", with: "")
        var build: QEMUBuild = useJIT ? .jit : .tci
        var args = arguments
        if build == .jit {
            // Optional: only consumed by a QEMU that exports qemu_ios_set_jit_region.
            jitRegion = JITRegion.allocate(megabytes: 256)
            if jitRegion == nil && !JITStatus.isAvailable {
                build = .tci   // executable mappings refused -> interpreter
                if let i = args.firstIndex(of: "-accel") { args[i + 1] = "tcg,thread=single,tb-size=64" }
            }
        }
        try qemu.start(library: build.libraryURL(arch: arch), arguments: args,
                       jitRegion: jitRegion, onExit: completion)

        // QEMU is running now; a console failure must not mark the VM failed.
        var decoder = UTF8StreamDecoder()
        do {
            try await qemu.connectSerial(path: serialSocket.path, onData: { data in
                onSerial(decoder.decode(data))
            })
        } catch {
            onSerial("[serijska konzola nedostupna: \(error.localizedDescription)]\n")
        }
    }

    func stop() async throws { try await qemu.stop() }
    func powerdown() async throws { try await qemu.powerdown() }
    func sendQMP(_ json: String) async throws -> String { try await qemu.qmp(json) }
    func sendSerial(_ text: String) { qemu.writeSerial(text) }
}
#endif

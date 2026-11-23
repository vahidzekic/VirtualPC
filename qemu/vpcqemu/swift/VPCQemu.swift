// VPCQemu.swift - Swift wrapper around the vpcqemu C layer (vpcqemu.h).
//
// One VM per process, one start per process: see vpcqemu.h. After a VM has
// exited, `canStart` is false until the app is relaunched.

import Foundation
#if canImport(VPCQemuC)
import VPCQemuC   // via VPCQemuC/module.modulemap (or use the bridging header)
#endif

enum VPCQemuError: LocalizedError {
    case failed(code: Int32, message: String)
    case alreadyRanInThisProcess
    case libraryMissing(String)

    var errorDescription: String? {
        switch self {
        case let .failed(code, message): return "QEMU (\(code)): \(message)"
        case .alreadyRanInThisProcess:
            return "QEMU can only run once per app launch. Please quit and reopen the app."
        case let .libraryMissing(path): return "QEMU library not found: \(path)"
        }
    }

    static func check(_ rc: Int32) throws {
        guard rc < 0 else { return }
        if rc == Int32(VPC_ERR_SPENT) { throw VPCQemuError.alreadyRanInThisProcess }
        throw VPCQemuError.failed(code: rc, message: String(cString: vpc_last_error()))
    }
}

/// Which QEMU build to load. Both are embedded side by side in Frameworks/
/// (the TCI one renamed, see INTEGRATION.md).
enum QEMUBuild {
    case jit   // TCG native backend; needs JIT (CS_DEBUGGED)
    case tci   // TCG interpreter; works everywhere, ~5-10x slower

    func libraryURL(arch: String = "aarch64") -> URL {
        let fw = Bundle.main.privateFrameworksURL!
        let name = self == .jit ? "qemu-\(arch)-softmmu" : "qemu-\(arch)-softmmu-tci"
        // UTM fixup.sh layout: Frameworks/<name>.framework/<name>
        let framework = fw.appendingPathComponent("\(name).framework/\(name)")
        if FileManager.default.fileExists(atPath: framework.path) { return framework }
        // Plain-dylib layout (PR #1): Frameworks/lib<name>.dylib
        return fw.appendingPathComponent("lib\(name).dylib")
    }
}

/// RX/RW dual mapping for TCG, created before QEMU starts (needs CS_DEBUGGED).
struct JITRegion {
    let rx: UnsafeMutableRawPointer
    let rw: UnsafeMutableRawPointer
    let size: Int

    /// Returns nil when executable mappings are refused (no debugger attached,
    /// or iOS 26 TXM without the debugger handshake) -> fall back to TCI.
    static func allocate(megabytes: Int) -> JITRegion? {
        var rx: UnsafeMutableRawPointer?
        var rw: UnsafeMutableRawPointer?
        let size = megabytes * 1024 * 1024
        guard vpc_jit_region_alloc(size, &rx, &rw) == 0, let rx, let rw else { return nil }
        return JITRegion(rx: rx, rw: rw, size: size)
    }
}

final class VPCQemu: @unchecked Sendable {
    static let shared = VPCQemu()
    private init() {}

    private final class ExitBox {
        let handler: (Int32) -> Void
        init(_ h: @escaping (Int32) -> Void) { handler = h }
    }

    private final class SerialBox {
        let onData: (Data) -> Void
        let onClose: () -> Void
        init(onData: @escaping (Data) -> Void, onClose: @escaping () -> Void) {
            self.onData = onData; self.onClose = onClose
        }
    }

    private let ioQueue = DispatchQueue(label: "vpc.qemu.control", qos: .userInitiated)

    var isRunning: Bool { vpc_vm_is_running() != 0 }
    var canStart: Bool { vpc_vm_can_start() != 0 }

    /// Starts QEMU on its own 16 MB-stack thread. `onExit` runs on that thread
    /// exactly once (0 = normal shutdown, VPC_EXIT_* or QEMU status otherwise).
    func start(library: URL, arguments: [String], jitRegion: JITRegion? = nil,
               onExit: @escaping (Int32) -> Void) throws {
        guard FileManager.default.fileExists(atPath: library.path) else {
            throw VPCQemuError.libraryMissing(library.path)
        }
        let box = Unmanaged.passRetained(ExitBox(onExit)).toOpaque()
        let exitCB: @convention(c) (Int32, UnsafeMutableRawPointer?) -> Void = { code, ctx in
            guard let ctx else { return }
            Unmanaged<ExitBox>.fromOpaque(ctx).takeRetainedValue().handler(code)
        }
        // vpc_vm_start deep-copies argv, so temporary C strings are fine.
        var cStrings = arguments.map { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        let rc: Int32 = cStrings.withUnsafeMutableBufferPointer { buf in
            buf.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self,
                                                capacity: buf.count) { argv in
                vpc_vm_start_ex(library.path, Int32(arguments.count), argv, exitCB, box,
                                jitRegion?.rx, jitRegion?.rw, jitRegion?.size ?? 0)
            }
        }
        if rc != 0 {
            Unmanaged<ExitBox>.fromOpaque(box).release()
            try VPCQemuError.check(rc)
        }
    }

    /// QMP quit -> fallback qemu_system_killed(SIGTERM). Waits for QEMU to exit.
    func stop(timeout: Duration = .seconds(10)) async throws {
        let ms = timeout.milliseconds
        let rc: Int32 = await withCheckedContinuation { c in
            ioQueue.async { c.resume(returning: vpc_vm_stop_timeout(ms)) }
        }
        try VPCQemuError.check(rc)
    }

    /// ACPI power button; the guest shuts down on its own (then onExit fires).
    func powerdown() async throws {
        let rc: Int32 = await withCheckedContinuation { c in
            ioQueue.async { c.resume(returning: vpc_vm_powerdown()) }
        }
        try VPCQemuError.check(rc)
    }

    /// Runs one QMP command, e.g. `{"execute":"query-status"}`; returns the reply line.
    func qmp(_ json: String) async throws -> String {
        let (rc, reply): (Int32, String) = await withCheckedContinuation { c in
            ioQueue.async {
                var buf = [CChar](repeating: 0, count: 64 * 1024)
                let rc = vpc_qmp_execute(json, &buf, buf.count, 5000)
                let end = buf.firstIndex(of: 0) ?? buf.count
                c.resume(returning: (rc, String(decoding: buf[..<end].map { UInt8(bitPattern: $0) }, as: UTF8.self)))
            }
        }
        try VPCQemuError.check(rc)
        return reply
    }

    // MARK: Serial console

    /// Connects to the `-chardev socket,...,server=on,wait=off` serial socket.
    /// Retries while QEMU is still creating it. Callbacks run on a reader thread.
    func connectSerial(path: String, retry: Duration = .seconds(10),
                       onData: @escaping (Data) -> Void,
                       onClose: @escaping () -> Void = {}) async throws {
        let box = Unmanaged.passRetained(SerialBox(onData: onData, onClose: onClose)).toOpaque()
        let readCB: @convention(c) (UnsafeRawPointer?, Int, UnsafeMutableRawPointer?) -> Void = { data, len, ctx in
            guard let data, let ctx else { return }
            Unmanaged<SerialBox>.fromOpaque(ctx).takeUnretainedValue()
                .onData(Data(bytes: data, count: len))
        }
        let closeCB: @convention(c) (UnsafeMutableRawPointer?) -> Void = { ctx in
            guard let ctx else { return }
            Unmanaged<SerialBox>.fromOpaque(ctx).takeRetainedValue().onClose()
        }
        let ms = retry.milliseconds
        let rc: Int32 = await withCheckedContinuation { c in
            let ctx = UInt(bitPattern: box) // pointers are not Sendable; bits are
            ioQueue.async {
                c.resume(returning: vpc_serial_connect(path, ms, readCB, closeCB,
                                                       UnsafeMutableRawPointer(bitPattern: ctx)))
            }
        }
        if rc != 0 {
            Unmanaged<SerialBox>.fromOpaque(box).release()
            try VPCQemuError.check(rc)
        }
    }

    func writeSerial(_ data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, raw.count > 0 else { return }
            _ = vpc_serial_write(base, raw.count)
        }
    }

    func writeSerial(_ text: String) { writeSerial(Data(text.utf8)) }

    func disconnectSerial() { vpc_serial_disconnect() }
}

/// Splits a byte stream into valid UTF-8 text, holding back a trailing
/// incomplete multi-byte sequence until the next chunk arrives.
struct UTF8StreamDecoder {
    private var pending = Data()

    mutating func decode(_ chunk: Data) -> String {
        pending.append(chunk)
        var cut = pending.count
        // Look back at most 3 bytes for the start of an unfinished sequence.
        var i = pending.count - 1
        while i >= 0 && i >= pending.count - 4 {
            let b = pending[pending.startIndex + i]
            if b & 0b1100_0000 == 0b1000_0000 { i -= 1; continue } // continuation
            let need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
            if pending.count - i < need { cut = i }
            break
        }
        let text = String(decoding: pending.prefix(cut), as: UTF8.self)
        pending = Data(pending.suffix(from: pending.startIndex + cut))
        return text
    }
}

private extension Duration {
    var milliseconds: Int32 {
        let c = components
        return Int32(clamping: c.seconds * 1000 + c.attoseconds / 1_000_000_000_000_000)
    }
}

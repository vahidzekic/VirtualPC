import Foundation

/// JIT na iOS-u radi samo kad je proces debugovan (CS_DEBUGGED).
enum JITStatus {
    private static let CS_DEBUGGED: UInt32 = 0x1000_0000

    static var isAvailable: Bool {
        typealias CsOps = @convention(c) (pid_t, UInt32, UnsafeMutableRawPointer, Int) -> Int32
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "csops") else { return false }
        let csops = unsafeBitCast(sym, to: CsOps.self)
        var flags: UInt32 = 0
        guard csops(getpid(), 0, &flags, MemoryLayout<UInt32>.size) == 0 else { return false }
        return flags & CS_DEBUGGED != 0
    }
}

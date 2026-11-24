import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
/// SHA-256 za Linux (tamo nema CryptoKit-a); isti interfejs kao CryptoKit.SHA256 koji ovde koristimo.
struct SHA256 {
    private var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private var buffer = [UInt8]()
    private var length: UInt64 = 0
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

    private mutating func block(_ p: UnsafeBufferPointer<UInt8>) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            w[i] = UInt32(p[i * 4]) << 24 | UInt32(p[i * 4 + 1]) << 16 | UInt32(p[i * 4 + 2]) << 8 | UInt32(p[i * 4 + 3])
        }
        for i in 16..<64 {
            let s0 = Self.rotr(w[i - 15], 7) ^ Self.rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = Self.rotr(w[i - 2], 17) ^ Self.rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }
        var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
        for i in 0..<64 {
            let t1 = hh &+ (Self.rotr(e, 6) ^ Self.rotr(e, 11) ^ Self.rotr(e, 25)) &+ ((e & f) ^ (~e & g)) &+ Self.k[i] &+ w[i]
            let t2 = (Self.rotr(a, 2) ^ Self.rotr(a, 13) ^ Self.rotr(a, 22)) &+ ((a & b) ^ (a & c) ^ (b & c))
            hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
        }
        h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d; h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
    }

    mutating func update(data: Data) {
        length += UInt64(data.count)
        buffer += data
        let full = buffer.count / 64 * 64
        if full > 0 {
            let pending = buffer
            pending.withUnsafeBufferPointer { p in
                for o in stride(from: 0, to: full, by: 64) { block(UnsafeBufferPointer(rebasing: p[o..<o + 64])) }
            }
            buffer.removeFirst(full)
        }
    }

    func finalize() -> [UInt8] {
        var copy = self
        var tail = copy.buffer + [0x80]
        while tail.count % 64 != 56 { tail.append(0) }
        let bits = length * 8
        for i in (0..<8).reversed() { tail.append(UInt8(truncatingIfNeeded: bits >> (UInt64(i) * 8))) }
        tail.withUnsafeBufferPointer { p in
            for o in stride(from: 0, to: tail.count, by: 64) { copy.block(UnsafeBufferPointer(rebasing: p[o..<o + 64])) }
        }
        return copy.h.flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> (24 - 8 * UInt32($0))) } }
    }
}
#endif

func resolver(near url: URL) -> (String) -> RandomFile? {
    { name in
        // Bez lowercased(): Linux fajl sistem razlikuje velika i mala slova.
        let base = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        return try? RandomFile(url: url.deletingLastPathComponent().appendingPathComponent(base))
    }
}
/// Otvara disk; roditelje snapshot diskova traži po UUID-u u folderu VM-a (iznad Snapshots/).
func openDisk(_ path: String) throws -> DiskReader {
    let u = URL(fileURLWithPath: path)
    var dir = u.deletingLastPathComponent()
    if dir.lastPathComponent == "Snapshots" { dir = dir.deletingLastPathComponent() }
    let files = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
    let index = VMTransfer.DiskIndex(files: files, resolve: resolver(near: u))
    return try DiskOpener.open(try RandomFile(url: u), resolve: resolver(near: u), parentByUUID: { index.file(for: $0) })
}
let a = CommandLine.arguments
let cancel = TransferCancellation()
do {
    switch a[1] {
    case "sha":
        let r = try openDisk(a[2])
        var h = SHA256()
        let chunk = 1 << 20
        var off: UInt64 = 0
        let zero = Data(count: chunk)
        while off < r.virtualSize {
            let n = Int(min(UInt64(chunk), r.virtualSize - off))
            if let d = try r.read(at: off, count: n) { h.update(data: d.prefix(n)) } else { h.update(data: zero.prefix(n)) }
            off += UInt64(n)
        }
        print(h.finalize().map { String(format: "%02x", $0) }.joined(), r.virtualSize, String(describing: type(of: r)),
              "chain=\(DiskOpener.chainLength(r))")
    case "toqcow2":
        let r = try openDisk(a[2])
        let fh = try OutputFile.create(URL(fileURLWithPath: a[3]))
        let t = Date()
        try QCOW2Writer.convert(r, to: OutputFile(handle: fh, base: 0), cancel: cancel, progress: nil)
        try fh.close()
        print("ok", Date().timeIntervalSince(t))
    case "tovmdk":
        let r = try openDisk(a[2])
        let fh = try OutputFile.create(URL(fileURLWithPath: a[3]))
        let t = Date()
        try VMDKStreamWriter.convert(r, to: OutputFile(handle: fh, base: 0), fileName: URL(fileURLWithPath: a[3]).lastPathComponent,
                                     adapter: "ide", cancel: cancel, progress: nil)
        try fh.close()
        print("ok", Date().timeIntervalSince(t))
    case "analyze":
        let p = try VMTransfer.analyze(a[2...].map { URL(fileURLWithPath: $0) })
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        print(p.formatLabel, p.sourceName, p.notes, String(decoding: try e.encode(p.config), as: UTF8.self))
    case "import":
        let root = URL(fileURLWithPath: a[2])
        let p = try VMTransfer.analyze(a[3...].map { URL(fileURLWithPath: $0) })
        let c = try VMTransfer.runImport(p, vmsRoot: root, cancel: cancel, progress: { _ in })
        let folder = root.appendingPathComponent(c.id.uuidString)
        try JSONEncoder().encode(c).write(to: folder.appendingPathComponent("config.json"))
        print(folder.path)
    case "export":
        let folder = URL(fileURLWithPath: a[2])
        let vm = try JSONDecoder().decode(VMConfiguration.self, from: Data(contentsOf: folder.appendingPathComponent("config.json")))
        try VMTransfer.export(vm, folder: folder, format: a[3] == "ova" ? .ova : .native,
                              to: URL(fileURLWithPath: a[4]), cancel: cancel, progress: { _ in })
        print("ok")
    case "ovf":
        let folder = URL(fileURLWithPath: a[2])
        var vm = try JSONDecoder().decode(VMConfiguration.self, from: Data(contentsOf: folder.appendingPathComponent("config.json")))
        vm.name = a[3]
        print(VirtualBoxFormat.makeOVF(for: vm, diskFile: "x.vmdk", diskCapacity: 1))
    default: print("?")
    }
} catch {
    print("ERROR:", error.localizedDescription)
    exit(1)
}

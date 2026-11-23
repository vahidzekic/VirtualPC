import Foundation
import CryptoKit

func resolver(near url: URL) -> (String) -> RandomFile? {
    { name in try? RandomFile(url: url.deletingLastPathComponent().appendingPathComponent(VMTransfer.baseName(name))) }
}
func openDisk(_ path: String) throws -> DiskReader {
    let u = URL(fileURLWithPath: path)
    return try DiskOpener.open(try RandomFile(url: u), resolve: resolver(near: u))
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
        print(h.finalize().map { String(format: "%02x", $0) }.joined(), r.virtualSize, String(describing: type(of: r)))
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

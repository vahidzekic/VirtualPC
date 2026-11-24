import Foundation

/// Interni snapshot u qcow2 disku (pravi ga QEMU naredbom savevm: stanje diska + RAM i uređaji).
struct DiskSnapshot: Identifiable, Hashable {
    var id: String { name }
    let snapshotID: String
    let name: String
    let date: Date
    /// Koliko je gost radio do trenutka snapshot-a.
    let guestUptime: TimeInterval
    /// Veličina sačuvanog stanja mašine (RAM + uređaji). 0 = samo disk (VM se ne može nastaviti, samo bootovati).
    let vmStateSize: UInt64

    /// Snapshot koji aplikacija pravi kad korisnik izabere "Sačuvaj stanje i ugasi".
    static let suspendName = "vpc-suspend"
    var isSuspend: Bool { name == Self.suspendName }
}

/// Čita tabelu snapshot-ova direktno iz qcow2 fajla (radi i dok je VM ugašen, bez QEMU-a i qemu-img-a).
/// Format: docs/interop/qcow2.txt u QEMU-u. Header: nb_snapshots @60 (u32), snapshots_offset @64 (u64).
enum DiskSnapshots {
    static func read(_ url: URL) -> [DiskSnapshot] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        func bytes(_ offset: UInt64, _ count: Int) -> Data? {
            guard (try? h.seek(toOffset: offset)) != nil,
                  let d = try? h.read(upToCount: count), d.count == count else { return nil }
            return d
        }
        guard let header = bytes(0, 72), header.be32(0) == 0x514649fb else { return [] }
        let count = Int(header.be32(60))
        let tableOffset = header.be64(64)
        guard count > 0, count < 10_000, tableOffset > 0 else { return [] }

        var result: [DiskSnapshot] = []
        var offset = tableOffset
        for _ in 0..<count {
            // Fiksni deo: 40 bajtova.
            guard let fixed = bytes(offset, 40) else { break }
            let idSize = Int(fixed.be16(12))
            let nameSize = Int(fixed.be16(14))
            let dateSec = fixed.be32(16)
            let dateNsec = fixed.be32(20)
            let vmClock = fixed.be64(24)
            var vmState = UInt64(fixed.be32(32))
            let extraSize = Int(fixed.be32(36))
            guard let rest = bytes(offset + 40, extraSize + idSize + nameSize) else { break }
            // qcow2 v3: prvih 8 bajtova extra dela je 64-bitna veličina stanja (za VM-ove sa >4 GB RAM-a).
            if extraSize >= 8 { vmState = rest.be64(0) }
            let idStr = String(decoding: rest[rest.startIndex + extraSize ..< rest.startIndex + extraSize + idSize], as: UTF8.self)
            let name = String(decoding: rest[rest.startIndex + extraSize + idSize ..< rest.startIndex + extraSize + idSize + nameSize],
                              as: UTF8.self)
            result.append(DiskSnapshot(
                snapshotID: idStr, name: name,
                date: Date(timeIntervalSince1970: TimeInterval(dateSec) + TimeInterval(dateNsec) / 1e9),
                guestUptime: TimeInterval(vmClock) / 1e9,
                vmStateSize: vmState))
            // Svaki zapis je poravnat na 8 bajtova.
            let size = UInt64(40 + extraSize + idSize + nameSize)
            offset += (size + 7) / 8 * 8
        }
        return result
    }
}

private extension Data {
    func be16(_ o: Int) -> UInt16 { self[startIndex + o ..< startIndex + o + 2].reduce(0) { $0 << 8 | UInt16($1) } }
    func be32(_ o: Int) -> UInt32 { self[startIndex + o ..< startIndex + o + 4].reduce(0) { $0 << 8 | UInt32($1) } }
    func be64(_ o: Int) -> UInt64 { self[startIndex + o ..< startIndex + o + 8].reduce(0) { $0 << 8 | UInt64($1) } }
}

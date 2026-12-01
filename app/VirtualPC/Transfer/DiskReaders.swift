import Foundation

/// Izvor podataka virtuelnog diska, nezavisno od formata (qcow2, VDI, VMDK, raw).
/// Disk se čita u "jedinicama" (klaster, blok, grain); nil znači nealociranu jedinicu (sve nule).
class DiskReader {
    let virtualSize: UInt64
    let unitSize: Int
    private var cachedIndex: UInt64 = .max
    private var cachedUnit: Data?

    init(virtualSize: UInt64, unitSize: Int) {
        self.virtualSize = virtualSize
        self.unitSize = unitSize
    }

    /// Jedinica `index` (tačno `unitSize` bajtova) ili nil ako je prazna.
    func readUnit(_ index: UInt64) throws -> Data? { fatalError("abstract") }

    /// Čita opseg; nil ako je ceo opseg prazan. Opseg posle kraja diska su nule.
    func read(at offset: UInt64, count: Int) throws -> Data? {
        var out: Data?
        var pos = offset
        let end = min(offset + UInt64(count), virtualSize)
        let us = UInt64(unitSize)
        while pos < end {
            let index = pos / us
            let inUnit = Int(pos % us)
            let n = Int(min(us - UInt64(inUnit), end - pos))
            let unit: Data?
            if index == cachedIndex { unit = cachedUnit } else {
                unit = try readUnit(index)
                cachedIndex = index; cachedUnit = unit
            }
            if let unit {
                if out == nil { out = Data(count: count) }
                let dst = Int(pos - offset)
                let avail = max(0, min(n, unit.count - inUnit))
                if avail > 0 {
                    out!.replaceSubrange(dst..<dst + avail,
                                         with: unit[unit.startIndex + inUnit..<unit.startIndex + inUnit + avail])
                }
            }
            pos += UInt64(n)
        }
        return out
    }
}

enum DiskFormat: String {
    case qcow2, vdi, vmdk, raw

    /// Prepoznaje format po sadržaju (magičnim bajtovima), a ne po ekstenziji.
    static func detect(_ file: RandomFile) throws -> DiskFormat {
        let head = try file.read(at: 0, count: 512)
        if head.count >= 4 {
            if head.be(UInt32.self, 0) == 0x514649fb { return .qcow2 }
            if head.le(UInt32.self, 0) == 0x564d444b { return .vmdk }            // "KDMV"
            if head.le(UInt32.self, 0) == 0x44574f43 {                           // "COWD"
                throw TransferError.unsupported(String(localized: "stari ESX VMDK (COWD). Konvertuj ga u VirtualBox-u."))
            }
        }
        if head.count >= 0x48, head.le(UInt32.self, 0x40) == 0xbeda107f { return .vdi }
        if let text = String(data: head.prefix(64), encoding: .ascii), text.contains("# Disk DescriptorFile") {
            return .vmdk
        }
        return .raw
    }
}

/// Diferencijalni disk (VirtualBox snapshot): nealocirani blokovi se čitaju iz roditelja.
protocol DifferencingDisk: DiskReader {
    /// UUID ovog diska (mala slova, bez zagrada), ako ga format zapisuje.
    var diskUUID: String? { get }
    /// UUID roditelja ako je disk diferencijalni, inače nil.
    var parentUUID: String? { get }
    /// Ime fajla roditelja ako ga format zapisuje (VMDK parentFileNameHint).
    var parentHint: String? { get }
    var isDifferencing: Bool { get }
    var parentDisk: DiskReader? { get }
    func attachParent(_ parent: DiskReader)
}

/// Otvara disk bilo kog podržanog formata. `resolve` pronalazi fajlove na koje disk upućuje
/// (VMDK ekstenti, qcow2 backing fajl) po imenu, a `parentByUUID` roditelja snapshot diska
/// (VDI/VMDK) po UUID-u. Ceo lanac snapshot-ova se čita kao jedan disk (trenutno stanje).
enum DiskOpener {
    static let maxChain = 64

    static func open(_ file: RandomFile, resolve: (String) -> RandomFile?,
                     parentByUUID: ((String) -> RandomFile?)? = nil, depth: Int = 0) throws -> DiskReader {
        guard depth < maxChain else { throw TransferError.unsupported(String(localized: "predugačak lanac backing/snapshot diskova")) }
        let reader: DiskReader
        switch try DiskFormat.detect(file) {
        case .qcow2: return try QCOW2Reader(file: file, resolve: resolve, depth: depth)
        case .vdi: reader = try VDIReader(file: file)
        case .vmdk: reader = try VMDKReader(file: file, resolve: resolve)
        case .raw: return RawReader(file: file)
        }
        guard let diff = reader as? DifferencingDisk, diff.isDifferencing else { return reader }
        let wanted = diff.parentUUID
        let parentFile = wanted.flatMap { parentByUUID?($0) } ?? diff.parentHint.flatMap(resolve)
        guard let parentFile else {
            let disk = file.url.lastPathComponent + (wanted.map { " ({\($0)})" } ?? "")
            throw TransferError.missingFile(String(localized: "roditeljski disk snapshot-a \(disk). Izaberi ceo folder VM-a (sa .vbox fajlom i Snapshots folderom)."))
        }
        let parent = try open(parentFile, resolve: resolve, parentByUUID: parentByUUID, depth: depth + 1)
        if let wanted, let pid = (parent as? DifferencingDisk)?.diskUUID, pid != wanted {
            throw TransferError.corrupt(String(localized: "snapshot lanac: \(parentFile.url.lastPathComponent) nije roditelj diska \(file.url.lastPathComponent)"))
        }
        diff.attachParent(parent)
        return reader
    }

    /// Koliko diskova čini lanac (1 = samostalan disk).
    static func chainLength(_ r: DiskReader) -> Int {
        var n = 1
        var cur: DiskReader? = r
        while let c = cur {
            if let d = c as? DifferencingDisk { cur = d.parentDisk }
            else if let q = c as? QCOW2Reader { cur = q.backing }
            else { cur = nil }
            if cur != nil { n += 1 }
        }
        return n
    }

    /// UUID diska i roditelja bez otvaranja lanca (za pronalaženje snapshot lanaca među fajlovima).
    static func identify(_ file: RandomFile, resolve: (String) -> RandomFile?) -> (uuid: String?, parent: String?)? {
        guard let fmt = try? DiskFormat.detect(file) else { return nil }
        let r: DiskReader?
        switch fmt {
        case .vdi: r = try? VDIReader(file: file)
        case .vmdk: r = try? VMDKReader(file: file, resolve: resolve)
        default: r = nil
        }
        guard let d = r as? DifferencingDisk else { return nil }
        return (d.diskUUID, d.isDifferencing ? d.parentUUID : nil)
    }

    /// "{6CFF445F-B07C-...}" → "6cff445f-b07c-..."; nil za prazan/nulti UUID.
    static func normalizeUUID(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: "{} \t\"")).lowercased()
        guard t.count == 36, t != "00000000-0000-0000-0000-000000000000" else { return nil }
        return t
    }
}

final class RawReader: DiskReader {
    let file: RandomFile
    init(file: RandomFile) {
        self.file = file
        super.init(virtualSize: file.length, unitSize: 65536)
    }
    override func readUnit(_ index: UInt64) throws -> Data? {
        let d = try file.read(at: index * UInt64(unitSize), count: unitSize)
        return d.isEmpty ? nil : d
    }
}

// MARK: - qcow2

final class QCOW2Reader: DiskReader {
    let file: RandomFile
    let clusterBits: Int
    let l1: [UInt64]
    let backing: DiskReader?
    private var l2Cache: [UInt64: [UInt64]] = [:]
    private let offsetMask: UInt64 = 0x00ff_ffff_ffff_fe00

    init(file: RandomFile, resolve: (String) -> RandomFile?, depth: Int) throws {
        self.file = file
        let h = try file.readExactly(at: 0, count: 104, what: String(localized: "qcow2 zaglavlje"))
        let version = h.be(UInt32.self, 4)
        guard version == 2 || version == 3 else { throw TransferError.unsupported(String(localized: "qcow2 verzija \(version)")) }
        clusterBits = Int(h.be(UInt32.self, 20))
        guard (9...21).contains(clusterBits) else { throw TransferError.corrupt(String(localized: "qcow2 veličina klastera")) }
        let size = h.be(UInt64.self, 24)
        guard h.be(UInt32.self, 32) == 0 else { throw TransferError.unsupported(String(localized: "šifrovan qcow2 disk")) }
        let l1Size = Int(h.be(UInt32.self, 36))
        let l1Offset = h.be(UInt64.self, 40)
        if version == 3 {
            let incompatible = h.be(UInt64.self, 72)
            if incompatible & 0b11110 != 0 {
                // bit 1 corrupt, 2 external data file, 3 zstd kompresija, 4 extended L2
                throw TransferError.unsupported(String(localized: "qcow2 sa opcijama koje VirtualPC ne čita (0x\(String(incompatible, radix: 16)))"))
            }
        }
        let raw = try file.readExactly(at: l1Offset, count: l1Size * 8, what: String(localized: "qcow2 L1 tabela"))
        l1 = (0..<l1Size).map { raw.be(UInt64.self, $0 * 8) }

        let backingOffset = h.be(UInt64.self, 8)
        let backingLen = Int(h.be(UInt32.self, 16))
        if backingOffset != 0 && backingLen > 0 {
            let nameData = try file.readExactly(at: backingOffset, count: backingLen, what: String(localized: "qcow2 backing ime"))
            let name = String(decoding: nameData, as: UTF8.self)
            guard let bf = resolve(name) ?? resolve((name as NSString).lastPathComponent) else {
                throw TransferError.missingFile(String(localized: "backing disk \(name)"))
            }
            backing = try DiskOpener.open(bf, resolve: resolve, depth: depth + 1)
        } else {
            backing = nil
        }
        super.init(virtualSize: size, unitSize: 1 << clusterBits)
    }

    private func l2Table(at offset: UInt64) throws -> [UInt64] {
        if let t = l2Cache[offset] { return t }
        let raw = try file.readExactly(at: offset, count: unitSize, what: String(localized: "qcow2 L2 tabela"))
        let t = (0..<unitSize / 8).map { raw.be(UInt64.self, $0 * 8) }
        if l2Cache.count > 64 { l2Cache.removeAll(keepingCapacity: true) }
        l2Cache[offset] = t
        return t
    }

    private func fromBacking(_ index: UInt64) throws -> Data? {
        guard let backing else { return nil }
        return try backing.read(at: index * UInt64(unitSize), count: unitSize)
    }

    override func readUnit(_ index: UInt64) throws -> Data? {
        let l2Bits = clusterBits - 3
        let l1Index = Int(index >> UInt64(l2Bits))
        guard l1Index < l1.count else { return try fromBacking(index) }
        let l2Offset = l1[l1Index] & offsetMask
        guard l2Offset != 0 else { return try fromBacking(index) }
        let entry = try l2Table(at: l2Offset)[Int(index & UInt64((1 << l2Bits) - 1))]

        if entry & (1 << 62) != 0 {
            // Kompresovan klaster: offset i broj sektora su spakovani u isti 62-bitni unos.
            let x = UInt64(62 - (clusterBits - 8))
            let coff = entry & ((1 << x) - 1)
            let sectors = ((entry >> x) & ((1 << UInt64(clusterBits - 8)) - 1)) + 1
            let csize = Int(sectors * 512 - (coff & 511))
            let comp = try file.read(at: coff, count: csize)
            return try Zlib.inflate(comp, outputSize: unitSize, windowBits: -12)
        }
        if entry & 1 != 0 { return nil }                 // v3 "zero" klaster
        let off = entry & offsetMask
        guard off != 0 else { return try fromBacking(index) }
        var d = try file.read(at: off, count: unitSize)
        if d.count < unitSize { d.append(Data(count: unitSize - d.count)) }
        return d
    }
}

// MARK: - VirtualBox VDI

final class VDIReader: DiskReader, DifferencingDisk {
    let file: RandomFile
    let blockMap: [UInt32]
    let dataOffset: UInt64
    let blockExtra: UInt64
    let diskUUID: String?
    let parentUUID: String?
    let isDifferencing: Bool
    var parentHint: String? { nil }
    private(set) var parentDisk: DiskReader?

    init(file: RandomFile) throws {
        self.file = file
        let h = try file.readExactly(at: 0, count: 0x1c8, what: String(localized: "VDI zaglavlje"))
        let version = h.le(UInt32.self, 0x44)
        guard version >> 16 == 1 else { throw TransferError.unsupported(String(localized: "VDI verzija \(version >> 16).\(version & 0xffff)")) }
        let type = h.le(UInt32.self, 0x4c)
        switch type {
        case 1, 2, 4: break                               // dinamički, fiksni, diferencijalni (snapshot)
        default: throw TransferError.unsupported(String(localized: "VDI tip \(type)"))
        }
        isDifferencing = type == 4
        diskUUID = DiskOpener.normalizeUUID(Self.uuid(h, 0x188))       // uuidCreate
        parentUUID = isDifferencing ? DiskOpener.normalizeUUID(Self.uuid(h, 0x1a8)) : nil   // uuidLinkage
        let blocksOffset = UInt64(h.le(UInt32.self, 0x154))
        dataOffset = UInt64(h.le(UInt32.self, 0x158))
        let size = h.le(UInt64.self, 0x170)
        let blockSize = Int(h.le(UInt32.self, 0x178))
        blockExtra = UInt64(h.le(UInt32.self, 0x17c))
        let blocks = Int(h.le(UInt32.self, 0x180))
        guard blockSize > 0, blockSize % 512 == 0, blocks >= ceilDiv(Int(size), blockSize) else {
            throw TransferError.corrupt(String(localized: "VDI zaglavlje"))
        }
        let raw = try file.readExactly(at: blocksOffset, count: blocks * 4, what: String(localized: "VDI mapa blokova"))
        blockMap = (0..<blocks).map { raw.le(UInt32.self, $0 * 4) }
        super.init(virtualSize: size, unitSize: blockSize)
    }

    /// RTUUID u VDI zaglavlju: prva tri polja little-endian (kao Windows GUID).
    private static func uuid(_ h: Data, _ o: Int) -> String {
        let b = [UInt8](h[h.startIndex + o..<h.startIndex + o + 16])
        let order = [3, 2, 1, 0, -1, 5, 4, -1, 7, 6, -1, 8, 9, -1, 10, 11, 12, 13, 14, 15]
        return order.map { $0 < 0 ? "-" : String(format: "%02x", b[$0]) }.joined()
    }

    func attachParent(_ parent: DiskReader) { parentDisk = parent }

    override func readUnit(_ index: UInt64) throws -> Data? {
        let b = index < UInt64(blockMap.count) ? blockMap[Int(index)] : 0xffff_ffff
        if b == 0xffff_ffff {                             // nealociran: kod snapshot-a važi roditelj
            return try parentDisk?.read(at: index * UInt64(unitSize), count: unitSize)
        }
        if b == 0xffff_fffe {                             // eksplicitno nule (i preko roditelja)
            return parentDisk == nil ? nil : Data(count: unitSize)
        }
        let off = dataOffset + UInt64(b) * (UInt64(unitSize) + blockExtra) + blockExtra
        var d = try file.read(at: off, count: unitSize)
        if d.count < unitSize { d.append(Data(count: unitSize - d.count)) }
        return d
    }
}

// MARK: - VMware/VirtualBox VMDK

/// VMDK: tekstualni deskriptor (zaseban fajl ili ugrađen u sparse fajl) i jedan ili više ekstenata
/// (SPARSE "KDMV", FLAT, ZERO). Podržani su monolithicSparse, streamOptimized (OVA),
/// monolithicFlat, twoGbMaxExtent* i vmfs (flat), kao i diferencijalni (snapshot) VMDK.
/// VirtualBox snapshot VMDK ima parentCID=ffffffff, pa se roditelj prepoznaje po ddb.uuid.parent.
final class VMDKReader: DiskReader, DifferencingDisk {
    private struct Extent { let startSector: UInt64; let sectors: UInt64; let reader: DiskReader? }
    private let extents: [Extent]
    private(set) var diskUUID: String?
    private(set) var parentUUID: String?
    private(set) var parentHint: String?
    private(set) var isDifferencing = false
    private(set) var parentDisk: DiskReader?

    init(file: RandomFile, resolve: (String) -> RandomFile?) throws {
        let head = try file.read(at: 0, count: 512)
        var descriptor: String?
        var embeddedSparse: VMDKSparseExtent?
        if head.count >= 4, head.le(UInt32.self, 0) == 0x564d444b {
            let sparse = try VMDKSparseExtent(file: file)
            embeddedSparse = sparse
            descriptor = sparse.embeddedDescriptor
        } else {
            let text = try file.read(at: 0, count: Int(min(file.length, 1 << 20)))
            descriptor = String(decoding: text, as: UTF8.self)
        }

        var parsed: [Extent] = []
        var sector: UInt64 = 0
        var uuid: String?, parent: String?, hint: String?, parentCIDSet = false
        func value(_ line: String) -> String {
            guard let eq = line.firstIndex(of: "=") else { return "" }
            return line[line.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
        }
        if let descriptor {
            for rawLine in descriptor.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                let key = line.split(separator: "=").first?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
                switch key {
                case "parentcid": parentCIDSet = value(line).lowercased() != "ffffffff"
                case "parentfilenamehint": hint = value(line)
                case "ddb.uuid.image": uuid = DiskOpener.normalizeUUID(value(line))
                case "ddb.uuid.parent": parent = DiskOpener.normalizeUUID(value(line))
                default: break
                }
                if line.hasPrefix("createType") {
                    let t = line.lowercased()
                    if t.contains("vmfssparse") || t.contains("sesparse") {
                        throw TransferError.unsupported(String(localized: "VMDK tip \(line)"))
                    }
                }
                guard let ext = Self.parseExtentLine(line) else { continue }
                let reader: DiskReader?
                switch ext.type {
                case "ZERO":
                    reader = nil
                case "SPARSE":
                    if let embeddedSparse, parsed.isEmpty, ext.file == nil || head.le(UInt32.self, 0) == 0x564d444b {
                        reader = embeddedSparse
                    } else {
                        guard let name = ext.file, let f = resolve(name) else {
                            throw TransferError.missingFile(String(localized: "VMDK deo \(ext.file ?? "?")"))
                        }
                        reader = try VMDKSparseExtent(file: f)
                    }
                case "FLAT", "VMFS":
                    guard let name = ext.file, let f = resolve(name) else {
                        throw TransferError.missingFile(String(localized: "VMDK deo \(ext.file ?? "?")"))
                    }
                    let sub = try RandomFile(url: f.url, base: f.base + ext.offset * 512, length: ext.sectors * 512)
                    reader = RawReader(file: sub)
                default:
                    throw TransferError.unsupported(String(localized: "VMDK ekstent \(ext.type)"))
                }
                parsed.append(Extent(startSector: sector, sectors: ext.sectors, reader: reader))
                sector += ext.sectors
            }
        }
        if parsed.isEmpty, let embeddedSparse {
            // Sparse fajl bez deskriptora (npr. jedan deo twoGbMaxExtentSparse): čitamo ga kao ceo disk.
            parsed = [Extent(startSector: 0, sectors: embeddedSparse.virtualSize / 512, reader: embeddedSparse)]
            sector = embeddedSparse.virtualSize / 512
        }
        guard !parsed.isEmpty else { throw TransferError.corrupt(String(localized: "VMDK bez ekstenata")) }
        extents = parsed
        super.init(virtualSize: sector * 512, unitSize: 65536)
        diskUUID = uuid
        parentUUID = parent
        parentHint = (hint?.isEmpty ?? true) ? nil : hint
        isDifferencing = parent != nil || parentCIDSet || parentHint != nil
    }

    func attachParent(_ parent: DiskReader) {
        parentDisk = parent
        for e in extents {
            if let sparse = e.reader as? VMDKSparseExtent {
                sparse.parent = parent
                sparse.parentOffset = e.startSector * 512
            }
        }
    }

    private struct ExtentLine { let type: String; let sectors: UInt64; let file: String?; let offset: UInt64 }

    /// npr. `RW 41943040 SPARSE "disk-s001.vmdk"` ili `RW 2097152 FLAT "disk-flat.vmdk" 0`.
    private static func parseExtentLine(_ line: String) -> ExtentLine? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 3, ["RW", "RDONLY", "NOACCESS"].contains(parts[0]),
              let sectors = UInt64(parts[1]) else { return nil }
        let rest = String(parts[2])
        let typeEnd = rest.firstIndex(of: " ") ?? rest.endIndex
        let type = String(rest[..<typeEnd]).uppercased()
        var file: String?
        var offset: UInt64 = 0
        if let q1 = rest.firstIndex(of: "\""), let q2 = rest[rest.index(after: q1)...].firstIndex(of: "\"") {
            file = String(rest[rest.index(after: q1)..<q2])
            offset = UInt64(rest[rest.index(after: q2)...].trimmingCharacters(in: .whitespaces)) ?? 0
        }
        return ExtentLine(type: type, sectors: sectors, file: file, offset: offset)
    }

    override func readUnit(_ index: UInt64) throws -> Data? {
        let start = index * UInt64(unitSize)
        let end = min(start + UInt64(unitSize), virtualSize)
        var out: Data?
        for e in extents {
            let eStart = e.startSector * 512, eEnd = eStart + e.sectors * 512
            let s = max(start, eStart), t = min(end, eEnd)
            guard s < t, let reader = e.reader else { continue }
            if let part = try reader.read(at: s - eStart, count: Int(t - s)) {
                if out == nil { out = Data(count: unitSize) }
                let dst = Int(s - start)
                out!.replaceSubrange(dst..<dst + part.count, with: part)
            }
        }
        return out
    }
}

/// Hosted sparse ekstent ("KDMV"), uključujući streamOptimized (kompresovani grain-ovi, GD na kraju).
final class VMDKSparseExtent: DiskReader {
    let file: RandomFile
    let embeddedDescriptor: String?
    private let gd: [UInt32]
    private let gtEntries: Int
    private let compressed: Bool
    private var gtCache: [UInt32: [UInt32]] = [:]
    /// Roditelj snapshot diska; nealocirani grain-ovi se čitaju iz njega (od `parentOffset`).
    var parent: DiskReader?
    var parentOffset: UInt64 = 0

    private func fromParent(_ index: UInt64) throws -> Data? {
        try parent?.read(at: parentOffset + index * UInt64(unitSize), count: unitSize)
    }

    init(file: RandomFile) throws {
        self.file = file
        var h = try file.readExactly(at: 0, count: 512, what: String(localized: "VMDK zaglavlje"))
        guard h.le(UInt32.self, 0) == 0x564d444b else { throw TransferError.corrupt(String(localized: "VMDK zaglavlje")) }
        var gdOffset = h.le(UInt64.self, 56)
        if gdOffset == UInt64.max {
            // streamOptimized: pravi GD offset je u footer-u (kopija zaglavlja, 1024 bajta pre kraja).
            guard file.length >= 1536 else { throw TransferError.corrupt("VMDK footer") }
            let footer = try file.readExactly(at: file.length - 1024, count: 512, what: "VMDK footer")
            guard footer.le(UInt32.self, 0) == 0x564d444b else { throw TransferError.corrupt("VMDK footer") }
            h = footer
            gdOffset = h.le(UInt64.self, 56)
        }
        let flags = h.le(UInt32.self, 8)
        let capacity = h.le(UInt64.self, 12)
        let grainSectors = h.le(UInt64.self, 20)
        let descOffset = h.le(UInt64.self, 28)
        let descSize = h.le(UInt64.self, 36)
        gtEntries = Int(h.le(UInt32.self, 44))
        compressed = flags & 0x10000 != 0
        guard grainSectors >= 1, grainSectors <= 2048, gtEntries > 0, gtEntries <= 65536 else {
            throw TransferError.corrupt(String(localized: "VMDK zaglavlje"))
        }
        if descOffset > 0 && descSize > 0 {
            let d = try file.read(at: descOffset * 512, count: Int(min(descSize, 2048)) * 512)
            embeddedDescriptor = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
        } else {
            embeddedDescriptor = nil
        }
        let grainBytes = Int(grainSectors * 512)
        let gdEntries = Int(ceilDiv(capacity, grainSectors * UInt64(gtEntries)))
        let raw = try file.readExactly(at: gdOffset * 512, count: gdEntries * 4, what: "VMDK grain directory")
        gd = (0..<gdEntries).map { raw.le(UInt32.self, $0 * 4) }
        super.init(virtualSize: capacity * 512, unitSize: grainBytes)
    }

    override func readUnit(_ index: UInt64) throws -> Data? {
        let gdIndex = Int(index / UInt64(gtEntries))
        guard gdIndex < gd.count, gd[gdIndex] != 0 else { return try fromParent(index) }
        let gtSector = gd[gdIndex]
        let gt: [UInt32]
        if let c = gtCache[gtSector] { gt = c } else {
            let raw = try file.readExactly(at: UInt64(gtSector) * 512, count: gtEntries * 4, what: String(localized: "VMDK grain tabela"))
            gt = (0..<gtEntries).map { raw.le(UInt32.self, $0 * 4) }
            if gtCache.count > 64 { gtCache.removeAll(keepingCapacity: true) }
            gtCache[gtSector] = gt
        }
        let sector = gt[Int(index % UInt64(gtEntries))]
        if sector == 0 { return try fromParent(index) }   // nealociran (kod snapshot-a: roditelj)
        if sector == 1 { return parent == nil ? nil : Data(count: unitSize) }   // nulti grain
        let off = UInt64(sector) * 512
        if compressed {
            // Grain marker: LBA (8 bajtova) + dužina (4), pa kompresovani podaci.
            let hdr = try file.readExactly(at: off, count: 12, what: "VMDK grain")
            let len = Int(hdr.le(UInt32.self, 8))
            let comp = try file.readExactly(at: off + 12, count: len, what: "VMDK grain")
            if let d = try? Zlib.inflate(comp, outputSize: unitSize, windowBits: 15) { return d }
            return try Zlib.inflate(comp, outputSize: unitSize, windowBits: -15)
        }
        var d = try file.read(at: off, count: unitSize)
        if d.count < unitSize { d.append(Data(count: unitSize - d.count)) }
        return d
    }
}

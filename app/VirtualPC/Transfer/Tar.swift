import Foundation

/// Minimalan tar (ustar) za OVA pakete i VirtualPC arhive (.vpcvm). Veličine preko 8 GiB
/// se pišu u GNU base-256 obliku, koji čitaju i VirtualBox i bsdtar/GNU tar.
enum Tar {
    struct Entry {
        let name: String
        let offset: UInt64      // početak podataka u arhivi
        let size: UInt64
    }

    // MARK: Čitanje

    /// Lista fajlova u arhivi bez raspakivanja (podaci se posle čitaju direktno iz arhive).
    static func list(_ file: RandomFile) throws -> [Entry] {
        var entries: [Entry] = []
        var pos: UInt64 = 0
        var longName: String?
        var paxPath: String?
        var paxSize: UInt64?
        while pos + 512 <= file.length {
            let h = try file.readExactly(at: pos, count: 512, what: String(localized: "tar zaglavlje"))
            if h.isAllZero { break }
            guard verifyChecksum(h) else { throw TransferError.corrupt(String(localized: "tar zaglavlje (checksum)")) }
            let type = h[h.startIndex + 156]
            var size = parseNumber(h.subdata(in: 124..<136))
            if let s = paxSize { size = s }
            let dataStart = pos + 512
            var name = cString(h.subdata(in: 0..<100))
            let magic = cString(h.subdata(in: 257..<263))
            if magic.hasPrefix("ustar") {
                let prefix = cString(h.subdata(in: 345..<500))
                if !prefix.isEmpty { name = prefix + "/" + name }
            }
            switch type {
            case UInt8(ascii: "L"):                       // GNU dugo ime za sledeći zapis
                let d = try file.readExactly(at: dataStart, count: Int(size), what: String(localized: "tar ime"))
                longName = cString(d)
            case UInt8(ascii: "x"):                       // pax zaglavlje
                let d = try file.readExactly(at: dataStart, count: Int(size), what: String(localized: "pax zaglavlje"))
                for (k, v) in parsePax(d) {
                    if k == "path" { paxPath = v }
                    if k == "size", let n = UInt64(v) { paxSize = n }
                }
            case UInt8(ascii: "0"), 0, UInt8(ascii: "7"):
                let finalName = paxPath ?? longName ?? name
                entries.append(Entry(name: finalName, offset: dataStart, size: size))
                longName = nil; paxPath = nil; paxSize = nil
            default:                                      // folderi, linkovi, globalni pax: preskačemo
                if type != UInt8(ascii: "g") { longName = nil; paxPath = nil; paxSize = nil }
            }
            pos = dataStart + ceilDiv(size, 512) * 512
        }
        return entries
    }

    static func verifyChecksum(_ h: Data) -> Bool {
        let stored = parseNumber(h.subdata(in: 148..<156))
        var sum: UInt64 = 0
        for (i, b) in h.enumerated() { sum += (148..<156).contains(i) ? 32 : UInt64(b) }
        return sum == stored
    }

    private static func parseNumber(_ field: Data) -> UInt64 {
        if let first = field.first, first & 0x80 != 0 {
            var v: UInt64 = 0
            for b in field.dropFirst() { v = (v << 8) | UInt64(b) }
            return v
        }
        let s = String(decoding: field.prefix { $0 != 0 && $0 != 0x20 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
        return UInt64(s, radix: 8) ?? 0
    }

    private static func cString(_ d: Data) -> String {
        String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func parsePax(_ d: Data) -> [(String, String)] {
        var out: [(String, String)] = []
        var i = d.startIndex
        while i < d.endIndex {
            guard let sp = d[i...].firstIndex(of: 0x20),
                  let len = Int(String(decoding: d[i..<sp], as: UTF8.self)), len > 0 else { break }
            let end = min(d.endIndex, i + len)
            guard sp + 1 < end else { break }
            let body = d[(sp + 1)..<(d[end - 1] == 0x0a ? end - 1 : end)]
            if let eq = body.firstIndex(of: 0x3d) {
                out.append((String(decoding: body[..<eq], as: UTF8.self),
                            String(decoding: body[(eq + 1)...], as: UTF8.self)))
            }
            i = end
        }
        return out
    }

    // MARK: Pisanje

    /// Zaglavlje za običan fajl. Ime mora biti ASCII do 100 bajtova (naša imena su kratka).
    static func header(name: String, size: UInt64, mtime: Date = Date()) -> Data {
        var h = Data(count: 512)
        let nameBytes = Array(name.utf8.prefix(100))
        h.putBytes(nameBytes, 0)
        func octal(_ v: UInt64, _ off: Int, _ len: Int) {
            let s = String(v, radix: 8)
            let padded = String(repeating: "0", count: max(0, len - 1 - s.count)) + s
            h.putBytes(Array(padded.utf8) + [0], off)
        }
        octal(0o644, 100, 8)
        octal(0, 108, 8)
        octal(0, 116, 8)
        if size < (1 << 33) {
            octal(size, 124, 12)
        } else {
            var f = [UInt8](repeating: 0, count: 12)
            f[0] = 0x80
            var v = size
            for i in stride(from: 11, to: 0, by: -1) { f[i] = UInt8(v & 0xff); v >>= 8 }
            h.putBytes(f, 124)
        }
        octal(UInt64(max(0, mtime.timeIntervalSince1970)), 136, 12)
        h[156] = UInt8(ascii: "0")
        h.putBytes(Array("ustar".utf8) + [0], 257)
        h.putBytes(Array("00".utf8), 263)
        // checksum: polje se računa kao 8 razmaka
        h.putBytes([UInt8](repeating: 0x20, count: 8), 148)
        let sum = h.reduce(UInt64(0)) { $0 + UInt64($1) }
        let s = String(sum, radix: 8)
        h.putBytes(Array((String(repeating: "0", count: max(0, 6 - s.count)) + s).utf8) + [0, 0x20], 148)
        return h
    }

    /// Piše tar arhivu. Za svaki fajl se prvo rezerviše zaglavlje, sadržaj se upiše (može i
    /// direktno konvertovan disk), pa se zaglavlje dopuni stvarnom veličinom.
    final class Writer {
        let handle: FileHandle
        private(set) var position: UInt64 = 0

        init(url: URL) throws { handle = try OutputFile.create(url) }

        /// `body` dobija OutputFile postavljen na početak podataka i vraća kad završi.
        func addFile(name: String, body: (OutputFile) throws -> Void) throws {
            let headerPos = position
            try handle.seek(toOffset: headerPos)
            try handle.write(contentsOf: Data(count: 512))
            let out = OutputFile(handle: handle, base: headerPos + 512)
            try body(out)
            let size = out.position
            try handle.seek(toOffset: headerPos)
            try handle.write(contentsOf: Tar.header(name: name, size: size))
            let padding = Int(ceilDiv(size, 512) * 512 - size)
            position = headerPos + 512 + size
            if padding > 0 {
                try handle.seek(toOffset: position)
                try handle.write(contentsOf: Data(count: padding))
                position += UInt64(padding)
            }
        }

        func addFile(name: String, data: Data) throws {
            try addFile(name: name) { try $0.append(data) }
        }

        /// Kopira postojeći fajl u delovima od 4 MiB.
        func addFile(name: String, copying url: URL, cancel: TransferCancellation?, progress: ((UInt64) -> Void)?) throws {
            let src = try FileHandle(forReadingFrom: url)
            defer { try? src.close() }
            try addFile(name: name) { out in
                while let chunk = try src.read(upToCount: 4 << 20), !chunk.isEmpty {
                    try cancel?.check()
                    try out.append(chunk)
                    progress?(UInt64(chunk.count))
                }
            }
        }

        func finish() throws {
            try handle.seek(toOffset: position)
            try handle.write(contentsOf: Data(count: 1024))   // dva prazna bloka = kraj arhive
            try handle.close()
        }
    }
}

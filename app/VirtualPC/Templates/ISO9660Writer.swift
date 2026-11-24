import Foundation

/// Najmanji ISO 9660 (+ Joliet) pisač: jedan koreni folder sa nekoliko malih fajlova.
/// Dovoljan za cloud-init NoCloud seed (labela "cidata", fajlovi user-data i meta-data),
/// pa telefonu ne trebaju genisoimage, hdiutil ni mreža.
///
/// Raspored sektora (2048 B): 0-15 prazno, 16 primarni deskriptor, 17 Joliet deskriptor,
/// 18 kraj liste, 19-22 path tabele (L/M, primarne pa Joliet), 23 koren, 24 Joliet koren, 25+ podaci.
/// Linux (isofs) čita Joliet imena kad postoje; primarna imena ("USER-DATA.;1") su rezerva,
/// a Linux ih sa map=normal ionako pretvara u "user-data".
enum ISO9660Writer {
    struct File {
        var name: String
        var data: Data
    }

    static let sectorSize = 2048

    /// Datum u deskriptorima i zapisima (UTC). Za testove se prosleđuje fiksan datum.
    struct Timestamp {
        var year, month, day, hour, minute, second: Int

        init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) {
            self.year = year; self.month = month; self.day = day
            self.hour = hour; self.minute = minute; self.second = second
        }

        init(_ date: Date) {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "UTC")!
            let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            self.init(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!, second: c.second!)
        }

        var record: [UInt8] {
            [UInt8(year - 1900), UInt8(month), UInt8(day), UInt8(hour), UInt8(minute), UInt8(second), 0]
        }
        var volume: [UInt8] {
            Array(String(format: "%04d%02d%02d%02d%02d%02d00", year, month, day, hour, minute, second).utf8) + [0]
        }
    }

    static func build(volumeID: String, files: [File], date: Timestamp = Timestamp(Date())) -> Data {
        let files = files.sorted { $0.name.uppercased() < $1.name.uppercased() }
        let rootLBA = 23, jolietRootLBA = 24
        var lbas: [Int] = []
        var next = 25
        for f in files {
            lbas.append(next)
            next += max(1, (f.data.count + sectorSize - 1) / sectorSize)
        }
        let total = next

        func directory(joliet: Bool) -> [UInt8] {
            let own = joliet ? jolietRootLBA : rootLBA
            var d = record(lba: own, size: sectorSize, isDir: true, name: [0], date: date)
            d += record(lba: own, size: sectorSize, isDir: true, name: [1], date: date)
            for (f, lba) in zip(files, lbas) {
                let id = joliet ? ucs2(f.name) : Array((f.name.uppercased() + (f.name.contains(".") ? "" : ".") + ";1").utf8)
                d += record(lba: lba, size: f.data.count, isDir: false, name: id, date: date)
            }
            precondition(d.count <= sectorSize, "previše fajlova za jedan sektor korena")
            return padded(d, sectorSize)
        }

        func descriptor(joliet: Bool) -> [UInt8] {
            var v: [UInt8] = [joliet ? 2 : 1] + Array("CD001".utf8) + [1, 0]
            v += joliet ? ucs2Padded("", 32) : spaces(32)                       // system id
            v += joliet ? ucs2Padded(volumeID, 32) : padded(Array(volumeID.utf8), 32, fill: 0x20)
            v += zeros(8) + both32(total)
            v += joliet ? padded(Array("%/E".utf8), 32) : zeros(32)             // Joliet UCS-2 level 3
            v += both16(1) + both16(1) + both16(sectorSize) + both32(10)         // path tabela: 10 B
            let (l, m) = joliet ? (21, 22) : (19, 20)
            v += le32(l) + zeros(4) + be32(m) + zeros(4)
            v += record(lba: joliet ? jolietRootLBA : rootLBA, size: sectorSize, isDir: true, name: [0], date: date)
            for n in [128, 128, 128, 128, 37, 37, 37] {                         // set, izdavač, priprema, aplikacija, fajlovi
                v += joliet ? ucs2Padded("", n - n % 2) + (n % 2 == 1 ? [0] : []) : spaces(n)
            }
            v += date.volume + date.volume + Array(repeating: UInt8(ascii: "0"), count: 16) + [0] + date.volume
            v += [1]
            precondition(v.count == 882)
            return padded(v, sectorSize)
        }

        var out = zeros(16 * sectorSize)
        out += descriptor(joliet: false)
        out += descriptor(joliet: true)
        out += padded([255] + Array("CD001".utf8) + [1], sectorSize)
        for (lba, big) in [(rootLBA, false), (rootLBA, true), (jolietRootLBA, false), (jolietRootLBA, true)] {
            out += padded([1, 0] + (big ? be32(lba) : le32(lba)) + (big ? [0, 1] : [1, 0]) + [0, 0], sectorSize)
        }
        out += directory(joliet: false)
        out += directory(joliet: true)
        var data = Data(out)
        for (f, lba) in zip(files, lbas) {
            precondition(data.count == lba * sectorSize)
            data.append(f.data)
            let rest = f.data.isEmpty ? sectorSize : (sectorSize - f.data.count % sectorSize) % sectorSize
            data.append(Data(count: rest))
        }
        precondition(data.count == total * sectorSize)
        return data
    }

    // MARK: Pomoćne

    private static func record(lba: Int, size: Int, isDir: Bool, name: [UInt8], date: Timestamp) -> [UInt8] {
        let length = 33 + name.count + (name.count % 2 == 0 ? 1 : 0)
        var r: [UInt8] = [UInt8(length), 0] + both32(lba) + both32(size) + date.record
        r += [isDir ? 2 : 0, 0, 0] + both16(1) + [UInt8(name.count)] + name
        return padded(r, length)
    }

    private static func le32(_ v: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(v).littleEndian, Array.init) }
    private static func be32(_ v: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(v).bigEndian, Array.init) }
    private static func both32(_ v: Int) -> [UInt8] { le32(v) + be32(v) }
    private static func both16(_ v: Int) -> [UInt8] {
        withUnsafeBytes(of: UInt16(v).littleEndian, Array.init) + withUnsafeBytes(of: UInt16(v).bigEndian, Array.init)
    }
    private static func zeros(_ n: Int) -> [UInt8] { [UInt8](repeating: 0, count: n) }
    private static func spaces(_ n: Int) -> [UInt8] { [UInt8](repeating: 0x20, count: n) }
    private static func padded(_ b: [UInt8], _ n: Int, fill: UInt8 = 0) -> [UInt8] {
        Array((b + [UInt8](repeating: fill, count: max(0, n - b.count))).prefix(n))
    }
    private static func ucs2(_ s: String) -> [UInt8] { s.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } }
    private static func ucs2Padded(_ s: String, _ n: Int) -> [UInt8] {
        var b = ucs2(s)
        while b.count < n { b += [0x00, 0x20] }
        return Array(b.prefix(n))
    }
}

import Foundation

/// Greške pri uvozu/izvozu VM-ova (poruke idu direktno korisniku).
enum TransferError: LocalizedError {
    case unsupported(String)
    case corrupt(String)
    case missingFile(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unsupported(let m): String(localized: "Nije podržano: \(m)")
        case .corrupt(let m): String(localized: "Oštećen ili neispravan fajl: \(m)")
        case .missingFile(let m): String(localized: "Nedostaje fajl: \(m)")
        case .cancelled: String(localized: "Prekinuto.")
        }
    }
}

/// Deljeni prekidač za otkazivanje dugih operacija (konverzija diska, pakovanje).
final class TransferCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func cancel() { lock.lock(); flag = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func check() throws { if isCancelled { throw TransferError.cancelled } }
}

/// Fajl (ili deo fajla, npr. VMDK unutar OVA arhive) iz koga se čita na proizvoljnoj poziciji.
final class RandomFile {
    let url: URL
    let base: UInt64
    let length: UInt64
    private let handle: FileHandle

    init(url: URL, base: UInt64 = 0, length: UInt64? = nil) throws {
        self.url = url
        self.base = base
        do { handle = try FileHandle(forReadingFrom: url) } catch {
            throw TransferError.missingFile(url.lastPathComponent)
        }
        let total = try handle.seekToEnd()
        self.length = length ?? (total > base ? total - base : 0)
    }
    deinit { try? handle.close() }

    /// Čita do `count` bajtova; na kraju fajla vraća manje.
    func read(at offset: UInt64, count: Int) throws -> Data {
        guard offset < length, count > 0 else { return Data() }
        let n = Int(min(UInt64(count), length - offset))
        try handle.seek(toOffset: base + offset)
        return try handle.read(upToCount: n) ?? Data()
    }

    func readExactly(at offset: UInt64, count: Int, what: String) throws -> Data {
        let d = try read(at: offset, count: count)
        guard d.count == count else { throw TransferError.corrupt(what) }
        return d
    }
}

/// Sekvencijalni izlaz sa mogućnošću da se kasnije prepiše raniji deo (zaglavlje).
/// `base` omogućava da se disk upiše direktno unutar tar arhive.
final class OutputFile {
    let handle: FileHandle
    let base: UInt64
    private(set) var position: UInt64 = 0   // relativno na base

    init(handle: FileHandle, base: UInt64) { self.handle = handle; self.base = base }

    static func create(_ url: URL) throws -> FileHandle {
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try FileHandle(forUpdating: url)
    }

    func append(_ data: Data) throws {
        try handle.seek(toOffset: base + position)
        try handle.write(contentsOf: data)
        position += UInt64(data.count)
    }

    func appendZeros(_ count: Int) throws {
        guard count > 0 else { return }
        try append(Data(count: count))
    }

    func write(_ data: Data, at offset: UInt64) throws {
        try handle.seek(toOffset: base + offset)
        try handle.write(contentsOf: data)
        position = max(position, offset + UInt64(data.count))
    }
}

// MARK: - Čitanje/pisanje brojeva

extension Data {
    func le<T: FixedWidthInteger>(_ type: T.Type, _ offset: Int) -> T {
        var v: T = 0
        let start = self.startIndex + offset
        let src = self[start..<start + MemoryLayout<T>.size]
        Swift.withUnsafeMutableBytes(of: &v) { (dst: UnsafeMutableRawBufferPointer) in
            dst.copyBytes(from: src)
        }
        return T(littleEndian: v)
    }
    func be<T: FixedWidthInteger>(_ type: T.Type, _ offset: Int) -> T {
        var v: T = 0
        let start = self.startIndex + offset
        let src = self[start..<start + MemoryLayout<T>.size]
        Swift.withUnsafeMutableBytes(of: &v) { (dst: UnsafeMutableRawBufferPointer) in
            dst.copyBytes(from: src)
        }
        return T(bigEndian: v)
    }
    mutating func putLE<T: FixedWidthInteger>(_ v: T, _ offset: Int) {
        let bytes = Swift.withUnsafeBytes(of: v.littleEndian) { [UInt8]($0) }
        replaceSubrange(startIndex + offset..<startIndex + offset + bytes.count, with: bytes)
    }
    mutating func putBE<T: FixedWidthInteger>(_ v: T, _ offset: Int) {
        let bytes = Swift.withUnsafeBytes(of: v.bigEndian) { [UInt8]($0) }
        replaceSubrange(startIndex + offset..<startIndex + offset + bytes.count, with: bytes)
    }
    mutating func putBytes(_ bytes: [UInt8], _ offset: Int) {
        replaceSubrange(startIndex + offset..<startIndex + offset + bytes.count, with: bytes)
    }

    /// Brza provera da li je blok ceo nula (nealocirani klasteri se ne upisuju).
    var isAllZero: Bool {
        withUnsafeBytes { raw -> Bool in
            var i = 0
            while i + 8 <= raw.count {
                if raw.loadUnaligned(fromByteOffset: i, as: UInt64.self) != 0 { return false }
                i += 8
            }
            while i < raw.count { if raw[i] != 0 { return false }; i += 1 }
            return true
        }
    }
}

func ceilDiv<T: BinaryInteger>(_ a: T, _ b: T) -> T { (a + b - 1) / b }

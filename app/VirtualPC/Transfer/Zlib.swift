import Foundation

/// zlib (libz iz iOS SDK-a, uključen kroz bridging header). VMDK streamOptimized koristi zlib format
/// (RFC 1950), a qcow2 kompresovani klasteri "goli" deflate (RFC 1951, windowBits -12).
enum Zlib {
    /// Kompresuje blok u zlib format (VMDK grain).
    static func compress(_ input: Data, level: Int32 = 6) throws -> Data {
        var outLen = compressBound(uLong(input.count))
        var out = Data(count: Int(outLen))
        let rc = out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compress2(dst.bindMemory(to: Bytef.self).baseAddress, &outLen,
                          src.bindMemory(to: Bytef.self).baseAddress, uLong(input.count), level)
            }
        }
        guard rc == Z_OK else { throw TransferError.corrupt(String(localized: "zlib kompresija (\(rc))")) }
        out.count = Int(outLen)
        return out
    }

    /// Raspakuje tačno do `outputSize` bajtova. `windowBits`: 15 = zlib, -15/-12 = goli deflate,
    /// 47 = automatski zlib ili gzip. Višak ulaza posle kraja toka se ignoriše.
    static func inflate(_ input: Data, outputSize: Int, windowBits: Int32) throws -> Data {
        var stream = z_stream()
        var rc = inflateInit2_(&stream, windowBits, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        guard rc == Z_OK else { throw TransferError.corrupt(String(localized: "zlib init (\(rc))")) }
        defer { inflateEnd(&stream) }
        var out = Data(count: outputSize)
        var produced = 0
        out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = dst.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(outputSize)
                rc = zlib_inflate_all(&stream)
                produced = outputSize - Int(stream.avail_out)
            }
        }
        // Kraj toka, ili pun izlaz (qcow2/VMDK blok je fiksne veličine).
        guard rc == Z_STREAM_END || (produced == outputSize && (rc == Z_OK || rc == Z_BUF_ERROR)) else {
            throw TransferError.corrupt(String(localized: "kompresovani blok (zlib \(rc))"))
        }
        if produced < outputSize { out.resetBytes(in: produced..<outputSize) }
        return out
    }

    private static func zlib_inflate_all(_ s: inout z_stream) -> Int32 {
        var rc: Int32 = Z_OK
        repeat {
            rc = zlib_inflate_step(&s)
        } while rc == Z_OK && s.avail_out > 0 && s.avail_in > 0
        return rc
    }

    private static func zlib_inflate_step(_ s: inout z_stream) -> Int32 {
        // `inflate` je ime i ove funkcije, pa zlib poziv ide kroz pomoćnu funkciju sa drugim imenom.
        zlibInflate(&s, Z_NO_FLUSH)
    }
}

/// zlib-ov `inflate` pod drugim imenom (Zlib.inflate bi ga inače zaklonio).
private let zlibInflate: (UnsafeMutablePointer<z_stream>, Int32) -> Int32 = { inflate($0, $1) }

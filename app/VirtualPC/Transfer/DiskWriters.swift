import Foundation

typealias TransferProgress = (Double) -> Void

/// Pravi samostalan qcow2 (v2, klaster 64 KiB, bez backing fajla) iz bilo kog DiskReader-a.
/// Upisuje se sekvencijalno: podaci, pa L2 tabele, L1 i refcount strukture na kraju, i na kraju zaglavlje.
/// Prazni (nula) klasteri se preskaču, pa je fajl mali koliko i stvarni sadržaj.
enum QCOW2Writer {
    static let clusterBits = 16
    static let clusterSize = 1 << clusterBits

    static func convert(_ reader: DiskReader, to out: OutputFile, cancel: TransferCancellation?,
                        progress: TransferProgress?) throws {
        let cs = UInt64(clusterSize)
        let l2Entries = clusterSize / 8
        let units = ceilDiv(reader.virtualSize, cs)
        let l1Count = Int(ceilDiv(units, UInt64(l2Entries)))
        var l2Tables: [Int: [UInt64]] = [:]
        let copied: UInt64 = 1 << 63

        try out.write(Data(count: clusterSize), at: 0)       // mesto za zaglavlje
        var next: UInt64 = 1
        for i in 0..<units {
            if i % 64 == 0 {
                try cancel?.check()
                progress?(Double(i) / Double(max(units, 1)))
            }
            guard var data = try reader.read(at: i * cs, count: clusterSize), !data.isAllZero else { continue }
            if data.count < clusterSize { data.append(Data(count: clusterSize - data.count)) }
            try out.write(data, at: next * cs)
            let t = Int(i / UInt64(l2Entries))
            if l2Tables[t] == nil { l2Tables[t] = [UInt64](repeating: 0, count: l2Entries) }
            l2Tables[t]![Int(i % UInt64(l2Entries))] = (next * cs) | copied
            next += 1
        }

        var l1 = [UInt64](repeating: 0, count: l1Count)
        for t in l2Tables.keys.sorted() {
            var raw = Data(count: clusterSize)
            for (j, e) in l2Tables[t]!.enumerated() where e != 0 { raw.putBE(e, j * 8) }
            try out.write(raw, at: next * cs)
            l1[t] = (next * cs) | copied
            next += 1
        }
        let l1Offset = next * cs
        let l1Clusters = max(1, ceilDiv(UInt64(l1Count * 8), cs))
        var l1raw = Data(count: Int(l1Clusters * cs))
        for (j, e) in l1.enumerated() where e != 0 { l1raw.putBE(e, j * 8) }
        try out.write(l1raw, at: l1Offset)
        next += l1Clusters

        // Refcount (16-bit): blokovi pokrivaju i sami sebe i tabelu, pa računamo do stabilne vrednosti.
        let perBlock = UInt64(clusterSize / 2)
        var blocks: UInt64 = 1, tableClusters: UInt64 = 1
        while true {
            let total = next + blocks + tableClusters
            let b = ceilDiv(total, perBlock)
            let t = ceilDiv(b * 8, cs)
            if b == blocks && t == tableClusters { break }
            blocks = b; tableClusters = t
        }
        let total = next + blocks + tableClusters
        let blocksStart = next
        for b in 0..<blocks {
            var raw = Data(count: clusterSize)
            let first = b * perBlock
            let count = Int(min(perBlock, total > first ? total - first : 0))
            for k in 0..<count { raw.putBE(UInt16(1), k * 2) }
            try out.write(raw, at: (blocksStart + b) * cs)
        }
        let tableOffset = (blocksStart + blocks) * cs
        var table = Data(count: Int(tableClusters * cs))
        for b in 0..<blocks { table.putBE((blocksStart + b) * cs, Int(b) * 8) }
        try out.write(table, at: tableOffset)

        var h = Data(count: 72)
        h.putBE(UInt32(0x514649fb), 0)
        h.putBE(UInt32(2), 4)
        h.putBE(UInt32(clusterBits), 20)
        h.putBE(reader.virtualSize, 24)
        h.putBE(UInt32(l1Count), 36)
        h.putBE(l1Offset, 40)
        h.putBE(tableOffset, 48)
        h.putBE(UInt32(tableClusters), 56)
        try out.write(h, at: 0)
        progress?(1)
    }
}

/// VMDK "streamOptimized" (kompresovani grain-ovi sa markerima), format koji VirtualBox i VMware
/// koriste u OVA paketima. Piše se strogo redom, pa može direktno u tar arhivu.
enum VMDKStreamWriter {
    static let grainSectors: UInt64 = 128          // 64 KiB
    static let gtEntries = 512

    static func convert(_ reader: DiskReader, to out: OutputFile, fileName: String,
                        adapter: String, cancel: TransferCancellation?, progress: TransferProgress?) throws {
        let grainBytes = Int(grainSectors * 512)
        let capacity = ceilDiv(reader.virtualSize, 512)          // sektori
        let grains = ceilDiv(capacity, grainSectors)
        let gtCount = Int(ceilDiv(grains, UInt64(gtEntries)))
        let descOffset: UInt64 = 1, descSectors: UInt64 = 20
        let overhead: UInt64 = 128

        func header(gdOffset: UInt64) -> Data {
            var h = Data(count: 512)
            h.putLE(UInt32(0x564d444b), 0)
            h.putLE(UInt32(3), 4)
            h.putLE(UInt32(0x30001), 8)              // newline test + compressed + markers
            h.putLE(capacity, 12)
            h.putLE(grainSectors, 20)
            h.putLE(descOffset, 28)
            h.putLE(descSectors, 36)
            h.putLE(UInt32(gtEntries), 44)
            h.putLE(UInt64(0), 48)                    // rgdOffset
            h.putLE(gdOffset, 56)
            h.putLE(overhead, 64)
            h.putBytes([0, 0x0a, 0x20, 0x0d, 0x0a], 72)
            h.putLE(UInt16(1), 77)                    // deflate
            return h
        }
        func marker(_ value: UInt64, size: UInt32, type: UInt32) -> Data {
            var m = Data(count: 512)
            m.putLE(value, 0); m.putLE(size, 8); m.putLE(type, 12)
            return m
        }

        // Geometrija za deskriptor (VirtualBox je samo prikazuje).
        let heads: UInt64 = 16, spt: UInt64 = 63
        let cylinders = min(16383, max(1, capacity / (heads * spt)))
        let cid = String(format: "%08x", UInt32.random(in: 1...UInt32.max))
        let descriptor = """
        # Disk DescriptorFile
        version=1
        CID=\(cid)
        parentCID=ffffffff
        createType="streamOptimized"

        # Extent description
        RW \(capacity) SPARSE "\(fileName)"

        # The disk Data Base
        #DDB

        ddb.virtualHWVersion = "4"
        ddb.adapterType = "\(adapter)"
        ddb.geometry.cylinders = "\(cylinders)"
        ddb.geometry.heads = "\(heads)"
        ddb.geometry.sectors = "\(spt)"
        ddb.uuid.image = "\(UUID().uuidString.lowercased())"
        ddb.uuid.parent = "00000000-0000-0000-0000-000000000000"
        ddb.uuid.modification = "00000000-0000-0000-0000-000000000000"
        ddb.uuid.parentmodification = "00000000-0000-0000-0000-000000000000"

        """
        var desc = Data(descriptor.utf8)
        guard desc.count <= Int(descSectors * 512) else { throw TransferError.corrupt(String(localized: "VMDK deskriptor")) }
        desc.append(Data(count: Int(descSectors * 512) - desc.count))

        try out.append(header(gdOffset: .max))
        try out.append(desc)
        try out.appendZeros(Int((overhead - descOffset - descSectors) * 512))

        var gd = [UInt32](repeating: 0, count: gtCount)
        var gt = [UInt32](repeating: 0, count: gtEntries)
        var gtUsed = false

        func flushGT(_ index: Int) throws {
            defer { gt = [UInt32](repeating: 0, count: gtEntries); gtUsed = false }
            guard gtUsed else { return }                 // prazna tabela se ne piše (GD unos 0)
            try out.append(marker(UInt64(gtEntries * 4 / 512), size: 0, type: 1))
            gd[index] = UInt32(out.position / 512)
            var raw = Data(count: gtEntries * 4)
            for (j, e) in gt.enumerated() { raw.putLE(e, j * 4) }
            try out.append(raw)
        }

        for g in 0..<grains {
            if g % 64 == 0 {
                try cancel?.check()
                progress?(Double(g) / Double(max(grains, 1)))
            }
            if g > 0 && g % UInt64(gtEntries) == 0 { try flushGT(Int(g / UInt64(gtEntries)) - 1) }
            guard var data = try reader.read(at: g * UInt64(grainBytes), count: grainBytes), !data.isAllZero else { continue }
            if data.count < grainBytes { data.append(Data(count: grainBytes - data.count)) }
            let comp = try Zlib.compress(data)
            let sector = out.position / 512
            var block = Data(count: 12)
            block.putLE(g * grainSectors, 0)
            block.putLE(UInt32(comp.count), 8)
            block.append(comp)
            let padded = Int(ceilDiv(UInt64(block.count), 512) * 512)
            block.append(Data(count: padded - block.count))
            try out.append(block)
            gt[Int(g % UInt64(gtEntries))] = UInt32(sector)
            gtUsed = true
        }
        if gtCount > 0 { try flushGT(gtCount - 1) }

        let gdSectors = ceilDiv(UInt64(gtCount * 4), 512)
        try out.append(marker(gdSectors, size: 0, type: 2))
        let gdOffset = out.position / 512
        var gdRaw = Data(count: Int(gdSectors * 512))
        for (j, e) in gd.enumerated() { gdRaw.putLE(e, j * 4) }
        try out.append(gdRaw)
        try out.append(marker(1, size: 0, type: 3))     // footer
        try out.append(header(gdOffset: gdOffset))
        try out.append(Data(count: 512))                 // end-of-stream
        progress?(1)
    }
}

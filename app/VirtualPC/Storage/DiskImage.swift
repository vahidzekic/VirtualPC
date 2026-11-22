import Foundation

/// Pravi prazan qcow2 (v2) disk bez qemu-img: samo header + L1 tabela + refcount struktura.
/// Fajl je mali (nekoliko stotina KB) i raste kako gost piše.
enum DiskImage {
    static func createQcow2(at url: URL, sizeGB: Int) throws {
        let clusterBits: UInt32 = 16
        let clusterSize = UInt64(1) << clusterBits           // 64 KiB
        let size = UInt64(sizeGB) * 1024 * 1024 * 1024
        let l2Entries = clusterSize / 8
        let l1Size = UInt32((size + clusterSize * l2Entries - 1) / (clusterSize * l2Entries))

        // Raspored: [0] header, [1] refcount tabela, [2] refcount blok, [3..] L1 tabela
        let refTableOffset = clusterSize
        let refBlockOffset = clusterSize * 2
        let l1Offset = clusterSize * 3
        let l1Clusters = max(1, (UInt64(l1Size) * 8 + clusterSize - 1) / clusterSize)
        let totalClusters = 3 + l1Clusters

        var file = Data(count: Int(totalClusters * clusterSize))
        func put<T: FixedWidthInteger>(_ v: T, _ off: Int) {
            withUnsafeBytes(of: v.bigEndian) { file.replaceSubrange(off..<off + MemoryLayout<T>.size, with: $0) }
        }
        put(UInt32(0x514649fb), 0)   // "QFI\xfb"
        put(UInt32(2), 4)            // verzija
        put(UInt32(clusterBits), 20)
        put(size, 24)
        put(UInt32(0), 32)           // bez enkripcije
        put(l1Size, 36)
        put(l1Offset, 40)
        put(refTableOffset, 48)
        put(UInt32(1), 56)           // refcount tabela zauzima 1 klaster

        put(refBlockOffset, Int(refTableOffset))
        for i in 0..<totalClusters { put(UInt16(1), Int(refBlockOffset + i * 2)) }

        guard FileManager.default.createFile(atPath: url.path, contents: file) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

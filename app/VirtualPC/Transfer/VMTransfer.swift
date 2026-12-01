import Foundation

/// Šta je pronađeno u fajlovima koje je korisnik izabrao, pre samog uvoza.
/// Korisnik u ImportVMView može da promeni podešavanja (config) pre nego što uvoz počne.
final class ImportPlan: Identifiable {
    enum Source {
        /// VirtualPC arhiva (.vpcvm): fajlovi se samo raspakuju u folder VM-a.
        case native(archive: RandomFile, entries: [Tar.Entry])
        /// Disk iz VirtualBox-a ili samostalan disk: konvertuje se u disk.qcow2.
        case disk(DiskReader, copyAsIs: URL?)
    }

    let id = UUID()
    var config: VMConfiguration
    let formatLabel: String
    let sourceName: String
    var notes: [String]
    let source: Source

    init(config: VMConfiguration, formatLabel: String, sourceName: String, notes: [String], source: Source) {
        self.config = config; self.formatLabel = formatLabel; self.sourceName = sourceName
        self.notes = notes; self.source = source
    }

    /// Koliko bajtova uvoz otprilike čita (za procenu i proveru slobodnog mesta).
    var estimatedBytes: UInt64 {
        switch source {
        case .native(_, let entries): entries.reduce(0) { $0 + $1.size }
        case .disk(let r, _): r.virtualSize
        }
    }
}

enum VMTransfer {
    static let nativeExtension = "vpcvm"
    static let importExtensions = ["vpcvm", "ova", "ovf", "vbox", "vdi", "vmdk", "qcow2", "qcow", "img", "raw"]

    // MARK: - Uvoz: analiza

    /// Pronalazi VM u izabranim fajlovima/folderima. Fajlovi moraju biti dostupni (security scope)
    /// sve dok se uvoz ne završi.
    static func analyze(_ urls: [URL]) throws -> ImportPlan {
        let files = expand(urls)
        guard !files.isEmpty else { throw TransferError.missingFile(String(localized: "nijedan fajl nije izabran")) }
        func ext(_ u: URL) -> String { u.pathExtension.lowercased() }
        func first(_ e: String) -> URL? { files.first { ext($0) == e } }

        if let u = first("vpcvm") { return try analyzeNative(u) }
        if let u = first("ova") { return try analyzeOVA(u) }
        if let u = first("ovf") {
            let m = try VirtualBoxFormat.parseOVF(try Data(contentsOf: u))
            return try plan(for: m, label: "OVF", source: u, resolve: fileResolver(files, near: u))
        }
        if let u = first("vbox") {
            let m = try VirtualBoxFormat.parseVBox(try Data(contentsOf: u))
            let resolve = fileResolver(files, near: u)
            let index = DiskIndex(files: files, resolve: resolve)
            let byUUID: (String) -> RandomFile? = { id in m.media[id].flatMap(resolve) ?? index.file(for: id) }
            return try plan(for: m, label: "VirtualBox (.vbox)", source: u, resolve: resolve, parentByUUID: byUUID)
        }
        let disks = files.filter { ["vdi", "vmdk", "qcow2", "qcow", "img", "raw"].contains(ext($0)) }
        // Kod podeljenog VMDK-a biramo deskriptor, a ne njegove delove (-flat, -s001...).
        let candidates = disks.filter { !isVMDKPart($0.lastPathComponent) }
        guard var disk = candidates.first ?? disks.first else {
            throw TransferError.unsupported(String(localized: "nisam našao VM ni disk. Podržano: .vpcvm, .ova, .ovf, .vbox, .vdi, .vmdk, .qcow2, .img"))
        }
        let resolve = fileResolver(files, near: disk)
        let index = DiskIndex(files: candidates, resolve: resolve)
        // Izabran je osnovni disk zajedno sa snapshot diskovima (bez .vbox): uzimamo poslednji u lancu.
        if let leaf = index.deepestLeaf() { disk = leaf }
        var name = disk.deletingPathExtension().lastPathComponent
        if name.hasPrefix("{"), let base = index.root(of: disk) { name = base.deletingPathExtension().lastPathComponent }
        let m = ForeignMachine(name: name, diskFile: disk.lastPathComponent)
        return try plan(for: m, label: "disk (\(ext(disk)))", source: disk, resolve: resolve,
                        parentByUUID: { index.file(for: $0) })
    }

    private static func analyzeNative(_ url: URL) throws -> ImportPlan {
        let archive = try RandomFile(url: url)
        let entries = try Tar.list(archive)
        guard let cfg = entries.first(where: { ($0.name as NSString).lastPathComponent == "config.json" }) else {
            throw TransferError.corrupt(String(localized: "\(url.lastPathComponent) nema config.json"))
        }
        var config = try JSONDecoder().decode(VMConfiguration.self,
                                              from: try archive.readExactly(at: cfg.offset, count: Int(cfg.size), what: "config.json"))
        config.id = UUID()
        config.createdAt = Date()
        return ImportPlan(config: config, formatLabel: "VirtualPC", sourceName: url.lastPathComponent, notes: [],
                          source: .native(archive: archive, entries: entries))
    }

    private static func analyzeOVA(_ url: URL) throws -> ImportPlan {
        let archive = try RandomFile(url: url)
        let entries = try Tar.list(archive)
        guard let ovf = entries.first(where: { $0.name.lowercased().hasSuffix(".ovf") }) else {
            throw TransferError.corrupt(String(localized: "OVA bez .ovf deskriptora"))
        }
        let m = try VirtualBoxFormat.parseOVF(try archive.readExactly(at: ovf.offset, count: Int(ovf.size), what: "OVF"))
        let resolve: (String) -> RandomFile? = { name in
            let key = baseName(name)
            guard let e = entries.first(where: { baseName($0.name) == key }) else { return nil }
            return try? RandomFile(url: url, base: e.offset, length: e.size)
        }
        return try plan(for: m, label: "OVA", source: url, resolve: resolve)
    }

    private static func plan(for m: ForeignMachine, label: String, source: URL,
                             resolve: @escaping (String) -> RandomFile?,
                             parentByUUID: ((String) -> RandomFile?)? = nil) throws -> ImportPlan {
        guard let diskName = m.diskFile else {
            throw TransferError.unsupported(String(localized: "VM nema hard disk"))
        }
        if diskName.lowercased().hasSuffix(".gz") {
            throw TransferError.unsupported(String(localized: "kompresovan disk u OVF paketu (.gz)"))
        }
        guard let file = resolve(diskName) else {
            throw TransferError.missingFile(String(localized: "\(baseName(diskName)). Izaberi i disk (ili ceo folder VM-a) zajedno sa \(source.lastPathComponent)."))
        }
        let reader = try DiskOpener.open(file, resolve: resolve, parentByUUID: parentByUUID)
        var config = VirtualBoxFormat.configuration(for: m)
        config.diskSizeGB = Int(max(1, ceilDiv(reader.virtualSize, UInt64(1) << 30)))
        var notes = m.notes
        let chain = DiskOpener.chainLength(reader)
        if chain > 1, reader is DifferencingDisk {
            notes.append(String(localized: "Snapshot lanac od \(chain) diskova se spaja u jedan disk."))
        }
        if m.extraDisks > 0 { notes.append(String(localized: "VM ima još \(m.extraDisks) disk(a); uvozi se samo prvi.")) }
        // qcow2 bez backing fajla se kopira kakav jeste (brže); sve ostalo se konvertuje.
        var copyAsIs: URL?
        if let q = reader as? QCOW2Reader, q.backing == nil, file.base == 0 { copyAsIs = file.url }
        return ImportPlan(config: config, formatLabel: label, sourceName: source.lastPathComponent,
                          notes: notes, source: .disk(reader, copyAsIs: copyAsIs))
    }

    /// Folderi se zamenjuju fajlovima u njima (do 3 nivoa, npr. "VirtualBox VMs/XP/Snapshots").
    private static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                guard let en = fm.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else { continue }
                for case let f as URL in en {
                    if en.level > 3 { en.skipDescendants(); continue }
                    if (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(f) }
                }
            } else {
                out.append(u)
            }
        }
        return out
    }

    /// Ime fajla iz putanje koja može biti i Windows putanja (C:\VMs\XP\XP.vdi).
    static func baseName(_ path: String) -> String {
        (path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path).lowercased()
    }

    private static func isVMDKPart(_ name: String) -> Bool {
        let n = name.lowercased()
        if n.hasSuffix("-flat.vmdk") { return true }
        return n.range(of: #"-[sf]\d{3}\.vmdk$"#, options: .regularExpression) != nil
    }

    /// UUID-ovi VDI/VMDK diskova među izabranim fajlovima (čita samo zaglavlja, lenjo).
    final class DiskIndex {
        private let files: [URL]
        private let resolve: (String) -> RandomFile?
        private lazy var entries: [(url: URL, uuid: String?, parent: String?)] = files.compactMap { u in
            guard ["vdi", "vmdk"].contains(u.pathExtension.lowercased()),
                  let f = try? RandomFile(url: u), let id = DiskOpener.identify(f, resolve: resolve) else { return nil }
            return (u, id.uuid, id.parent)
        }
        init(files: [URL], resolve: @escaping (String) -> RandomFile?) { self.files = files; self.resolve = resolve }

        func file(for uuid: String) -> RandomFile? {
            entries.first { $0.uuid == uuid }.flatMap { try? RandomFile(url: $0.url) }
        }

        private func depth(_ e: (url: URL, uuid: String?, parent: String?)) -> Int {
            var d = 0, cur = e.parent
            while let p = cur, d < DiskOpener.maxChain, let next = entries.first(where: { $0.uuid == p }) {
                d += 1; cur = next.parent
            }
            return d
        }

        /// Ako ima snapshot diskova: najdublji disk koji nije roditelj nijednom drugom (trenutno stanje).
        func deepestLeaf() -> URL? {
            guard entries.contains(where: { $0.parent != nil }) else { return nil }
            let parents = Set(entries.compactMap { $0.parent })
            let leaves = entries.filter { $0.uuid.map { !parents.contains($0) } ?? true }
            return leaves.max { depth($0) < depth($1) }?.url
        }

        /// Osnovni disk lanca kome pripada `url` (za ime VM-a).
        func root(of url: URL) -> URL? {
            guard var cur = entries.first(where: { $0.url == url }) else { return nil }
            var n = 0
            while let p = cur.parent, n < DiskOpener.maxChain, let next = entries.first(where: { $0.uuid == p }) {
                cur = next; n += 1
            }
            return cur.url
        }
    }

    private static func fileResolver(_ files: [URL], near primary: URL) -> (String) -> RandomFile? {
        { name in
            let key = baseName(name)
            if let u = files.first(where: { $0.lastPathComponent.lowercased() == key }) { return try? RandomFile(url: u) }
            // Relativna putanja do istog foldera (radi kad aplikacija ima pristup folderu).
            let rel = primary.deletingLastPathComponent().appendingPathComponent(name.replacingOccurrences(of: "\\", with: "/"))
            if FileManager.default.fileExists(atPath: rel.path) { return try? RandomFile(url: rel) }
            return nil
        }
    }

    // MARK: - Uvoz: izvršavanje

    /// Pravi folder VM-a (`vmsRoot/<id>`) sa diskom i ostalim fajlovima; config.json upisuje pozivalac
    /// (VMStore.save) tek kad je sve gotovo, pa se nedovršen uvoz nikad ne pojavi u listi.
    static func runImport(_ plan: ImportPlan, vmsRoot: URL, cancel: TransferCancellation,
                          progress: @escaping TransferProgress) throws -> VMConfiguration {
        var config = plan.config
        let folder = vmsRoot.appendingPathComponent(config.id.uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            switch plan.source {
            case .native(let archive, let entries):
                let total = max(1, entries.reduce(UInt64(0)) { $0 + $1.size })
                var done: UInt64 = 0
                for e in entries {
                    let name = (e.name as NSString).lastPathComponent
                    guard !name.isEmpty, name != "config.json", !name.hasPrefix("."), !name.contains("..") else { continue }
                    let out = OutputFile(handle: try OutputFile.create(folder.appendingPathComponent(name)), base: 0)
                    var pos: UInt64 = 0
                    while pos < e.size {
                        try cancel.check()
                        let chunk = try archive.read(at: e.offset + pos, count: Int(min(4 << 20, e.size - pos)))
                        guard !chunk.isEmpty else { throw TransferError.corrupt(String(localized: "arhiva je kraća nego što treba")) }
                        try out.append(chunk)
                        pos += UInt64(chunk.count)
                        done += UInt64(chunk.count)
                        progress(Double(done) / Double(total))
                    }
                    try out.handle.close()
                }
            case .disk(let reader, let copyAsIs):
                let dest = folder.appendingPathComponent(VMConfiguration.diskFileName)
                if let src = copyAsIs {
                    try fm.copyItem(at: src, to: dest)
                } else {
                    let handle = try OutputFile.create(dest)
                    defer { try? handle.close() }
                    try QCOW2Writer.convert(reader, to: OutputFile(handle: handle, base: 0), cancel: cancel, progress: progress)
                }
                config.isoFileName = nil
                config.baseImageFileName = nil
                config.seedFileName = nil
            }
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        progress(1)
        return config
    }

    // MARK: - Izvoz

    enum ExportFormat: String, CaseIterable, Identifiable {
        case native, ova
        var id: String { rawValue }
        var label: String { self == .native ? String(localized: "VirtualPC paket (.vpcvm)") : "VirtualBox (.ova)" }
        var fileExtension: String { self == .native ? VMTransfer.nativeExtension : "ova" }
    }

    /// Ime fajla bez znakova koji smetaju fajl sistemu; za imena unutar OVA samo ASCII.
    static func safeFileName(_ name: String, asciiOnly: Bool = false) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if asciiOnly {
            s = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
                .replacingOccurrences(of: "đ", with: "dj")
            s = String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" })
        }
        s = String(s.trimmingCharacters(in: .whitespaces).prefix(60))
        return s.isEmpty ? "VM" : s
    }

    /// `folder` = folder VM-a (config.json, disk.qcow2, ISO, cloud image, seed).
    static func export(_ vm: VMConfiguration, folder: URL, format: ExportFormat, to dest: URL,
                       cancel: TransferCancellation, progress: @escaping TransferProgress) throws {
        do {
            switch format {
            case .native: try exportNative(vm, folder: folder, to: dest, cancel: cancel, progress: progress)
            case .ova: try exportOVA(vm, folder: folder, to: dest, cancel: cancel, progress: progress)
            }
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }

    private static func exportNative(_ vm: VMConfiguration, folder: URL, to dest: URL,
                                     cancel: TransferCancellation, progress: @escaping TransferProgress) throws {
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
            .filter { u in
                let n = u.lastPathComponent
                return n != "config.json" && !n.hasPrefix(".") && !n.hasSuffix(".sock")
                    && (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let total = max(1, files.reduce(UInt64(0)) { $0 + UInt64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) })
        let tar = try Tar.Writer(url: dest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try tar.addFile(name: "config.json", data: try encoder.encode(vm))
        var done: UInt64 = 0
        for f in files {
            try tar.addFile(name: f.lastPathComponent, copying: f, cancel: cancel) { n in
                done += n
                progress(Double(done) / Double(total))
            }
        }
        try tar.finish()
        progress(1)
    }

    private static func exportOVA(_ vm: VMConfiguration, folder: URL, to dest: URL,
                                  cancel: TransferCancellation, progress: @escaping TransferProgress) throws {
        let diskURL = folder.appendingPathComponent(VMConfiguration.diskFileName)
        let resolve: (String) -> RandomFile? = { name in
            try? RandomFile(url: folder.appendingPathComponent((name as NSString).lastPathComponent))
        }
        // Overlay preko cloud image-a se "spljošti": VMDK dobija ceo sadržaj diska.
        let reader = try DiskOpener.open(try RandomFile(url: diskURL), resolve: resolve)
        let base = safeFileName(vm.name, asciiOnly: true)
        let vmdkName = "\(base)-disk001.vmdk"
        let ovf = VirtualBoxFormat.makeOVF(for: vm, diskFile: vmdkName, diskCapacity: reader.virtualSize)
        let tar = try Tar.Writer(url: dest)
        try tar.addFile(name: "\(base).ovf", data: Data(ovf.utf8))
        try tar.addFile(name: vmdkName) { out in
            try VMDKStreamWriter.convert(reader, to: out, fileName: vmdkName, adapter: "ide",
                                         cancel: cancel, progress: progress)
        }
        try tar.finish()
    }
}

import Foundation

/// Čuva VM-ove kao foldere u Documents/VMs/<uuid>/ sa config.json, disk.qcow2 i ISO fajlom.
@MainActor
final class VMStore: ObservableObject {
    @Published private(set) var machines: [VMConfiguration] = []
    /// Poslednji VM napravljen šablonom (lista ga odmah selektuje).
    @Published var lastCreatedID: UUID?

    let root: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("VMs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    init() { reload() }

    func folder(for vm: VMConfiguration) -> URL { root.appendingPathComponent(vm.id.uuidString, isDirectory: true) }
    func diskURL(for vm: VMConfiguration) -> URL { folder(for: vm).appendingPathComponent(VMConfiguration.diskFileName) }
    func isoURL(for vm: VMConfiguration) -> URL? { vm.isoFileName.map { folder(for: vm).appendingPathComponent($0) } }
    func seedURL(for vm: VMConfiguration) -> URL? {
        vm.seedFileName.map { folder(for: vm).appendingPathComponent($0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Napravi disk ako ne postoji (npr. VM folder iskopiran sa Mac-a samo sa config.json + cloud image).
    /// Sa cloud image-om disk je overlay: backing fajl je relativno ime u istom folderu.
    func ensureDisk(for vm: VMConfiguration) throws {
        let disk = diskURL(for: vm)
        guard !FileManager.default.fileExists(atPath: disk.path) else { return }
        try DiskImage.createQcow2(at: disk, sizeGB: vm.diskSizeGB, backingFile: vm.baseImageFileName)
    }

    func reload() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        machines = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("config.json")) else { return nil }
            return try? JSONDecoder().decode(VMConfiguration.self, from: data)
        }.sorted { $0.createdAt < $1.createdAt }
    }

    func create(_ vm: VMConfiguration, importingISO iso: URL?) throws {
        var vm = vm
        let dir = folder(for: vm)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let iso {
            let scoped = iso.startAccessingSecurityScopedResource()
            defer { if scoped { iso.stopAccessingSecurityScopedResource() } }
            let dest = dir.appendingPathComponent(iso.lastPathComponent)
            try FileManager.default.copyItem(at: iso, to: dest)
            vm.isoFileName = iso.lastPathComponent
        }
        try save(vm)
        try ensureDisk(for: vm)
    }

    /// Novi VM čije fajlove (npr. cloud image + seed) postavlja `prepare` u folder VM-a, pre diska.
    /// Ako nešto ne uspe, folder se briše, pa u listi ne ostaje polovičan VM.
    func create(_ vm: VMConfiguration, prepare: (URL) throws -> Void) throws {
        let dir = folder(for: vm)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try prepare(dir)
            try save(vm)
            try ensureDisk(for: vm)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            reload()
            throw error
        }
    }

    func save(_ vm: VMConfiguration) throws {
        let data = try JSONEncoder().encode(vm)
        try data.write(to: folder(for: vm).appendingPathComponent("config.json"), options: .atomic)
        reload()
    }

    func delete(_ vm: VMConfiguration) throws {
        try FileManager.default.removeItem(at: folder(for: vm))
        reload()
    }
}

import Foundation

enum VMArchitecture: String, Codable, CaseIterable, Identifiable {
    case aarch64, x86_64, i386
    var id: String { rawValue }
    /// Ime se poklapa sa bibliotekom: libqemu-<rawValue>-softmmu.dylib.
    var qemuSystem: String { "qemu-system-\(rawValue)" }
    /// Ime u libqemu-<arch>-softmmu.dylib.
    var qemuArch: String { rawValue }
    var isX86: Bool { self != .aarch64 }
    var label: String {
        switch self {
        case .aarch64: String(localized: "ARM64 (brže na iPhone-u)")
        case .x86_64: String(localized: "x86 64-bit (sporije)")
        case .i386: String(localized: "x86 32-bit (Windows 9x/XP, DOS)")
        }
    }
}

/// Koji virtuelni hardver VM dobija.
/// - modern: virtio disk/mreža (Linux, novi Windows sa drajverima)
/// - legacyPC: klasičan PC iz 90-ih koji stari sistemi prepoznaju bez drajvera
///   (IDE, Cirrus VGA, NE2000, Sound Blaster 16, PS/2 miš i tastatura)
/// - windowsXP: PC iz ranih 2000-ih za Windows 2000/XP (IDE, Cirrus, RTL8139, AC'97, USB tablet)
enum VMHardwareProfile: String, Codable, CaseIterable, Identifiable {
    case modern, legacyPC, windowsXP
    var id: String { rawValue }
    var label: String {
        switch self {
        case .modern: String(localized: "Moderan (virtio)")
        case .legacyPC: String(localized: "Klasični PC, Win9x (IDE, Cirrus, SB16)")
        case .windowsXP: String(localized: "Windows 2000/XP (IDE, Cirrus, AC'97)")
        }
    }
}

enum VMDisplayMode: String, Codable, CaseIterable, Identifiable {
    case serialConsole, graphical
    var id: String { rawValue }
    var label: String { self == .serialConsole ? String(localized: "Serijska konzola") : String(localized: "Grafički ekran") }
}

struct VMConfiguration: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var architecture: VMArchitecture = .aarch64
    var cpuCores: Int = 2
    var memoryMB: Int = 1024
    var diskSizeGB: Int = 8
    var isoFileName: String?          // ISO kopiran u folder VM-a
    var display: VMDisplayMode = .serialConsole
    var portForwards: [PortForward] = []
    var keepRunningInBackground = true
    var hardware: VMHardwareProfile = .modern
    /// Pokreni sa CD-a (instalacija). Posle instalacije se isključuje da bi VM bootovao sa diska.
    var bootFromCD = true
    /// Cloud image (npr. Ubuntu noble-server-cloudimg-arm64.img) u folderu VM-a. Disk je tada qcow2
    /// overlay preko njega, velik diskSizeGB, pa nema instalacije: VM odmah bootuje.
    var baseImageFileName: String?
    /// cloud-init NoCloud seed (ISO sa labelom "cidata": korisnik, lozinka, SSH) u folderu VM-a.
    var seedFileName: String?
    /// Snapshot-ovi obrisani dok je VM bio ugašen. Bez QEMU-a ne možemo bezbedno da menjamo qcow2,
    /// pa ih QEMU briše (delvm) odmah po sledećem pokretanju, a do tada se ne prikazuju.
    var pendingSnapshotDeletes: [String] = []
    /// Korisnik koga je napravio cloud-init (za tačnu ssh komandu). nil = "ubuntu".
    var sshUser: String?
    var createdAt = Date()

    static let diskFileName = "disk.qcow2"

    enum CodingKeys: String, CodingKey {
        case id, name, architecture, cpuCores, memoryMB, diskSizeGB, isoFileName, display,
             portForwards, keepRunningInBackground, hardware, bootFromCD, baseImageFileName, seedFileName,
             pendingSnapshotDeletes, sshUser, createdAt
    }

    init(id: UUID = UUID(), name: String, architecture: VMArchitecture = .aarch64, cpuCores: Int = 2,
         memoryMB: Int = 1024, diskSizeGB: Int = 8, isoFileName: String? = nil,
         display: VMDisplayMode = .serialConsole, portForwards: [PortForward] = [],
         keepRunningInBackground: Bool = true, hardware: VMHardwareProfile = .modern,
         bootFromCD: Bool = true, baseImageFileName: String? = nil, seedFileName: String? = nil,
         pendingSnapshotDeletes: [String] = [], createdAt: Date = Date()) {
        self.id = id; self.name = name; self.architecture = architecture; self.cpuCores = cpuCores
        self.memoryMB = memoryMB; self.diskSizeGB = diskSizeGB; self.isoFileName = isoFileName
        self.display = display; self.portForwards = portForwards
        self.keepRunningInBackground = keepRunningInBackground; self.hardware = hardware
        self.bootFromCD = bootFromCD; self.createdAt = createdAt
        self.baseImageFileName = baseImageFileName; self.seedFileName = seedFileName
        self.pendingSnapshotDeletes = pendingSnapshotDeletes
    }

    /// VM-ovi sačuvani pre dodavanja mreže nemaju nova polja, pa ih čitamo sa podrazumevanim vrednostima.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  name: try c.decode(String.self, forKey: .name),
                  architecture: try c.decode(VMArchitecture.self, forKey: .architecture),
                  cpuCores: try c.decode(Int.self, forKey: .cpuCores),
                  memoryMB: try c.decode(Int.self, forKey: .memoryMB),
                  diskSizeGB: try c.decode(Int.self, forKey: .diskSizeGB),
                  isoFileName: try c.decodeIfPresent(String.self, forKey: .isoFileName),
                  display: try c.decode(VMDisplayMode.self, forKey: .display),
                  portForwards: try c.decodeIfPresent([PortForward].self, forKey: .portForwards) ?? [],
                  keepRunningInBackground: try c.decodeIfPresent(Bool.self, forKey: .keepRunningInBackground) ?? true,
                  hardware: try c.decodeIfPresent(VMHardwareProfile.self, forKey: .hardware) ?? .modern,
                  bootFromCD: try c.decodeIfPresent(Bool.self, forKey: .bootFromCD) ?? true,
                  baseImageFileName: try c.decodeIfPresent(String.self, forKey: .baseImageFileName),
                  seedFileName: try c.decodeIfPresent(String.self, forKey: .seedFileName),
                  pendingSnapshotDeletes: try c.decodeIfPresent([String].self, forKey: .pendingSnapshotDeletes) ?? [],
                  createdAt: try c.decode(Date.self, forKey: .createdAt))
        sshUser = try c.decodeIfPresent(String.self, forKey: .sshUser)
    }

    /// Port za SSH sa Mac-a, ako postoji pravilo za gost port 22.
    var sshHostPort: Int? { portForwards.first { $0.guestPort == 22 }?.hostPort }

    /// Šablon za prvi pravi VM: Ubuntu Server (ARM64) sa SSH-om na portu 2222.
    static func ubuntuServer() -> VMConfiguration {
        VMConfiguration(name: "Ubuntu Server", architecture: .aarch64, cpuCores: 2,
                        memoryMB: 2048, diskSizeGB: 16, display: .serialConsole,
                        portForwards: [PortForward(hostPort: 2222, guestPort: 22)])
    }
    static let ubuntuISOURL = URL(string: "https://ubuntu.com/download/server/arm")!

    /// Šablon za Windows 98 (ISO donosi korisnik). Win98 vidi samo jedno jezgro, a sa više od
    /// 512 MB RAM-a ume da se ne pokrene, pa je 256 MB sigurna vrednost. 2 GB disk staje u FAT32.
    static func windows98() -> VMConfiguration {
        VMConfiguration(name: "Windows 98", architecture: .i386, cpuCores: 1,
                        memoryMB: 256, diskSizeGB: 2, display: .graphical,
                        keepRunningInBackground: true, hardware: .legacyPC, bootFromCD: true)
    }

    /// Šablon za Windows XP (32-bit, ISO donosi korisnik). XP radi dobro sa 512 MB; 10 GB je dovoljno
    /// za sistem i programe. Jedno jezgro: instalacija bira HAL prema broju CPU-a, pa je ovo najsigurnije.
    static func windowsXP() -> VMConfiguration {
        VMConfiguration(name: "Windows XP", architecture: .i386, cpuCores: 1,
                        memoryMB: 512, diskSizeGB: 10, display: .graphical,
                        keepRunningInBackground: true, hardware: .windowsXP, bootFromCD: true)
    }
}

/// Prosleđivanje TCP porta: <IP telefona>:hostPort → gost:guestPort (QEMU user-net hostfwd).
struct PortForward: Codable, Hashable, Identifiable {
    var id = UUID()
    var hostPort: Int
    var guestPort: Int
}

enum VMState: Equatable {
    case stopped, starting, running, paused, stopping
    case failed(String)

    /// QEMU radi (gost se izvršava ili je pauziran): tada rade snapshot-ovi i čuvanje stanja.
    var isActive: Bool { self == .running || self == .paused }
    var isFailed: Bool { if case .failed = self { true } else { false } }

    var label: String {
        switch self {
        case .stopped: String(localized: "Zaustavljen")
        case .starting: String(localized: "Pokreće se")
        case .running: String(localized: "Radi")
        case .paused: String(localized: "Pauziran")
        case .stopping: String(localized: "Zaustavlja se")
        case .failed(let m): String(localized: "Greška: \(m)")
        }
    }
}

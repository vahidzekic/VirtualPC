import Foundation

enum VMArchitecture: String, Codable, CaseIterable, Identifiable {
    case aarch64, x86_64
    var id: String { rawValue }
    var qemuSystem: String { "qemu-system-\(rawValue)" }
    var label: String { self == .aarch64 ? "ARM64 (brže na iPhone-u)" : "x86_64 (sporije)" }
}

enum VMDisplayMode: String, Codable, CaseIterable, Identifiable {
    case serialConsole, graphical
    var id: String { rawValue }
    var label: String { self == .serialConsole ? "Serijska konzola" : "Grafički ekran" }
}

struct VMConfiguration: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var architecture: VMArchitecture = .aarch64
    var cpuCores: Int = 2
    var memoryMB: Int = 1024
    var diskSizeGB: Int = 8
    var isoFileName: String?
    var display: VMDisplayMode = .serialConsole
    var createdAt = Date()

    static let diskFileName = "disk.qcow2"
}

enum VMState: Equatable {
    case stopped, starting, running, stopping
    case failed(String)

    var label: String {
        switch self {
        case .stopped: "Zaustavljen"
        case .starting: "Pokreće se"
        case .running: "Radi"
        case .stopping: "Zaustavlja se"
        case .failed(let m): "Greška: \(m)"
        }
    }
}

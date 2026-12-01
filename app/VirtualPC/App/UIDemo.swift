#if DEBUG
import Foundation

/// Podaci za snimke ekrana u simulatoru (samo Debug), da bi se izgled proverio bez pravog VM-a:
/// - `-uiDemo`: napravi Ubuntu, Windows 98 i Alpine VM ako je lista prazna
/// - `-uiSelect <ime>`: otvori taj VM
/// - `-uiDemoImport`: otvori ekran uvoza za mali VDI/qcow2 disk
/// - `-uiDemoExport`: prikaži ekran "Izvezeno"
/// - `-uiDemoProgress`: prikaži karticu napretka
/// Uz `-uiFrame 466x678 -uiInset 84` (vidi AdaptiveLayout.swift) dobija se tačan prozor iPhone Duo-a.
@MainActor
enum UIDemo {
    static func has(_ flag: String) -> Bool { ProcessInfo.processInfo.arguments.contains(flag) }
    static func value(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func setUp(store: VMStore, transfer: TransferCenter) {
        if has("-uiDemo"), store.machines.isEmpty {
            var alpine = VMConfiguration(name: "Alpine", memoryMB: 512, diskSizeGB: 2)
            alpine.createdAt = Date().addingTimeInterval(-30)
            var win = VMConfiguration.windows98()
            win.createdAt = Date().addingTimeInterval(-20)
            for vm in [alpine, win, VMConfiguration.ubuntuServer()] {
                try? store.create(vm, importingISO: nil)
            }
        }
        let tmp = FileManager.default.temporaryDirectory
        if has("-uiDemoImport") {
            let disk = tmp.appendingPathComponent("Debian 12 (VirtualBox).qcow2")
            try? FileManager.default.removeItem(at: disk)
            try? DiskImage.createQcow2(at: disk, sizeGB: 20)
            transfer.analyze([disk])
        }
        if has("-uiDemoExport") {
            let file = tmp.appendingPathComponent("Ubuntu Server.ova")
            FileManager.default.createFile(atPath: file.path, contents: Data(count: 3_400_000))
            transfer.finishedExport = file
        }
        if has("-uiDemoProgress") {
            transfer.job = .init(title: String(localized: "Konvertujem disk za „\("Debian 12")“…"), progress: 0.42, cancel: TransferCancellation())
        }
    }
}
#endif

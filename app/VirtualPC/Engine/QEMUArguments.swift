import Foundation

/// Pravi QEMU komandnu liniju iz konfiguracije VM-a.
struct QEMUArguments {
    let vm: VMConfiguration
    let disk: URL
    let iso: URL?
    let firmware: URL?          // npr. edk2-aarch64-code.fd iz bundle-a
    let useJIT: Bool
    let serialSocket: URL       // unix socket za konzolu
    let qmpSocket: URL          // unix socket za upravljanje (stop, status)

    var arguments: [String] {
        var a = [vm.architecture.qemuSystem]
        switch vm.architecture {
        case .aarch64: a += ["-M", "virt", "-cpu", "max"]
        case .x86_64:  a += ["-M", "q35", "-cpu", "max"]
        }
        // Bez JIT-a QEMU mora koristiti TCI interpreter (build sa --enable-tcg-interpreter).
        a += ["-accel", useJIT ? "tcg,thread=multi,split-wx=on,tb-size=\(JITManager.regionSize / 1_048_576)" : "tcg,thread=single"]
        a += ["-smp", "\(vm.cpuCores)", "-m", "\(vm.memoryMB)"]
        if let firmware { a += ["-bios", firmware.path] }
        a += ["-drive", "if=none,id=hd0,format=qcow2,file=\(disk.path)",
              "-device", "virtio-blk-pci,drive=hd0"]
        if let iso {
            a += ["-drive", "if=none,id=cd0,media=cdrom,readonly=on,file=\(iso.path)",
                  "-device", "virtio-scsi-pci", "-device", "scsi-cd,drive=cd0"]
        }
        // hostfwd sluša na svim adresama telefona, pa je VM dostupan sa Mac-a na istoj Wi-Fi mreži.
        let fwd = vm.portForwards.map { ",hostfwd=tcp::\($0.hostPort)-:\($0.guestPort)" }.joined()
        a += ["-netdev", "user,id=net0\(fwd)", "-device", "virtio-net-pci,netdev=net0"]
        a += ["-chardev", "socket,id=ser0,path=\(serialSocket.path),server=on,wait=off",
              "-serial", "chardev:ser0"]
        a += ["-qmp", "unix:\(qmpSocket.path),server=on,wait=off"]
        if vm.display == .serialConsole {
            a += ["-nographic"]
        } else {
            a += ["-device", "ramfb", "-vnc", "unix:\(serialSocket.path.replacingOccurrences(of: "-s.sock", with: "-v.sock"))"]
        }
        return a
    }
}

import Foundation

struct QEMUArguments {
    let vm: VMConfiguration
    let disk: URL
    let iso: URL?
    let firmware: URL?
    let useJIT: Bool
    let serialSocket: URL
    let qmpSocket: URL

    var arguments: [String] {
        var a = [vm.architecture.qemuSystem]
        switch vm.architecture {
        case .aarch64: a += ["-M", "virt", "-cpu", "max"]
        case .x86_64:  a += ["-M", "q35", "-cpu", "max"]
        }
        a += ["-accel", useJIT ? "tcg,thread=multi,tb-size=256" : "tcg,thread=single"]
        a += ["-smp", "\(vm.cpuCores)", "-m", "\(vm.memoryMB)"]
        if let firmware { a += ["-bios", firmware.path] }
        a += ["-drive", "if=none,id=hd0,format=qcow2,file=\(disk.path)",
              "-device", "virtio-blk-pci,drive=hd0"]
        if let iso {
            a += ["-drive", "if=none,id=cd0,media=cdrom,readonly=on,file=\(iso.path)",
                  "-device", "virtio-scsi-pci", "-device", "scsi-cd,drive=cd0"]
        }
        a += ["-netdev", "user,id=net0", "-device", "virtio-net-pci,netdev=net0"]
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

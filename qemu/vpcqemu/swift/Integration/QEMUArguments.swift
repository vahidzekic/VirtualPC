// Suggested replacement for VirtualPC/Engine/QEMUArguments.swift.
// Changes vs. the current file:
//   - JIT: tcg,thread=multi,tb-size=256,split-wx=on (UTM uses split-wx=on
//     whenever there is no real JIT entitlement, i.e. debugger-JIT / StikDebug)
//   - TCI: tcg,thread=single (no split-wx: the interpreter has no code buffer)
//   - networking: user-mode (slirp) NIC with SSH forward on all interfaces:
//       -netdev user,id=net0,hostfwd=tcp:0.0.0.0:2222-:22
//     => from a Mac on the same Wi-Fi: ssh -p 2222 user@<iphone-ip>
//   - serial console: -display none instead of -nographic (-nographic also
//     muxes the monitor onto stdio, which iOS apps do not have)
import Foundation

struct QEMUArguments {
    let vm: VMConfiguration
    let disk: URL
    let iso: URL?
    let firmware: URL?
    let useJIT: Bool
    let serialSocket: URL
    let qmpSocket: URL
    /// Host (iPhone) TCP port forwarded to guest port 22. nil = no forward.
    var sshHostPort: Int? = 2222
    /// Extra forwards, e.g. [(8080, 80)].
    var extraForwards: [(host: Int, guest: Int)] = []

    var accel: String {
        useJIT ? "tcg,thread=multi,tb-size=256,split-wx=on" : "tcg,thread=single,tb-size=64"
    }

    var netdev: String {
        var s = "user,id=net0"
        if let sshHostPort { s += ",hostfwd=tcp:0.0.0.0:\(sshHostPort)-:22" }
        for f in extraForwards { s += ",hostfwd=tcp:0.0.0.0:\(f.host)-:\(f.guest)" }
        return s
    }

    var arguments: [String] {
        var a = [vm.architecture.qemuSystem]           // argv[0]
        switch vm.architecture {
        case .aarch64: a += ["-M", "virt", "-cpu", "max"]
        case .x86_64:  a += ["-M", "q35", "-cpu", "max"]
        }
        a += ["-accel", accel]
        a += ["-smp", "\(vm.cpuCores)", "-m", "\(vm.memoryMB)"]
        if let firmware { a += ["-bios", firmware.path] }
        a += ["-drive", "if=none,id=hd0,format=qcow2,file=\(disk.path)",
              "-device", "virtio-blk-pci,drive=hd0"]
        if let iso {
            a += ["-drive", "if=none,id=cd0,media=cdrom,readonly=on,file=\(iso.path)",
                  "-device", "virtio-scsi-pci", "-device", "scsi-cd,drive=cd0"]
        }
        a += ["-netdev", netdev, "-device", "virtio-net-pci,netdev=net0"]
        a += ["-chardev", "socket,id=ser0,path=\(serialSocket.path),server=on,wait=off",
              "-serial", "chardev:ser0"]
        a += ["-qmp", "unix:\(qmpSocket.path),server=on,wait=off"]
        a += ["-monitor", "none", "-parallel", "none"]
        if vm.display == .serialConsole {
            a += ["-display", "none"]
        } else {
            a += ["-device", "ramfb",
                  "-vnc", "unix:\(serialSocket.path.replacingOccurrences(of: "-s.sock", with: "-v.sock"))"]
        }
        return a
    }
}

import Foundation

/// Pravi QEMU komandnu liniju iz konfiguracije VM-a.
struct QEMUArguments {
    let vm: VMConfiguration
    let disk: URL
    let iso: URL?
    var seed: URL? = nil        // cloud-init NoCloud seed (ISO "cidata")
    let firmware: URL?          // npr. edk2-aarch64-code.fd iz bundle-a (samo ARM64)
    let dataDir: URL?           // QEMU share/ (SeaBIOS, VGA BIOS, option ROM-ovi za x86)
    let useJIT: Bool
    let serialSocket: URL       // unix socket za konzolu
    let qmpSocket: URL          // unix socket za upravljanje (stop, status)
    let vncSocket: URL          // unix socket za grafički ekran (VNC)

    /// QEMU audio backend. iOS build nema coreaudio (samo macOS), pa je "none": zvuk se ipak čuje jer ga
    /// VNC preuzima (audiodev=snd0 na -vnc) i aplikacija ga pušta. Ako qemu/ doda nativni iOS backend,
    /// ovde ide "ios", a VNC zvuk se tada isključuje u VNCSession (soundEnabled).
    static let audioDriver = "none"

    var arguments: [String] {
        var a = [vm.architecture.qemuSystem]
        if let dataDir { a += ["-L", dataDir.path] }
        // Bez JIT-a QEMU mora koristiti TCI interpreter (build sa --enable-tcg-interpreter).
        a += ["-accel", useJIT ? "tcg,thread=multi,split-wx=on,tb-size=\(JITManager.regionSize / 1_048_576)" : "tcg,thread=multi,tb-size=256"]
        a += ["-m", "\(vm.memoryMB)"]

        if isLegacyPC {
            a += legacyPC
        } else {
            a += modern
        }

        a += ["-chardev", "socket,id=ser0,path=\(serialSocket.path),server=on,wait=off",
              "-serial", "chardev:ser0"]
        a += ["-qmp", "unix:\(qmpSocket.path),server=on,wait=off"]
        // Bez stdio: na iOS-u QEMU nema terminal, pa monitor gasimo, a konzola ide samo kroz soket.
        a += ["-monitor", "none", "-parallel", "none"]
        if vm.display == .serialConsole {
            a += ["-display", "none"]
        } else {
            // Zvuk ide kroz VNC (QEMU audio proširenje) do VNCAudioPlayer-a, pa radi i bez iOS audio backend-a.
            a += ["-display", "none", "-vnc", "unix:\(vncSocket.path)" + (hasSound ? ",audiodev=snd0" : "")]
        }
        return a
    }

    /// hostfwd sluša na svim adresama telefona, pa je VM dostupan sa Mac-a na istoj Wi-Fi mreži.
    private var netdev: String {
        "user,id=net0" + vm.portForwards.map { ",hostfwd=tcp:0.0.0.0:\($0.hostPort)-:\($0.guestPort)" }.joined()
    }

    private var isLegacyPC: Bool { vm.architecture.isX86 && vm.hardware == .legacyPC }
    private var hasSound: Bool { isLegacyPC }

    private var bootsFromCD: Bool { iso != nil && vm.bootFromCD }

    /// Linux i novi sistemi: virtio disk, mreža i CD.
    private var modern: [String] {
        var a: [String] = []
        switch vm.architecture {
        case .aarch64: a += ["-M", "virt,highmem=off", "-cpu", "max"]
        case .x86_64, .i386: a += ["-M", "q35", "-cpu", "max"]
        }
        a += ["-smp", "\(vm.cpuCores)"]
        if vm.architecture == .aarch64, let firmware { a += ["-bios", firmware.path] }
        a += ["-drive", "if=none,id=hd0,format=qcow2,file=\(disk.path)",
              "-device", "virtio-blk-pci,drive=hd0,bootindex=\(bootsFromCD ? 1 : 0)"]
        if let iso {
            a += ["-drive", "if=none,id=cd0,media=cdrom,readonly=on,file=\(iso.path)",
                  "-device", "virtio-scsi-pci", "-device", "scsi-cd,drive=cd0,bootindex=\(bootsFromCD ? 0 : 1)"]
        }
        if let seed {
            a += ["-drive", "if=virtio,format=raw,readonly=on,file=\(seed.path)"]
        }
        a += ["-netdev", netdev, "-device", "virtio-net-pci,netdev=net0"]
        if vm.display == .graphical {
            a += vm.architecture == .aarch64
                ? ["-device", "ramfb", "-device", "qemu-xhci", "-device", "usb-tablet", "-device", "usb-kbd"]
                : ["-vga", "std", "-device", "qemu-xhci", "-device", "usb-tablet"]
        }
        return a
    }

    /// Klasičan PC (i440FX) koji Windows 95/98/ME, DOS i stari Linux prepoznaju bez dodatnih drajvera.
    /// Win98 ima ugrađene drajvere za Cirrus Logic VGA, NE2000 PCI i Sound Blaster 16.
    private var legacyPC: [String] {
        var a = ["-M", "pc", "-cpu", vm.architecture == .i386 ? "pentium2" : "qemu64"]
        a += ["-smp", "1"]                          // Win9x ne koristi više jezgara
        a += ["-rtc", "base=localtime"]             // Windows očekuje lokalno vreme u CMOS satu
        a += ["-drive", "file=\(disk.path),format=qcow2,if=ide,index=0,media=disk"]
        if let iso {
            a += ["-drive", "file=\(iso.path),if=ide,index=2,media=cdrom,readonly=on"]
        }
        a += ["-boot", bootsFromCD ? "order=dc" : "order=c"]
        a += ["-netdev", netdev, "-device", "ne2k_pci,netdev=net0"]
        a += ["-vga", "cirrus"]
        // Zvuk: SB16 na standardnim portovima (IRQ 5, DMA 1/5) da ga Win98 sam pronađe.
        a += ["-audiodev", "\(Self.audioDriver),id=snd0", "-device", "sb16,audiodev=snd0"]
        return a
    }
}

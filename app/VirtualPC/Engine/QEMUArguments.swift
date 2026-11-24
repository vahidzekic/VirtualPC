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
    /// Interni qcow2 snapshot koji se učitava pri pokretanju (-loadvm): nastavak sačuvanog stanja ili vraćanje.
    var loadSnapshot: String? = nil
    /// QEMU build ima nativni iOS zvuk (QEMURunner.hasNativeAudio).
    var nativeAudio = false

    /// QEMU audio backend.
    /// - nativni: "coreaudio" u našem iOS build-u svira preko RemoteIO (qemu/patches/qemu-ios-coreaudio.patch),
    ///   bez VNC-a, pa se čuje i kad ekran VM-a nije otvoren i ima manje kašnjenje.
    /// - stari build bez njega: "none", a zvuk ide kroz VNC (audiodev=snd0 na -vnc) do VNCAudioPlayer-a.
    private var audioDriver: String { nativeAudio ? "coreaudio" : "none" }

    var arguments: [String] {
        var a = [vm.architecture.qemuSystem]
        if let dataDir { a += ["-L", dataDir.path] }
        // Bez JIT-a QEMU mora koristiti TCI interpreter (build sa --enable-tcg-interpreter).
        a += ["-accel", useJIT ? "tcg,thread=multi,split-wx=on,tb-size=\(JITManager.regionSize / 1_048_576)" : "tcg,thread=multi,tb-size=256"]
        a += ["-m", "\(vm.memoryMB)"]

        if isLegacyPC {
            a += legacyPC
        } else if isWindowsXP {
            a += windowsXP
        } else {
            a += modern
        }

        a += ["-chardev", "socket,id=ser0,path=\(serialSocket.path),server=on,wait=off",
              "-serial", "chardev:ser0"]
        a += ["-qmp", "unix:\(qmpSocket.path),server=on,wait=off"]
        // Bez stdio: na iOS-u QEMU nema terminal, pa monitor gasimo, a konzola ide samo kroz soket.
        a += ["-monitor", "none", "-parallel", "none"]
        if let loadSnapshot { a += ["-loadvm", loadSnapshot] }
        if vm.display == .serialConsole {
            a += ["-display", "none"]
        } else {
            // Bez nativnog zvuka ide kroz VNC (QEMU audio proširenje) do VNCAudioPlayer-a.
            // Sa nativnim ga VNC ne dobija, inače bi se čuo dva puta.
            a += ["-display", "none", "-vnc", "unix:\(vncSocket.path)" + (hasSound && !nativeAudio ? ",audiodev=snd0" : "")]
        }
        return a
    }

    /// hostfwd sluša na svim adresama telefona, pa je VM dostupan sa Mac-a na istoj Wi-Fi mreži.
    private var netdev: String {
        "user,id=net0" + vm.portForwards.map { ",hostfwd=tcp:0.0.0.0:\($0.hostPort)-:\($0.guestPort)" }.joined()
    }

    private var isLegacyPC: Bool { vm.architecture.isX86 && vm.hardware == .legacyPC }
    private var isWindowsXP: Bool { vm.architecture.isX86 && vm.hardware == .windowsXP }
    /// Zvučna kartica: SB16 (Win9x/DOS), AC'97 (2000/XP), Intel HDA (x86 sa grafičkim ekranom: Linux desktop, Win Vista+).
    var hasSound: Bool { isLegacyPC || isWindowsXP || hasHDA }
    private var hasHDA: Bool { vm.architecture.isX86 && !isLegacyPC && !isWindowsXP && vm.display == .graphical }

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
        if hasHDA {
            a += ["-audiodev", "\(audioDriver),id=snd0", "-device", "ich9-intel-hda", "-device", "hda-output,audiodev=snd0"]
        }
        return a
    }

    /// Klasičan PC (i440FX) koji Windows 95/98/ME, DOS i stari Linux prepoznaju bez dodatnih drajvera.
    /// Win98 ima ugrađene drajvere za Cirrus Logic VGA, NE2000 PCI i Sound Blaster 16.
    private var legacyPC: [String] {
        var a = ["-M", "pc", "-cpu", vm.architecture == .i386 ? "pentium2" : "qemu64"]
        a += ["-smp", "1"]                          // Win9x ne koristi više jezgara
        a += ideDisks
        a += ["-netdev", netdev, "-device", "ne2k_pci,netdev=net0"]
        a += ["-vga", "cirrus"]
        // Zvuk: SB16 na standardnim portovima (IRQ 5, DMA 1/5) da ga Win98 sam pronađe.
        a += ["-audiodev", "\(audioDriver),id=snd0", "-device", "sb16,audiodev=snd0"]
        return a
    }

    /// Windows 2000/XP: isti i440FX, ali sa uređajima za koje XP ima ugrađene drajvere.
    /// - IDE (XP nema AHCI/SATA drajver bez F6 diskete)
    /// - Cirrus Logic 5446 (do 1024x768; "std" VGA bi u XP-u ostao na 640x480 sa 16 boja)
    /// - Realtek RTL8139 mreža i Intel 82801AA AC'97 zvuk
    /// - USB tablet: apsolutni pokazivač, kursor ide tačno tamo gde je prst (XP ga podržava kao HID)
    private var windowsXP: [String] {
        var a = ["-M", "pc", "-cpu", vm.architecture == .i386 ? "pentium3" : "qemu64"]
        a += ["-smp", "\(max(1, vm.cpuCores))"]
        a += ideDisks
        a += ["-netdev", netdev, "-device", "rtl8139,netdev=net0"]
        a += ["-vga", "cirrus"]
        a += ["-usb", "-device", "usb-tablet"]
        a += ["-audiodev", "\(audioDriver),id=snd0", "-device", "AC97,audiodev=snd0"]
        return a
    }

    /// Disk kao IDE primary master, CD kao secondary master (D:), sat po lokalnom vremenu.
    private var ideDisks: [String] {
        var a = ["-rtc", "base=localtime"]          // Windows očekuje lokalno vreme u CMOS satu
        a += ["-drive", "file=\(disk.path),format=qcow2,if=ide,index=0,media=disk"]
        if let iso {
            a += ["-drive", "file=\(iso.path),if=ide,index=2,media=cdrom,readonly=on"]
        }
        a += ["-boot", bootsFromCD ? "order=dc" : "order=c"]
        return a
    }
}

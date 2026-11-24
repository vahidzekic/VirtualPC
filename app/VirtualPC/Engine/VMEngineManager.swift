import Foundation

/// Pokreće i zaustavlja VM-ove. Na iOS-u ne možemo da pravimo nove procese, pa se QEMU
/// učitava kao dinamička biblioteka (dlopen) i vrti u posebnoj niti, kao u UTM-u.
/// Ako QEMU biblioteka nije ugrađena u aplikaciju (npr. simulator), radi simulacija, da bi UI mogao da se razvija.
@MainActor
final class VMEngineManager: ObservableObject {
    @Published private(set) var states: [UUID: VMState] = [:]
    @Published private(set) var consoleOutput: [UUID: String] = [:]
    /// Grafički ekrani pokrenutih VM-ova (samo za prikaz "Grafički ekran").
    @Published private(set) var displays: [UUID: VNCSession] = [:]
    /// JIT se uključuje preko StikDebug-a (dugme "Uključi JIT"), vidi docs/JIT-iPhone-Duo.md.
    let jit = JITManager()
    var jitAvailable: Bool { jit.isReady }

    func state(of vm: VMConfiguration) -> VMState { states[vm.id] ?? .stopped }

    func start(_ vm: VMConfiguration, store: VMStore) {
        guard state(of: vm) == .stopped || isFailed(vm) else { return }
        states[vm.id] = .starting
        do { try store.ensureDisk(for: vm) } catch {
            append(vm, "[Ne mogu da napravim disk: \(error.localizedDescription)]\n")
        }
        let variant = QEMURunner.variant(arch: vm.architecture.qemuArch, jitReady: jitAvailable)
        let args = QEMUArguments(
            vm: vm, disk: store.diskURL(for: vm), iso: store.isoURL(for: vm), seed: store.seedURL(for: vm),
            firmware: Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd"),
            dataDir: Bundle.main.url(forResource: "qemu", withExtension: nil),
            useJIT: variant?.jit ?? false,
            serialSocket: socketURL(vm, "s"),
            qmpSocket: socketURL(vm, "q"),
            vncSocket: vncSocket(for: vm))
        append(vm, "$ " + args.arguments.joined(separator: " ") + "\n")
        if vm.keepRunningInBackground { BackgroundKeeper.shared.acquire() }

        let display: VNCSession? = vm.display == .graphical ? VNCSession() : nil
        displays[vm.id] = display

        if QEMURunner.isAvailable(arch: vm.architecture.qemuArch) {
            startReal(vm, args: args, variant: variant, display: display)
        } else {
            startSimulated(vm, display: display)
        }
    }

    func stop(_ vm: VMConfiguration) {
        guard state(of: vm) == .running else { return }
        states[vm.id] = .stopping
        if realRunning.contains(vm.id) {
            // Prvo ljubazno (ACPI gašenje), pa posle 20 s silom.
            QEMURunner.shared.sendQMP("system_powerdown")
            Task {
                try? await Task.sleep(for: .seconds(20))
                if state(of: vm) == .stopping { QEMURunner.shared.sendQMP("quit") }
            }
        } else {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                states[vm.id] = .stopped
                displays[vm.id]?.disconnect()
                append(vm, "[sim] VM zaustavljen\n")
                if vm.keepRunningInBackground { BackgroundKeeper.shared.release() }
            }
        }
    }

    /// Grafički ekran VM-a (QEMU -vnc unix:...), na koji se kači VMDisplayView.
    func vncSocket(for vm: VMConfiguration) -> URL { socketURL(vm, "v") }

    /// Unix socket putanje su ograničene na 104 bajta, a putanja do Documents je predugačka,
    /// pa soketi idu u kratke fajlove u tmp/. iOS vraća tmp kao /private/var/mobile/..., što sa imenom
    /// soketa daje tačno 104 bajta (bez mesta za NUL); /var je symlink na isto mesto i 8 bajtova kraći.
    private func socketURL(_ vm: VMConfiguration, _ kind: String) -> URL {
        var tmp = FileManager.default.temporaryDirectory.path
        if tmp.hasPrefix("/private/var/") { tmp.removeFirst("/private".count) }
        return URL(fileURLWithPath: tmp).appendingPathComponent("\(vm.id.uuidString.prefix(8))-\(kind).sock")
    }

    private func isFailed(_ vm: VMConfiguration) -> Bool {
        if case .failed = state(of: vm) { return true } else { return false }
    }

    private func append(_ vm: VMConfiguration, _ text: String) {
        var out = consoleOutput[vm.id, default: ""] + text
        if out.count > Self.consoleLimit { out = String(out.suffix(Self.consoleLimit)) }
        consoleOutput[vm.id] = out
        #if DEBUG
        appendToLogFile(vm, text)
        #endif
    }

    #if DEBUG
    /// Za testove bez dodira telefona: konzola se upisuje i u Documents/VMs/<id>/console.log
    /// (čita se sa Mac-a preko `devicectl device copy from`).
    private func appendToLogFile(_ vm: VMConfiguration, _ text: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("VMs/\(vm.id.uuidString)/console.log")
        guard let data = text.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }
    #endif
    private static let consoleLimit = 200_000

    // MARK: - Pravi QEMU

    private var realRunning: Set<UUID> = []
    private var serials: [UUID: UnixSocketClient] = [:]
    private var serialDecoder: [UUID: SerialTextDecoder] = [:]

    private func startReal(_ vm: VMConfiguration, args: QEMUArguments, variant: QEMURunner.Variant?, display: VNCSession?) {
        realRunning.insert(vm.id)
        append(vm, variant?.jit == true ? "JIT aktivan.\n" : "JIT nije aktivan: QEMU radi kao interpreter (TCI), boot traje duže.\n")
        let log: (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.append(vm, text) }
        }
        QEMURunner.shared.run(arguments: args.arguments, variant: variant, jitRegion: jit.region, log: log) { [weak self] exitCode in
            Task { @MainActor in
                guard let self else { return }
                self.realRunning.remove(vm.id)
                self.serials[vm.id]?.disconnect()
                self.serials[vm.id] = nil
                self.displays[vm.id]?.disconnect()
                self.append(vm, "\n[QEMU završio, kod \(exitCode)]\n")
                self.states[vm.id] = exitCode == 0 ? .stopped : .failed("kod \(exitCode)")
                if vm.keepRunningInBackground { BackgroundKeeper.shared.release() }
            }
        }
        states[vm.id] = .running
        QEMURunner.shared.connectQMP(socket: args.qmpSocket)
        // Serijska konzola: QEMU šalje izlaz gosta (boot poruke, login) na soket, a mi kucamo nazad.
        let serial = UnixSocketClient(path: args.serialSocket.path, label: "serial")
        let decoder = SerialTextDecoder()
        serialDecoder[vm.id] = decoder
        serial.onData = { [weak self] data in
            let text = decoder.decode(data)
            guard !text.isEmpty else { return }
            Task { @MainActor in self?.append(vm, text) }
        }
        serial.connect(timeout: 120)
        serials[vm.id] = serial
        // QEMU otvara VNC socket tokom qemu_init; klijent pokušava dok se ne poveže.
        display?.connect(socket: args.vncSocket)
    }

    /// Tekst sa tastature u serijsku konzolu gosta (Enter = "\r").
    func sendToConsole(_ vm: VMConfiguration, _ text: String) {
        serials[vm.id]?.send(text)
    }

    func canType(_ vm: VMConfiguration) -> Bool { realRunning.contains(vm.id) }

    private func startSimulated(_ vm: VMConfiguration, display: VNCSession?) {
        #if DEBUG
        // Test ekrana bez QEMU-a u aplikaciji: QEMU na Mac-u sa "-vnc unix:<putanja>", a simulator
        // se pokrene sa argumentom "-VNCTestSocket <putanja>" (simulator vidi fajlove Mac-a).
        if let path = UserDefaults.standard.string(forKey: "VNCTestSocket") {
            display?.connect(socket: URL(fileURLWithPath: path))
        } else {
            display?.markUnavailable("Simulacija: QEMU još nije ugrađen")
        }
        #else
        display?.markUnavailable("Simulacija: QEMU još nije ugrađen")
        #endif
        Task {
            try? await Task.sleep(for: .seconds(1))
            states[vm.id] = .running
            append(vm, jitAvailable ? "[sim] JIT aktivan\n" : "[sim] JIT nije aktivan, koristiće se interpreter\n")
            append(vm, "[sim] QEMU još nije ugrađen u ovaj build (app/Scripts/embed-qemu.sh)\n")
            if let port = vm.sshHostPort {
                append(vm, "[sim] SSH će biti na \(NetworkInfo.wifiIPv4() ?? "<IP telefona>"):\(port) → VM:22\n")
            }
        }
    }
}

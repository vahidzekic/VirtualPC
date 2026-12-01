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
    /// Interni snapshot-ovi diska svakog VM-a (čitaju se iz qcow2 fajla, rade i dok je VM ugašen).
    @Published private(set) var snapshots: [UUID: [DiskSnapshot]] = [:]
    /// Operacija koja je u toku (npr. "Pravim snapshot…"); dok traje, dugmad za VM su isključena.
    @Published private(set) var busy: [UUID: String] = [:]
    /// Poslednja greška snapshot/pauza operacije, za poruku u UI-ju.
    @Published var lastError: [UUID: String] = [:]
    /// JIT se uključuje preko StikDebug-a (dugme "Uključi JIT"), vidi docs/JIT-iPhone-Duo.md.
    let jit = JITManager()
    var jitAvailable: Bool { jit.isReady }

    func state(of vm: VMConfiguration) -> VMState { states[vm.id] ?? .stopped }

    /// `restoring`: ime snapshot-a koji QEMU učitava pri pokretanju (-loadvm), npr. sačuvano stanje
    /// (DiskSnapshot.suspendName) ili snapshot koji je korisnik izabrao dok je VM bio ugašen.
    func start(_ vm: VMConfiguration, store: VMStore, restoring: String? = nil) {
        guard state(of: vm) == .stopped || isFailed(vm) else { return }
        var vm = vm
        states[vm.id] = .starting
        do { try store.ensureDisk(for: vm) } catch {
            append(vm, String(localized: "[Ne mogu da napravim disk: \(error.localizedDescription)]\n"))
        }
        diskURLs[vm.id] = store.diskURL(for: vm)
        refreshSnapshots(vm, store: store)
        // Običan start preko sačuvanog stanja: disk se menja, pa stari RAM više ne odgovara disku. Brišemo ga.
        if isSimulation(vm) {
            if restoring == DiskSnapshot.suspendName || hasSuspendedState(vm) {
                simSnapshots[vm.id]?.removeAll { $0.isSuspend }
            }
        } else if restoring != DiskSnapshot.suspendName, hasSuspendedState(vm) {
            vm.pendingSnapshotDeletes.append(DiskSnapshot.suspendName)
            try? store.save(vm)
        }
        restoredFromSuspend[vm.id] = restoring == DiskSnapshot.suspendName
        let variant = QEMURunner.variant(arch: vm.architecture.qemuArch, jitReady: jitAvailable)
        var args = QEMUArguments(
            vm: vm, disk: store.diskURL(for: vm), iso: store.isoURL(for: vm), seed: store.seedURL(for: vm),
            firmware: Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd"),
            dataDir: Bundle.main.url(forResource: "qemu", withExtension: nil),
            useJIT: variant?.jit ?? false,
            serialSocket: socketURL(vm, "s"),
            qmpSocket: socketURL(vm, "q"),
            vncSocket: vncSocket(for: vm),
            loadSnapshot: restoring)
        args.nativeAudio = args.hasSound && QEMURunner.hasNativeAudio(variant)
        append(vm, "$ " + args.arguments.joined(separator: " ") + "\n")
        if let restoring {
            append(vm, restoring == DiskSnapshot.suspendName ? String(localized: "[Nastavljam sačuvano stanje]\n") : String(localized: "[Vraćam snapshot „\(restoring)“]\n"))
        }
        if vm.keepRunningInBackground { BackgroundKeeper.shared.acquire() }

        let display: VNCSession? = vm.display == .graphical ? VNCSession() : nil
        displays[vm.id] = display
        if args.nativeAudio {
            NativeAudio.shared.begin()
            QEMURunner.setNativeAudioMuted(false)
            display?.onSoundToggle = { QEMURunner.setNativeAudioMuted(!$0) }
        }

        if QEMURunner.isAvailable(arch: vm.architecture.qemuArch) {
            startReal(vm, args: args, variant: variant, display: display, store: store)
        } else {
            startSimulated(vm, display: display)
        }
    }

    func stop(_ vm: VMConfiguration) {
        let wasPaused = state(of: vm) == .paused
        guard state(of: vm).isActive, busy[vm.id] == nil else { return }
        states[vm.id] = .stopping
        if realRunning.contains(vm.id) {
            // Prvo ljubazno (ACPI gašenje), pa posle 20 s silom. Pauziran gost ne vidi ACPI, pa ga prvo pustimo.
            let qmp = qmps[vm.id]
            if wasPaused { qmp?.send("cont") }
            qmp?.send("system_powerdown")
            Task {
                try? await Task.sleep(for: .seconds(20))
                if state(of: vm) == .stopping { qmp?.send("quit") }
            }
        } else {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                states[vm.id] = .stopped
                simulated.remove(vm.id)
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

    private func startReal(_ vm: VMConfiguration, args: QEMUArguments, variant: QEMURunner.Variant?, display: VNCSession?,
                           store: VMStore) {
        realRunning.insert(vm.id)
        append(vm, variant?.jit == true ? String(localized: "JIT aktivan.\n") : String(localized: "JIT nije aktivan: QEMU radi kao interpreter (TCI), boot traje duže.\n"))
        let log: (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.append(vm, text) }
        }
        QEMURunner.shared.run(arguments: args.arguments, variant: variant, jitRegion: jit.region, log: log) { [weak self] exitCode in
            Task { @MainActor in
                guard let self else { return }
                self.realRunning.remove(vm.id)
                self.serials[vm.id]?.disconnect()
                self.serials[vm.id] = nil
                self.qmps[vm.id]?.disconnect()
                self.qmps[vm.id] = nil
                self.busy[vm.id] = nil
                self.displays[vm.id]?.disconnect()
                self.append(vm, String(localized: "\n[QEMU završio, kod \(exitCode)]\n"))
                self.states[vm.id] = exitCode == 0 ? .stopped : .failed(String(localized: "kod \(exitCode)"))
                if args.nativeAudio { NativeAudio.shared.end() }
                self.refreshSnapshots(vm)
                if vm.keepRunningInBackground { BackgroundKeeper.shared.release() }
            }
        }
        states[vm.id] = .running
        connectQMP(vm, socket: args.qmpSocket, store: store)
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

    func canType(_ vm: VMConfiguration) -> Bool { realRunning.contains(vm.id) && state(of: vm) == .running }

    private func startSimulated(_ vm: VMConfiguration, display: VNCSession?) {
        #if DEBUG
        // Test ekrana bez QEMU-a u aplikaciji: QEMU na Mac-u sa "-vnc unix:<putanja>", a simulator
        // se pokrene sa argumentom "-VNCTestSocket <putanja>" (simulator vidi fajlove Mac-a).
        if let path = UserDefaults.standard.string(forKey: "VNCTestSocket") {
            display?.connect(socket: URL(fileURLWithPath: path))
        } else {
            display?.markUnavailable(String(localized: "Simulacija: QEMU još nije ugrađen"))
        }
        #else
        display?.markUnavailable(String(localized: "Simulacija: QEMU još nije ugrađen"))
        #endif
        Task {
            try? await Task.sleep(for: .seconds(1))
            states[vm.id] = .running
            simulated.insert(vm.id)
            append(vm, jitAvailable ? "[sim] JIT aktivan\n" : "[sim] JIT nije aktivan, koristiće se interpreter\n")
            append(vm, "[sim] QEMU još nije ugrađen u ovaj build (app/Scripts/embed-qemu.sh)\n")
            if let port = vm.sshHostPort {
                append(vm, "[sim] SSH će biti na \(NetworkInfo.wifiIPv4() ?? "<IP telefona>"):\(port) → VM:22\n")
            }
        }
    }

    // MARK: - Pauza, čuvanje stanja i snapshot-ovi (QMP)

    private var qmps: [UUID: QMPClient] = [:]
    private var diskURLs: [UUID: URL] = [:]
    private var restoredFromSuspend: [UUID: Bool] = [:]
    private var simulated: Set<UUID> = []
    private var simSnapshots: [UUID: [DiskSnapshot]] = [:]

    private func connectQMP(_ vm: VMConfiguration, socket: URL, store: VMStore) {
        let qmp = QMPClient(socket: socket)
        // Gost ili QEMU mogu sami da stanu (npr. greška diska); dugmad prate stvarno stanje.
        // Za vreme savevm/loadvm QEMU šalje STOP/RESUME, ali tada stanje vodi sama operacija.
        qmp.onEvent = { [weak self] event, _ in
            Task { @MainActor in
                guard let self, self.busy[vm.id] == nil else { return }
                switch (event, self.state(of: vm)) {
                case ("STOP", .running): self.states[vm.id] = .paused
                case ("RESUME", .paused): self.states[vm.id] = .running
                default: break
                }
            }
        }
        qmp.connect(timeout: 120)
        qmps[vm.id] = qmp
        // QMP se javlja tek posle qemu_init, a -loadvm je tada već učitan. Sad čistimo:
        // sačuvano stanje (posle nastavka više ne važi) i snapshot-ove obrisane dok je VM bio ugašen.
        Task {
            var toDelete = store.machines.first { $0.id == vm.id }?.pendingSnapshotDeletes ?? vm.pendingSnapshotDeletes
            if restoredFromSuspend[vm.id] == true, !toDelete.contains(DiskSnapshot.suspendName) {
                toDelete.append(DiskSnapshot.suspendName)
            }
            guard !toDelete.isEmpty else { return }
            busy[vm.id] = String(localized: "Brišem stare snapshot-ove…")
            defer { busy[vm.id] = nil }
            var failed: [String] = []
            for name in toDelete {
                do { try await qmp.human("delvm " + Self.hmpQuote(name)) } catch {
                    // Snapshot koji više ne postoji nije greška.
                    if snapshots[vm.id]?.contains(where: { $0.name == name }) == true { failed.append(name) }
                }
            }
            if var saved = store.machines.first(where: { $0.id == vm.id }) {
                saved.pendingSnapshotDeletes = failed
                try? store.save(saved)
            }
            refreshSnapshots(vm)
        }
    }

    /// Ponovo pročitaj snapshot-ove iz qcow2 diska.
    func refreshSnapshots(_ vm: VMConfiguration, store: VMStore? = nil) {
        if let store { diskURLs[vm.id] = store.diskURL(for: vm) }
        if isSimulation(vm) {
            snapshots[vm.id] = simSnapshots[vm.id] ?? []
            return
        }
        guard let url = diskURLs[vm.id] else { return }
        snapshots[vm.id] = DiskSnapshots.read(url)
    }

    /// Bez ugrađenog QEMU-a (simulator) snapshot-ovi postoje samo u memoriji, da bi UI mogao da se razvija.
    private func isSimulation(_ vm: VMConfiguration) -> Bool { !QEMURunner.isAvailable(arch: vm.architecture.qemuArch) }

    /// Snapshot-ovi koje korisnik vidi: bez sačuvanog stanja i bez onih koji čekaju brisanje.
    func userSnapshots(_ vm: VMConfiguration) -> [DiskSnapshot] {
        (snapshots[vm.id] ?? [])
            .filter { !$0.isSuspend && !vm.pendingSnapshotDeletes.contains($0.name) }
            .sorted { $0.date > $1.date }
    }

    /// VM je ugašen sa "Sačuvaj stanje": sledeći start nastavlja tamo gde je stao.
    func hasSuspendedState(_ vm: VMConfiguration) -> Bool {
        !vm.pendingSnapshotDeletes.contains(DiskSnapshot.suspendName)
            && (snapshots[vm.id] ?? []).contains { $0.isSuspend && $0.vmStateSize > 0 }
    }

    func pause(_ vm: VMConfiguration) {
        guard state(of: vm) == .running else { return }
        run(vm, nil) { qmp in
            if let qmp { _ = try await qmp.execute("stop") }
            self.states[vm.id] = .paused
        }
    }

    func resume(_ vm: VMConfiguration) {
        guard state(of: vm) == .paused else { return }
        run(vm, nil) { qmp in
            if let qmp { _ = try await qmp.execute("cont") }
            self.states[vm.id] = .running
        }
    }

    /// Sačuvaj RAM i uređaje u disk (snapshot "vpc-suspend") i ugasi QEMU. Sledeći start nastavlja odatle.
    func suspend(_ vm: VMConfiguration) {
        guard state(of: vm).isActive else { return }
        run(vm, String(localized: "Čuvam stanje…")) { qmp in
            guard let qmp else {
                self.simSave(vm, DiskSnapshot.suspendName)
                self.states[vm.id] = .stopping
                self.stopSimulatedNow(vm)
                return
            }
            _ = try await qmp.execute("stop")
            do {
                try await qmp.human("savevm " + Self.hmpQuote(DiskSnapshot.suspendName))
            } catch {
                if self.states[vm.id] == .running { _ = try? await qmp.execute("cont") }
                throw error
            }
            self.append(vm, String(localized: "\n[Stanje sačuvano, gasim VM]\n"))
            self.states[vm.id] = .stopping
            qmp.send("quit")
        }
    }

    func createSnapshot(_ vm: VMConfiguration, name: String) {
        guard state(of: vm).isActive else { return }
        run(vm, String(localized: "Pravim snapshot…")) { qmp in
            guard let qmp else { self.simSave(vm, name); return }
            try await qmp.human("savevm " + Self.hmpQuote(name))
            self.append(vm, String(localized: "\n[Snapshot „\(name)“ napravljen]\n"))
        }
    }

    /// Dok VM radi, loadvm vraća disk, RAM i uređaje odmah (bez restarta). Kad je ugašen, VM se pokreće iz snapshot-a.
    func restoreSnapshot(_ vm: VMConfiguration, name: String, store: VMStore) {
        if state(of: vm).isActive {
            run(vm, String(localized: "Vraćam snapshot…")) { qmp in
                guard let qmp else { return }
                try await qmp.human("loadvm " + Self.hmpQuote(name))
                self.append(vm, String(localized: "\n[Vraćen snapshot „\(name)“]\n"))
            }
        } else {
            start(vm, store: store, restoring: name)
        }
    }

    func deleteSnapshot(_ vm: VMConfiguration, name: String, store: VMStore) {
        if state(of: vm).isActive {
            run(vm, String(localized: "Brišem snapshot…")) { qmp in
                guard let qmp else { self.simSnapshots[vm.id]?.removeAll { $0.name == name }; return }
                try await qmp.human("delvm " + Self.hmpQuote(name))
            }
        } else if isSimulation(vm) {
            simSnapshots[vm.id]?.removeAll { $0.name == name }
            refreshSnapshots(vm)
        } else {
            var v = store.machines.first { $0.id == vm.id } ?? vm
            guard !v.pendingSnapshotDeletes.contains(name) else { return }
            v.pendingSnapshotDeletes.append(name)
            try? store.save(v)
        }
    }

    /// Odbaci sačuvano stanje: sledeći start bootuje sistem iz početka (disk ostaje kakav je bio pri čuvanju).
    func discardSuspendedState(_ vm: VMConfiguration, store: VMStore) {
        deleteSnapshot(vm, name: DiskSnapshot.suspendName, store: store)
    }

    /// Ime je ispravno ako nije prazno, nije samo broj (QEMU bi ga pobrkao sa ID-jem snapshot-a),
    /// nije rezervisano i ne postoji već.
    func validateSnapshotName(_ raw: String, for vm: VMConfiguration) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return String(localized: "Upiši ime") }
        if name.allSatisfy(\.isNumber) { return String(localized: "Ime ne može biti samo broj") }
        if name == DiskSnapshot.suspendName { return String(localized: "To ime je rezervisano") }
        if name.utf8.count > 120 { return String(localized: "Ime je predugačko") }
        if (snapshots[vm.id] ?? []).contains(where: { $0.name == name }) { return String(localized: "Snapshot sa tim imenom već postoji") }
        return nil
    }

    /// Zajednički okvir: jedna operacija po VM-u, greška ide u lastError i u konzolu, a lista se osvežava.
    private func run(_ vm: VMConfiguration, _ label: String?, _ op: @escaping @MainActor (QMPClient?) async throws -> Void) {
        guard busy[vm.id] == nil else { return }
        let qmp = qmps[vm.id]
        guard qmp != nil || simulated.contains(vm.id) else { return }
        busy[vm.id] = label ?? ""
        lastError[vm.id] = nil
        Task {
            do { try await op(qmp) } catch {
                lastError[vm.id] = error.localizedDescription
                append(vm, String(localized: "\n[Greška: \(error.localizedDescription)]\n"))
            }
            // Stanje uzimamo od QEMU-a: loadvm ostavlja VM pauziran ako ne uspe ("restore-vm"),
            // a uspešan loadvm vraća ono stanje koje je bilo pre (radi ili pauziran).
            if let qmp, state(of: vm).isActive,
               let status = (try? await qmp.execute("query-status")) as? [String: Any],
               let running = status["running"] as? Bool {
                states[vm.id] = running ? .running : .paused
            }
            busy[vm.id] = nil
            refreshSnapshots(vm)
        }
    }

    /// HMP argument pod navodnicima, da ime sme da ima razmake i naša slova.
    static func hmpQuote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func simSave(_ vm: VMConfiguration, _ name: String) {
        var list = simSnapshots[vm.id] ?? []
        list.removeAll { $0.name == name }
        list.append(DiskSnapshot(snapshotID: "\(list.count + 1)", name: name, date: Date(),
                                 guestUptime: 0, vmStateSize: UInt64(vm.memoryMB) << 20))
        simSnapshots[vm.id] = list
    }

    private func stopSimulatedNow(_ vm: VMConfiguration) {
        simulated.remove(vm.id)
        states[vm.id] = .stopped
        displays[vm.id]?.disconnect()
        append(vm, "[sim] Stanje sačuvano, VM zaustavljen\n")
        if vm.keepRunningInBackground { BackgroundKeeper.shared.release() }
    }
}

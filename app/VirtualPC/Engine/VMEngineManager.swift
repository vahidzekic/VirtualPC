import Foundation

/// Pokreće i zaustavlja VM-ove. Na iOS-u ne možemo da pravimo nove procese, pa se QEMU
/// učitava kao dinamička biblioteka (dlopen) i vrti u posebnoj niti, kao u UTM-u.
/// Bez WITH_QEMU flaga radi simulacija, da bi UI mogao da se razvija pre nego što je QEMU build spreman.
@MainActor
final class VMEngineManager: ObservableObject {
    @Published private(set) var states: [UUID: VMState] = [:]
    @Published private(set) var consoleOutput: [UUID: String] = [:]
    /// JIT se uključuje preko StikDebug-a (dugme "Uključi JIT"), vidi docs/JIT-iPhone-Duo.md.
    let jit = JITManager()
    var jitAvailable: Bool { jit.isReady }

    func state(of vm: VMConfiguration) -> VMState { states[vm.id] ?? .stopped }

    func start(_ vm: VMConfiguration, store: VMStore) {
        guard state(of: vm) == .stopped || isFailed(vm) else { return }
        states[vm.id] = .starting
        let args = QEMUArguments(
            vm: vm, disk: store.diskURL(for: vm), iso: store.isoURL(for: vm),
            firmware: Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd"),
            useJIT: jitAvailable,
            serialSocket: socketURL(vm, "s"),
            qmpSocket: socketURL(vm, "q"))
        append(vm, "$ " + args.arguments.joined(separator: " ") + "\n")
        if vm.keepRunningInBackground { BackgroundKeeper.shared.acquire() }

        #if WITH_QEMU
        QEMURunner.shared.run(arguments: args.arguments, jitRegion: jit.region) { [weak self] exitCode in
            Task { @MainActor in
                self?.states[vm.id] = exitCode == 0 ? .stopped : .failed("kod \(exitCode)")
                if vm.keepRunningInBackground { BackgroundKeeper.shared.release() }
            }
        }
        states[vm.id] = .running
        #else
        Task {
            try? await Task.sleep(for: .seconds(1))
            states[vm.id] = .running
            append(vm, jitAvailable ? "[sim] JIT aktivan\n" : "[sim] JIT nije aktivan, koristiće se interpreter\n")
            append(vm, "[sim] QEMU još nije ugrađen (Scripts/build-qemu.sh)\n")
            if let port = vm.sshHostPort {
                append(vm, "[sim] SSH će biti na \(NetworkInfo.wifiIPv4() ?? "<IP telefona>"):\(port) → VM:22\n")
            }
        }
        #endif
    }

    func stop(_ vm: VMConfiguration) {
        guard state(of: vm) == .running else { return }
        states[vm.id] = .stopping
        #if WITH_QEMU
        QEMURunner.shared.sendQMP(#"{"execute":"quit"}"#)
        #else
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            states[vm.id] = .stopped
            append(vm, "[sim] VM zaustavljen\n")
            if vm.keepRunningInBackground { BackgroundKeeper.shared.release() }
        }
        #endif
    }

    /// Unix socket putanje su ograničene na 104 bajta, a putanja do Documents je predugačka,
    /// pa soketi idu u kratke fajlove u tmp/.
    private func socketURL(_ vm: VMConfiguration, _ kind: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(vm.id.uuidString.prefix(8))-\(kind).sock")
    }

    private func isFailed(_ vm: VMConfiguration) -> Bool {
        if case .failed = state(of: vm) { return true } else { return false }
    }

    private func append(_ vm: VMConfiguration, _ text: String) {
        consoleOutput[vm.id, default: ""] += text
    }
}

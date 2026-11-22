import Foundation

/// QEMU se na iOS-u učitava kao biblioteka (dlopen) u posebnoj niti. Bez WITH_QEMU radi simulacija.
@MainActor
final class VMEngineManager: ObservableObject {
    @Published private(set) var states: [UUID: VMState] = [:]
    @Published private(set) var consoleOutput: [UUID: String] = [:]
    let jitAvailable = JITStatus.isAvailable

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

        #if WITH_QEMU
        QEMURunner.shared.run(arguments: args.arguments) { [weak self] exitCode in
            Task { @MainActor in self?.states[vm.id] = exitCode == 0 ? .stopped : .failed("kod \(exitCode)") }
        }
        states[vm.id] = .running
        #else
        Task {
            try? await Task.sleep(for: .seconds(1))
            states[vm.id] = .running
            append(vm, jitAvailable ? "[sim] JIT aktivan\n" : "[sim] JIT nije aktivan, koristiće se interpreter\n")
            append(vm, "[sim] QEMU još nije ugrađen (Scripts/build-qemu.sh)\n")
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
        }
        #endif
    }

    /// Unix socket putanje su ograničene na 104 bajta, pa soketi idu u tmp/.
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

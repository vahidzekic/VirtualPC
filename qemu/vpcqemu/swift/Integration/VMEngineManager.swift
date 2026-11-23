// Suggested replacement for VirtualPC/Engine/VMEngineManager.swift.
// The non-WITH_QEMU simulation path is unchanged.
import Foundation

@MainActor
final class VMEngineManager: ObservableObject {
    @Published private(set) var states: [UUID: VMState] = [:]
    @Published private(set) var consoleOutput: [UUID: String] = [:]
    let jitAvailable = JITStatus.isAvailable
    /// Keep the console view responsive: cap the scrollback.
    private let maxConsoleChars = 200_000

    func state(of vm: VMConfiguration) -> VMState { states[vm.id] ?? .stopped }

    func start(_ vm: VMConfiguration, store: VMStore) {
        guard state(of: vm) == .stopped || isFailed(vm) else { return }
        states[vm.id] = .starting
        let serial = socketURL(vm, "s"), qmp = socketURL(vm, "q")
        for s in [serial, qmp] { try? FileManager.default.removeItem(at: s) } // stale sockets
        let args = QEMUArguments(
            vm: vm, disk: store.diskURL(for: vm), iso: store.isoURL(for: vm),
            firmware: Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd"),
            useJIT: jitAvailable, serialSocket: serial, qmpSocket: qmp)
        append(vm, "$ " + args.arguments.joined(separator: " ") + "\n")

        #if WITH_QEMU
        guard QEMURunner.shared.canStart else {
            states[vm.id] = .failed("QEMU je već radio u ovom pokretanju — ponovo otvorite aplikaciju")
            return
        }
        KeepAlive.shared.begin()   // see INTEGRATION.md (background audio trick)
        let id = vm.id
        Task {
            do {
                try await QEMURunner.shared.run(
                    arguments: args.arguments, useJIT: jitAvailable, serialSocket: serial,
                    onSerial: { text in
                        Task { @MainActor in self.append(id, text) }
                    },
                    completion: { code in   // manager lives for the whole app
                        Task { @MainActor in
                            KeepAlive.shared.end()
                            self.states[id] = code == 0 ? .stopped : .failed("kod \(code)")
                            self.append(id, "\n[QEMU izašao: \(code)] Za novi start ponovo otvorite aplikaciju.\n")
                        }
                    })
                if case .starting = self.states[id] { self.states[id] = .running }
            } catch {
                states[id] = .failed(error.localizedDescription)
                KeepAlive.shared.end()
            }
        }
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
        Task {
            do { try await QEMURunner.shared.stop() }   // completion sets the final state
            catch { states[vm.id] = .failed(error.localizedDescription) }
        }
        #else
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            states[vm.id] = .stopped
            append(vm, "[sim] VM zaustavljen\n")
        }
        #endif
    }

    /// Keyboard input from the console view.
    func sendInput(_ text: String) {
        #if WITH_QEMU
        QEMURunner.shared.sendSerial(text)
        #endif
    }

    /// Unix socket paths are limited to 104 bytes, so sockets live in tmp/.
    private func socketURL(_ vm: VMConfiguration, _ kind: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(vm.id.uuidString.prefix(8))-\(kind).sock")
    }

    private func isFailed(_ vm: VMConfiguration) -> Bool {
        if case .failed = state(of: vm) { return true } else { return false }
    }

    private func append(_ vm: VMConfiguration, _ text: String) { append(vm.id, text) }

    private func append(_ id: UUID, _ text: String) {
        var s = consoleOutput[id, default: ""] + text
        if s.count > maxConsoleChars { s = String(s.suffix(maxConsoleChars)) }
        consoleOutput[id] = s
    }
}

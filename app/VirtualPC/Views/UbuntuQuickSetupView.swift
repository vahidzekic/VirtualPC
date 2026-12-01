import SwiftUI

/// "Ubuntu Server u par klikova": preuzme zvanični Ubuntu cloud image, napravi cloud-init seed
/// (korisnik, lozinka, SSH ključ) i VM sa SSH-om na portu 2222. Ništa se ne instalira ručno.
struct UbuntuQuickSetupView: View {
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @EnvironmentObject var installer: UbuntuCloudInstaller
    /// Zatvara ceo tok (i ekran "Novi VM" ako je ovaj otvoren iz njega).
    var onFinish: () -> Void
    @State private var setup = UbuntuQuickSetup()
    @State private var showPassword = false

    var body: some View {
        Form {
            Section {
                Picker("Verzija", selection: $setup.release) {
                    ForEach(UbuntuRelease.allCases) { Text($0.label).tag($0) }
                }
                TextField("Ime VM-a", text: $setup.name)
            } footer: {
                Text(UbuntuCloudInstaller.cachedImage(setup.release) != nil
                     ? String(localized: "Slika je već na telefonu, VM se pravi odmah.")
                     : String(localized: "Preuzima se zvanična slika sa cloud-images.ubuntu.com (oko 600 MB, Wi-Fi preporučen)."))
            }

            Section {
                TextField("Korisnik", text: $setup.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("ubuntuUser")
                HStack {
                    Group {
                        if showPassword { TextField("Lozinka", text: $setup.password) }
                        else { SecureField("Lozinka", text: $setup.password) }
                    }
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                }
                TextField("SSH javni ključ (opciono)", text: $setup.sshKey, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
                    .lineLimit(1...4)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Prijava")
            } footer: {
                if !usernameOK {
                    Text("Korisničko ime: mala slova, cifre, - i _, počinje slovom.").foregroundStyle(.red)
                } else {
                    Text("Ključ sa Mac-a: pbcopy < ~/.ssh/id_ed25519.pub, pa nalepi ovde. Bez ključa radi lozinka.")
                }
            }

            Section("Hardver") {
                Stepper("CPU jezgra: \(setup.cpuCores)", value: $setup.cpuCores, in: 1...ProcessInfo.processInfo.processorCount)
                Stepper("RAM: \(setup.memoryMB) MB", value: $setup.memoryMB, in: 1024...maxMemoryMB, step: 512)
                Stepper("Disk: \(setup.diskSizeGB) GB", value: $setup.diskSizeGB, in: 8...128, step: 4)
                Stepper("SSH port na telefonu: \(String(setup.sshHostPort))", value: $setup.sshHostPort, in: 1025...65000)
                Toggle("Pokreni odmah", isOn: $setup.startAfterCreate)
            }

            Section { status }
        }
        .navigationTitle("Ubuntu Server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Napravi") { installer.start(setup, store: store, engine: engine) }
                    .disabled(!canCreate)
                    .accessibilityIdentifier("ubuntuCreate")
            }
        }
        .onAppear { installer.reset() }
        .onChange(of: installer.phase) { _, phase in
            if case .done = phase { onFinish(); installer.reset() }
        }
    }

    @ViewBuilder private var status: some View {
        switch installer.phase {
        case .idle, .done:
            Label("Posle pokretanja prvi boot bez JIT-a traje nekoliko minuta. Kad konzola napiše \"cloud-init finished\", SSH radi.",
                  systemImage: "info.circle")
                .font(.footnote).foregroundStyle(.secondary)
        case .checking:
            ProgressView("Proveravam sliku…")
        case .downloading(let received, let total):
            VStack(alignment: .leading, spacing: 6) {
                if total > 0 {
                    ProgressView(value: Double(received), total: Double(total))
                } else {
                    ProgressView()
                }
                HStack {
                    Text("Preuzimam: \(mb(received)) od \(total > 0 ? mb(total) : "?")")
                        .font(.footnote.monospacedDigit())
                    Spacer()
                    Button("Otkaži", role: .cancel) { installer.cancel() }.buttonStyle(.borderless)
                }
            }
        case .verifying:
            ProgressView("Proveravam SHA256…")
        case .creating:
            ProgressView("Pravim VM…")
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message).foregroundStyle(.red)
                Button("Pokušaj ponovo") { installer.start(setup, store: store, engine: engine) }
            }
        }
    }

    private var usernameOK: Bool { CloudInitConfig.isValidUsername(setup.username) }
    private var canCreate: Bool {
        usernameOK && !setup.password.isEmpty && !setup.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !installer.isBusy
    }
    private func mb(_ bytes: Int64) -> String { "\(bytes / 1_048_576) MB" }
    private var maxMemoryMB: Int { max(1024, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 2)) }
}

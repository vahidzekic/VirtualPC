import SwiftUI
import UniformTypeIdentifiers

struct CreateVMView: View {
    @EnvironmentObject var store: VMStore
    @Environment(\.dismiss) private var dismiss
    @State private var vm = VMConfiguration(name: String(localized: "Novi VM"))
    @State private var iso: URL?
    @State private var pickISO = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        UbuntuQuickSetupView(onFinish: { dismiss() })
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ubuntu Server u par klikova").font(.headline)
                                Text("Preuzme Ubuntu, napravi korisnika i uključi SSH (port 2222)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "bolt.horizontal.circle.fill")
                        }
                    }
                    .accessibilityIdentifier("ubuntuQuick")
                }
                Section {
                    Button {
                        vm = .ubuntuServer()
                    } label: {
                        Label("Šablon: Ubuntu Server iz ISO-a", systemImage: "server.rack")
                    }
                    Link("Preuzmi Ubuntu Server ISO (ARM64)", destination: VMConfiguration.ubuntuISOURL)
                        .font(.footnote)
                    Button {
                        vm = .windows98()
                    } label: {
                        Label("Šablon: Windows 98", systemImage: "pc")
                    }
                    Button {
                        vm = .windowsXP()
                    } label: {
                        Label("Šablon: Windows XP", systemImage: "pc")
                    }
                } footer: {
                    Text("Za Windows 98 ili XP izaberi svoj instalacioni ISO ispod. Bez JIT-a rade veoma sporo.")
                }
                TextField("Ime", text: $vm.name)
                Picker("Arhitektura", selection: $vm.architecture) {
                    ForEach(VMArchitecture.allCases) { Text($0.label).tag($0) }
                }
                Stepper("CPU jezgra: \(vm.cpuCores)", value: $vm.cpuCores, in: 1...ProcessInfo.processInfo.processorCount)
                Stepper("RAM: \(vm.memoryMB) MB", value: $vm.memoryMB, in: 256...maxMemoryMB, step: 256)
                Stepper("Disk: \(vm.diskSizeGB) GB", value: $vm.diskSizeGB, in: 1...128)
                if vm.architecture.isX86 {
                    Picker("Hardver", selection: $vm.hardware) {
                        ForEach(VMHardwareProfile.allCases) { Text($0.label).tag($0) }
                    }
                }
                Picker("Prikaz", selection: $vm.display) {
                    ForEach(VMDisplayMode.allCases) { Text($0.label).tag($0) }
                }
                Button(iso?.lastPathComponent ?? String(localized: "Izaberi ISO (opciono)")) { pickISO = true }
                Section {
                    ForEach($vm.portForwards) { $fwd in
                        HStack {
                            Text("Telefon")
                            TextField("2222", value: $fwd.hostPort, format: .number.grouping(.never))
                                .keyboardType(.numberPad).frame(width: 70)
                            Image(systemName: "arrow.right")
                            Text("VM")
                            TextField("22", value: $fwd.guestPort, format: .number.grouping(.never))
                                .keyboardType(.numberPad).frame(width: 60)
                        }
                    }
                    .onDelete { vm.portForwards.remove(atOffsets: $0) }
                    Button("Dodaj port") {
                        let next = (vm.portForwards.map(\.hostPort).max() ?? 2221) + 1
                        vm.portForwards.append(PortForward(hostPort: next, guestPort: vm.portForwards.isEmpty ? 22 : 80))
                    }
                    if BackgroundKeeper.isSupported {
                        Toggle("Radi i kad je aplikacija u pozadini", isOn: $vm.keepRunningInBackground)
                    }
                } header: {
                    Text("Mreža")
                } footer: {
                    Text("Portovi telefona (iznad 1024) se prosleđuju u VM. Za SSH sa Mac-a: telefon 2222 → VM 22.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Novi VM")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Otkaži") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Napravi") {
                        do { try store.create(vm, importingISO: iso); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .fileImporter(isPresented: $pickISO, allowedContentTypes: [.diskImage, .data]) {
                if case .success(let url) = $0 { iso = url }
            }
        }
    }

    /// Ostavi bar polovinu fizičke memorije telefonu i samoj aplikaciji.
    private var maxMemoryMB: Int { max(512, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 2)) }
}

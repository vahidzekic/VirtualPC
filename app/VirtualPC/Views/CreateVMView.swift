import SwiftUI
import UniformTypeIdentifiers

struct CreateVMView: View {
    @EnvironmentObject var store: VMStore
    @Environment(\.dismiss) private var dismiss
    @State private var vm = VMConfiguration(name: "Novi VM")
    @State private var iso: URL?
    @State private var pickISO = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Ime", text: $vm.name)
                Picker("Arhitektura", selection: $vm.architecture) {
                    ForEach(VMArchitecture.allCases) { Text($0.label).tag($0) }
                }
                Stepper("CPU jezgra: \(vm.cpuCores)", value: $vm.cpuCores, in: 1...ProcessInfo.processInfo.processorCount)
                Stepper("RAM: \(vm.memoryMB) MB", value: $vm.memoryMB, in: 256...maxMemoryMB, step: 256)
                Stepper("Disk: \(vm.diskSizeGB) GB", value: $vm.diskSizeGB, in: 1...128)
                Picker("Prikaz", selection: $vm.display) {
                    ForEach(VMDisplayMode.allCases) { Text($0.label).tag($0) }
                }
                Button(iso?.lastPathComponent ?? "Izaberi ISO (opciono)") { pickISO = true }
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

    private var maxMemoryMB: Int { max(512, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 2)) }
}

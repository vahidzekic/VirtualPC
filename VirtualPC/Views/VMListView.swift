import SwiftUI

/// Uzak ekran: lista pa detalji. Širok ekran (otvoren sklopivi iPhone, iPad, landscape): lista levo, VM desno.
struct VMListView: View {
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @State private var selection: VMConfiguration.ID?
    @State private var showCreate = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selection) {
                Section {
                    Label(engine.jitAvailable ? "JIT aktivan" : "JIT nije aktivan (sporo)",
                          systemImage: engine.jitAvailable ? "bolt.fill" : "tortoise.fill")
                        .foregroundStyle(engine.jitAvailable ? Color.green : Color.orange)
                }
                Section("Virtuelne mašine") {
                    if store.machines.isEmpty {
                        Text("Nema VM-ova. Dodaj prvi sa +.").foregroundStyle(.secondary)
                    }
                    ForEach(store.machines) { vm in
                        VMRow(vm: vm, state: engine.state(of: vm)).tag(vm.id)
                    }
                    .onDelete { idx in idx.map { store.machines[$0] }.forEach { try? store.delete($0) } }
                }
            }
            .navigationTitle("VirtualPC")
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
            .toolbar { Button { showCreate = true } label: { Image(systemName: "plus") } }
        } detail: {
            if let vm = store.machines.first(where: { $0.id == selection }) {
                VMDetailView(vm: vm)
            } else {
                ContentUnavailableView("Izaberi virtuelnu mašinu",
                                       systemImage: "desktopcomputer",
                                       description: Text("Ili napravi novu dugmetom +."))
            }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $showCreate) { CreateVMView() }
    }
}

private struct VMRow: View {
    let vm: VMConfiguration
    let state: VMState
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer").font(.title2)
                .foregroundStyle(state == .running ? Color.green : Color.secondary)
            VStack(alignment: .leading) {
                Text(vm.name).font(.headline)
                Text("\(vm.architecture.rawValue) · \(vm.cpuCores) CPU · \(vm.memoryMB) MB · \(state.label)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

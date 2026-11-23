import SwiftUI

/// Prilagodljiv raspored: na uskom ekranu (sklopljen telefon) lista pa detalji,
/// na širokom ekranu (otvoren sklopivi iPhone, iPad, landscape) lista levo i VM desno.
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
                    #if !NO_JIT
                    JITRow(jit: engine.jit)
                    #endif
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

/// Status JIT-a i dugme koje otvara StikDebug (iOS 27: JIT samo preko spoljnog debuggera).
private struct JITRow: View {
    @ObservedObject var jit: JITManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(jit.state.label, systemImage: icon)
                .foregroundStyle(color)
            if !jit.isReady {
                Button(jit.state == .waitingForDebugger ? "Čekam StikDebug…" : "Uključi JIT") { jit.enable() }
                    .buttonStyle(.borderedProminent)
                    .disabled(jit.state == .waitingForDebugger || jit.state == .preparing)
            }
        }
    }

    private var icon: String {
        switch jit.state {
        case .ready: "bolt.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .waitingForDebugger, .preparing: "hourglass"
        case .off: "tortoise.fill"
        }
    }
    private var color: Color {
        switch jit.state {
        case .ready: .green
        case .failed: .red
        default: .orange
        }
    }
}

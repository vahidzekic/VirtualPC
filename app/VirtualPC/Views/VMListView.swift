import SwiftUI
import UniformTypeIdentifiers

/// Prilagodljiv raspored: na uskom ekranu (sklopljen telefon) lista pa detalji,
/// na širokom ekranu (otvoren sklopivi iPhone, iPad, landscape) lista levo i VM desno.
struct VMListView: View {
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @State private var selection: VMConfiguration.ID?
    @EnvironmentObject var transfer: TransferCenter
    @State private var showCreate = false
    @State private var showUbuntu = false
    @State private var showImport = false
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
                        Text("Nema VM-ova. Dodaj prvi sa +, ili ga uvezi (dugi pritisak na +).").foregroundStyle(.secondary)
                        Button { showUbuntu = true } label: {
                            Label("Ubuntu Server u par klikova", systemImage: "bolt.horizontal.circle.fill")
                        }
                    }
                    ForEach(store.machines) { vm in
                        VMRow(vm: vm, state: engine.state(of: vm)).tag(vm.id)
                            .contextMenu { ExportMenuItems(vm: vm) }
                    }
                    .onDelete { idx in idx.map { store.machines[$0] }.forEach { try? store.delete($0) } }
                }
            }
            .navigationTitle("VirtualPC")
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
            .toolbar {
                Menu {
                    Button { showUbuntu = true } label: {
                        Label("Ubuntu Server u par klikova", systemImage: "bolt.horizontal.circle")
                    }
                    Button { showCreate = true } label: { Label("Nova VM", systemImage: "plus") }
                    Button { showImport = true } label: {
                        Label("Uvezi (VirtualPC, VirtualBox…)", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus")
                } primaryAction: {
                    showCreate = true
                }
                .accessibilityIdentifier("addMenu")
            }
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
        .sheet(isPresented: $showUbuntu) {
            NavigationStack {
                UbuntuQuickSetupView(onFinish: { showUbuntu = false })
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Zatvori") { showUbuntu = false } }
                    }
            }
        }
        // Više fajlova ili ceo folder: .ovf/.vbox + diskovi, ili VirtualBox folder VM-a.
        .fileImporter(isPresented: $showImport, allowedContentTypes: UTType.vmImportTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { transfer.analyze(urls) }
        }
        .onChange(of: transfer.lastImported) { _, vm in
            if let vm { selection = vm.id }
        }
        .onChange(of: store.lastCreatedID) { _, id in
            if let id { selection = id }
        }
    }
}

private struct VMRow: View {
    let vm: VMConfiguration
    let state: VMState
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer").font(.title2)
                .foregroundStyle(state == .running ? Color.green : state == .paused ? Color.orange : Color.secondary)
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

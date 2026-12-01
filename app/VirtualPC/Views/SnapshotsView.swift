import SwiftUI

/// Lista snapshot-ova VM-a: napravi (dok radi), vrati (odmah ako radi, inače pokreće VM iz snapshot-a) i obriši.
struct SnapshotsView: View {
    let vm: VMConfiguration
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @Environment(\.dismiss) private var dismiss
    @State private var askName = false
    @State private var newName = ""
    @State private var toRestore: DiskSnapshot?
    @State private var toDelete: DiskSnapshot?

    /// Uvek najnovija konfiguracija (pendingSnapshotDeletes se menja dok je lista otvorena).
    private var current: VMConfiguration { store.machines.first { $0.id == vm.id } ?? vm }

    var body: some View {
        let state = engine.state(of: current)
        let list = engine.userSnapshots(current)
        let busy = engine.busy[vm.id]
        NavigationStack {
            List {
                Section {
                    Button {
                        newName = Self.defaultName()
                        askName = true
                    } label: {
                        Label("Napravi snapshot", systemImage: "camera.badge.clock")
                    }
                    .disabled(!state.isActive || busy != nil)
                    .accessibilityIdentifier("newSnapshot")
                } footer: {
                    Text(state.isActive
                         ? String(localized: "Snapshot čuva disk, RAM i stanje uređaja. Vraćanje je trenutno i VM nastavlja tačno odatle.")
                         : String(localized: "Snapshot se pravi dok VM radi. Vraćanje ugašenog VM-a ga pokreće iz izabranog snapshot-a."))
                }

                if let busy {
                    Section { HStack { ProgressView(); Text(busy.isEmpty ? String(localized: "Radim…") : busy) } }
                }

                Section("Snapshot-ovi") {
                    if list.isEmpty {
                        Text("Nema snapshot-ova.").foregroundStyle(.secondary)
                    }
                    ForEach(list) { snap in
                        Button { toRestore = snap } label: { SnapshotRow(snapshot: snap) }
                            .foregroundStyle(.primary)
                            .disabled(busy != nil || state == .starting || state == .stopping)
                            .swipeActions {
                                Button("Obriši", role: .destructive) { toDelete = snap }
                            }
                            .contextMenu {
                                Button { toRestore = snap } label: { Label("Vrati", systemImage: "clock.arrow.circlepath") }
                                Button(role: .destructive) { toDelete = snap } label: { Label("Obriši", systemImage: "trash") }
                            }
                    }
                }
                if !current.pendingSnapshotDeletes.filter({ $0 != DiskSnapshot.suspendName }).isEmpty {
                    Section {
                        Text("Obrisani snapshot-ovi se uklanjaju sa diska pri sledećem pokretanju VM-a.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Snapshot-ovi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Gotovo") { dismiss() } }
            }
            .onAppear { engine.refreshSnapshots(current, store: store) }
            .alert("Novi snapshot", isPresented: $askName) {
                TextField("Ime", text: $newName)
                Button("Napravi") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let problem = engine.validateSnapshotName(name, for: current) {
                        engine.lastError[vm.id] = problem
                    } else {
                        engine.createSnapshot(current, name: name)
                    }
                }
                Button("Otkaži", role: .cancel) {}
            } message: {
                Text("VM se kratko zaustavlja dok se RAM upisuje na disk.")
            }
            .confirmationDialog(toRestore.map { String(localized: "Vrati „\($0.name)“?") } ?? "", isPresented: Binding(
                get: { toRestore != nil }, set: { if !$0 { toRestore = nil } }), titleVisibility: .visible) {
                Button(state.isActive ? String(localized: "Vrati") : String(localized: "Pokreni iz snapshot-a")) {
                    if let s = toRestore {
                        engine.restoreSnapshot(current, name: s.name, store: store)
                        if !state.isActive { dismiss() }
                    }
                }
                Button("Otkaži", role: .cancel) {}
            } message: {
                Text(state.isActive
                     ? String(localized: "Trenutno stanje VM-a (i sve izmene na disku posle snapshot-a) se gubi.")
                     : String(localized: "Izmene na disku posle ovog snapshot-a se gube."))
            }
            .confirmationDialog(toDelete.map { String(localized: "Obriši „\($0.name)“?") } ?? "", isPresented: Binding(
                get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
                Button("Obriši", role: .destructive) {
                    if let s = toDelete { engine.deleteSnapshot(current, name: s.name, store: store) }
                }
                Button("Otkaži", role: .cancel) {}
            }
            .alert("Greška", isPresented: Binding(
                get: { engine.lastError[vm.id] != nil }, set: { if !$0 { engine.lastError[vm.id] = nil } })) {
                Button("U redu", role: .cancel) {}
            } message: {
                Text(engine.lastError[vm.id] ?? "")
            }
        }
    }

    static func defaultName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return "Snapshot " + f.string(from: Date())
    }
}

private struct SnapshotRow: View {
    let snapshot: DiskSnapshot
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: snapshot.vmStateSize > 0 ? "memorychip" : "internaldrive")
                .font(.title3).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.name).font(.body)
                Text(details).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private var details: String {
        var parts = [snapshot.date.formatted(date: .abbreviated, time: .shortened)]
        if snapshot.vmStateSize > 0 {
            parts.append("RAM " + ByteCountFormatter.string(fromByteCount: Int64(snapshot.vmStateSize), countStyle: .memory))
        } else {
            parts.append(String(localized: "samo disk"))
        }
        return parts.joined(separator: " · ")
    }
}

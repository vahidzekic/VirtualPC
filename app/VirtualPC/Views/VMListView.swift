import SwiftUI
import UniformTypeIdentifiers

/// Glavni ekran. Raspored bira `AdaptiveRoot` prema stvarnoj veličini prozora:
/// - jedna kolona (Duo uspravno, sklopljen telefon): lista, pa dodir otvara VM preko cele širine;
/// - dve kolone (Duo položeno, iPad): lista levo, izabrani VM desno.
/// Izbor VM-a, prikaz (ekran/konzola) i ceo ekran žive ovde, pa preživljavaju okretanje telefona.
struct VMListView: View {
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @EnvironmentObject var transfer: TransferCenter
    @Environment(\.layoutMode) private var layout
    @State private var selection: VMConfiguration.ID?
    @State private var showCreate = false
    @State private var showImport = false
    @State private var showUbuntu = false
    @State private var showAbout = false
    @State private var consoleShown: Set<UUID> = []
    @State private var fullScreen: FullScreenItem?

    var body: some View {
        Group {
            switch layout {
            case .single: singleColumn
            case .split: twoColumns
            }
        }
        .sheet(isPresented: $showCreate) { CreateVMView() }
        .sheet(isPresented: $showAbout) { AboutView() }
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
        .onChange(of: store.machines.map(\.id)) { _, ids in
            if let s = selection, !ids.contains(s) { selection = nil }
        }
        #if DEBUG
        .task {
            if let name = UIDemo.value("-uiSelect") {
                try? await Task.sleep(for: .milliseconds(300))
                selection = store.machines.first { $0.name == name }?.id
            }
        }
        #endif
        .fullScreenCover(item: $fullScreen) { item in
            if let session = engine.displays[item.id] {
                VMFullScreenDisplay(session: session)
            } else {
                FullScreenClosed()
            }
        }
    }

    // MARK: Rasporedi

    /// Uspravno: NavigationStack čija putanja prati izbor, pa okretanje u položeno zadržava isti VM.
    private var singleColumn: some View {
        NavigationStack(path: Binding(get: { selection.map { [$0] } ?? [] },
                                      set: { selection = $0.last })) {
            machineList
                .navigationDestination(for: VMConfiguration.ID.self) { id in detail(for: id) }
        }
    }

    private var twoColumns: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                NavigationStack { machineList }
                    .frame(width: min(max(geo.size.width * 0.36, 240), 320))
                Divider().ignoresSafeArea()
                NavigationStack { detail(for: selection) }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private func detail(for id: VMConfiguration.ID?) -> some View {
        if let vm = store.machines.first(where: { $0.id == id }) {
            VMDetailView(vm: vm,
                         showConsole: Binding(get: { consoleShown.contains(vm.id) },
                                              set: { if $0 { consoleShown.insert(vm.id) } else { consoleShown.remove(vm.id) } }),
                         onFullScreen: { fullScreen = FullScreenItem(id: vm.id) })
                .id(vm.id)
        } else {
            NoSelectionView(hasMachines: !store.machines.isEmpty,
                            onCreate: { showCreate = true }, onImport: { showImport = true },
                            onUbuntu: { showUbuntu = true })
        }
    }

    // MARK: Lista

    private var machineList: some View {
        ScrollViewReader { proxy in
        List {
            #if !NO_JIT
            Section { JITRow(jit: engine.jit) }
            #endif
            Section {
                // U dve kolone desna strana već prikazuje dobrodošlicu, pa je ovde ne ponavljamo.
                if store.machines.isEmpty && layout == .single {
                    EmptyMachinesRow(onCreate: { showCreate = true }, onImport: { showImport = true },
                                     onUbuntu: { showUbuntu = true })
                }
                ForEach(store.machines) { vm in
                    row(vm)
                        .id(vm.id)
                        .contextMenu { ExportMenuItems(vm: vm) }
                }
                .onDelete { idx in idx.map { store.machines[$0] }.forEach { try? store.delete($0) } }
            } header: {
                if !store.machines.isEmpty { Text("Virtuelne mašine") }
            }
        }
        // Položeno je visina dragocena: bez praznog razmaka iznad JIT kartice.
        .listSectionSpacing(layout == .split ? .compact : .default)
        // Izabrani VM mora biti vidljiv u levoj koloni (položeno je visina samo ~466 pt).
        .onChange(of: selection) { _, id in
            if layout == .split, let id { withAnimation { proxy.scrollTo(id) } }
        }
        .onAppear {
            if layout == .split, let id = selection { proxy.scrollTo(id) }
        }
        }
        .navigationTitle("VirtualPC")
        .navigationBarTitleDisplayMode(layout == .split ? .inline : .automatic)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showAbout = true } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("O aplikaciji")
                    .accessibilityIdentifier("aboutButton")
            }
            ToolbarItem(placement: .primaryAction) {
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
        }
    }

    @ViewBuilder private func row(_ vm: VMConfiguration) -> some View {
        let state = engine.state(of: vm)
        switch layout {
        case .single:
            NavigationLink(value: vm.id) { VMRow(vm: vm, state: state) }
        case .split:
            let selected = selection == vm.id
            Button { selection = vm.id } label: { VMRow(vm: vm, state: state) }
                .buttonStyle(.plain)
                .listRowBackground(selected ? Color.accentColor.opacity(0.18) : Color(.secondarySystemGroupedBackground))
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

private struct FullScreenItem: Identifiable {
    let id: UUID
}

/// VM je ugašen dok je ekran bio preko celog prozora.
private struct FullScreenClosed: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "display.trianglebadge.exclamationmark").font(.largeTitle)
            Text("VM više ne radi.")
            Button("Zatvori") { dismiss() }.buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.night.ignoresSafeArea())
    }
}

private struct VMRow: View {
    let vm: VMConfiguration
    let state: VMState

    private var archShort: String {
        switch vm.architecture {
        case .aarch64: "ARM64"
        case .x86_64: "x86-64"
        case .i386: "x86"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            VMIcon(vm: vm, state: state)
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.name).font(.headline).lineLimit(1)
                Text("\(archShort) · \(vm.cpuCores) CPU · \(vm.memoryMB) MB")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(state.shortLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(state == .stopped ? Color.secondary : state.tint)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Prazna lista: logo i dva jasna dugmeta umesto skrivenog dugog pritiska na +.
private struct EmptyMachinesRow: View {
    let onCreate: () -> Void
    let onImport: () -> Void
    let onUbuntu: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image("LaunchLogo").resizable().scaledToFit().frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Još nema virtuelnih mašina").font(.headline)
            Text("Napravi novu iz šablona (Ubuntu, Windows) ili uvezi VM iz VirtualBox-a ili drugog uređaja.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack { buttons }
            }
            Button(action: onUbuntu) {
                Label("Ubuntu Server u par klikova", systemImage: "bolt.horizontal.circle.fill")
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onCreate) { Label("Nova VM", systemImage: "plus").labelStyle(.titleAndIcon) }
            .buttonStyle(.borderedProminent)
        Button(action: onImport) { Label("Uvezi…", systemImage: "square.and.arrow.down").labelStyle(.titleAndIcon) }
            .buttonStyle(.bordered)
    }
}

/// Desna kolona dok nijedan VM nije izabran.
private struct NoSelectionView: View {
    let hasMachines: Bool
    let onCreate: () -> Void
    let onImport: () -> Void
    let onUbuntu: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image("LaunchLogo").resizable().scaledToFit().frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text(hasMachines ? String(localized: "Izaberi virtuelnu mašinu") : String(localized: "Dobrodošao u VirtualPC"))
                .font(.title3.weight(.semibold))
            Text(hasMachines ? String(localized: "Lista je levo. Ili napravi novu.") : String(localized: "Napravi prvu virtuelnu mašinu ili uvezi postojeću."))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button(action: onCreate) { Label("Nova VM", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                Button(action: onImport) { Label("Uvezi…", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.bordered)
            }
            if !hasMachines {
                Button(action: onUbuntu) {
                    Label("Ubuntu Server u par klikova", systemImage: "bolt.horizontal.circle.fill")
                }
                .font(.callout)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                Button(jit.state == .waitingForDebugger ? String(localized: "Čekam StikDebug…") : String(localized: "Uključi JIT")) { jit.enable() }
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

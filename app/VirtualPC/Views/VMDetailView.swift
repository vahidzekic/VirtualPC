import SwiftUI

struct VMDetailView: View {
    let vm: VMConfiguration
    /// Ekran ili konzola: čuva ga lista, pa izbor ostaje i posle okretanja telefona.
    @Binding var showConsole: Bool
    var onFullScreen: () -> Void = {}
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    /// Specifikacija je podrazumevano sklopljena: na Duo-u (678×466 položeno) konzoli treba visina.
    @AppStorage("vmDetailInfoExpanded") private var infoExpanded = false
    @State private var showSnapshots = false

    var body: some View {
        GeometryReader { geo in
            // Odlučuje stvarna visina, ne size class: iPad u dve kolone je "regular", a Duo
            // položeno ima samo ~400 pt ispod trake, gde specifikacija pojede konzolu.
            content(roomy: geo.size.height >= 720 && geo.size.width >= 500)
        }
        .navigationTitle(vm.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { engine.refreshSnapshots(vm, store: store) }
        .sheet(isPresented: $showSnapshots) { SnapshotsView(vm: vm) }
        .alert("Greška", isPresented: Binding(
            get: { !showSnapshots && engine.lastError[vm.id] != nil },
            set: { if !$0 { engine.lastError[vm.id] = nil } })) {
            Button("U redu", role: .cancel) {}
        } message: {
            Text(engine.lastError[vm.id] ?? "")
        }
        .toolbar {
            Button { showSnapshots = true } label: {
                Label("Snapshot-ovi", systemImage: "clock.arrow.circlepath")
            }
            .accessibilityIdentifier("snapshots")
            Menu {
                ExportMenuItems(vm: vm)
            } label: {
                Label("Izvezi", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("exportMenu")
        }
    }

    @ViewBuilder private func content(roomy: Bool) -> some View {
        let state = engine.state(of: vm)
        VStack(spacing: 10) {
            VMSummaryCard(vm: vm, state: state, expanded: roomy ? .constant(true) : $infoExpanded)
            if let port = vm.sshHostPort {
                SSHInfoView(port: port, user: vm.sshUser ?? "ubuntu",
                            ready: state == .running && vm.seedFileName != nil
                                && (engine.consoleOutput[vm.id] ?? "").contains(CloudInit.readyMarker))
            }
            if QEMURunner.shared.hasRunThisLaunch && (state == .stopped || state.isFailed) && engine.hasSuspendedState(vm) {
                Text("QEMU može da radi jednom po otvaranju aplikacije. Za nastavak zatvori aplikaciju (prevuci nagore) i otvori je ponovo.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            let canBootCD = vm.isoFileName != nil && state == .stopped && !engine.hasSuspendedState(vm)
            let hasScreen = vm.display == .graphical && engine.displays[vm.id] != nil
            // Jedan red kad stane (Duo položeno, iPad): visina ostaje za ekran VM-a.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    options(canBootCD: canBootCD, hasScreen: hasScreen)
                    VMControls(vm: vm, showsPlainState: false)
                }
                VStack(spacing: 8) {
                    VMControls(vm: vm, showsPlainState: false)
                    if canBootCD || hasScreen {
                        HStack(spacing: 10) {
                            options(canBootCD: canBootCD, hasScreen: hasScreen)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            if vm.display == .graphical, let display = engine.displays[vm.id], !showConsole {
                VMDisplayView(session: display, onFullScreen: onFullScreen)
                    .layoutPriority(1)
            } else {
                ConsoleView(text: engine.consoleOutput[vm.id] ?? "",
                            onSend: engine.canType(vm) ? { engine.sendToConsole(vm, $0) } : nil)
                    .frame(minHeight: 140)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, roomy ? 24 : 12)
        .padding(.vertical, roomy ? 16 : 8)
    }
}

extension VMDetailView {
    /// Instalacija sa CD-a i izbor ekran/konzola.
    @ViewBuilder func options(canBootCD: Bool, hasScreen: Bool) -> some View {
        if canBootCD {
            Toggle("Sa CD-a", isOn: Binding(
                get: { vm.bootFromCD },
                set: { var v = vm; v.bootFromCD = $0; try? store.save(v) }))
            .toggleStyle(.button)
            .fixedSize()
            .accessibilityHint("Pokreni sa instalacionog CD-a")
        }
        if hasScreen {
            Picker("Prikaz", selection: $showConsole) {
                Text("Ekran").tag(false)
                Text("Konzola").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }
}

/// Stanje i kratka specifikacija u jednom redu; dodir otvara punu specifikaciju.
struct VMSummaryCard: View {
    let vm: VMConfiguration
    let state: VMState
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    VMIcon(vm: vm, state: state, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.label).font(.subheadline.weight(.semibold))
                            .foregroundStyle(state == .stopped ? Color.primary : state.tint)
                            .lineLimit(2)
                        Text("\(vm.cpuCores) CPU · \(vm.memoryMB) MB · \(vm.diskSizeGB) GB")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(state.label), \(vm.cpuCores) CPU, \(vm.memoryMB) MB")
            .accessibilityHint(expanded ? String(localized: "Sakrij detalje") : String(localized: "Prikaži detalje"))
            if expanded {
                VMInfoGrid(vm: vm)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Dugmad za stanje VM-a: pokreni/nastavi, pauza, gašenje i čuvanje stanja.
/// Na uskom ekranu (sklopljen Duo, 382 pt) stanu dva dugmeta i meni sa ostalim radnjama.
struct VMControls: View {
    let vm: VMConfiguration
    /// Obično stanje ("Radi") već piše na kartici iznad, pa ga detalji ne ponavljaju.
    /// Posebna stanja (rad u toku, sačuvano stanje) se uvek prikazuju.
    var showsPlainState = true
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager

    var body: some View {
        let state = engine.state(of: vm)
        let busy = engine.busy[vm.id]
        HStack(spacing: 8) {
            if let busy, !busy.isEmpty {
                ProgressView()
                Text(busy).font(.subheadline)
            } else {
                if engine.hasSuspendedState(vm) && state == .stopped {
                    Text("Stanje sačuvano").font(.subheadline)
                } else if showsPlainState {
                    Text(state.label).font(.subheadline)
                }
            }
            Spacer()
            switch state {
            case .running:
                Button { engine.pause(vm) } label: { Label("Pauza", systemImage: "pause.fill") }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("pause")
                Button("Zaustavi", role: .destructive) { engine.stop(vm) }
                    .buttonStyle(.borderedProminent)
                activeMenu
            case .paused:
                Button { engine.resume(vm) } label: { Label("Nastavi", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("resume")
                Button("Zaustavi", role: .destructive) { engine.stop(vm) }
                    .buttonStyle(.bordered)
                activeMenu
            default:
                if engine.hasSuspendedState(vm) {
                    Button { engine.start(vm, store: store, restoring: DiskSnapshot.suspendName) } label: {
                        Label("Nastavi", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state == .starting || state == .stopping)
                    .accessibilityIdentifier("resumeSaved")
                    Menu {
                        Button(role: .destructive) { engine.start(vm, store: store) } label: {
                            Label("Pokreni iznova (odbaci stanje)", systemImage: "arrow.counterclockwise")
                        }
                    } label: { Image(systemName: "ellipsis.circle").imageScale(.large) }
                } else {
                    Button("Pokreni") { engine.start(vm, store: store) }
                        .buttonStyle(.borderedProminent)
                        .disabled(state == .starting || state == .stopping)
                }
            }
        }
        .disabled(busy != nil)
    }

    private var activeMenu: some View {
        Menu {
            Button { engine.suspend(vm) } label: {
                Label("Sačuvaj stanje i ugasi", systemImage: "square.and.arrow.down")
            }
            Button {
                engine.createSnapshot(vm, name: SnapshotsView.defaultName())
            } label: {
                Label("Brzi snapshot", systemImage: "camera.badge.clock")
            }
        } label: { Image(systemName: "ellipsis.circle").imageScale(.large) }
        .accessibilityIdentifier("vmMore")
    }
}

/// Serijska konzola gosta: izlaz se sam pomera na dno, a ispod je polje za kucanje
/// (Enter šalje red) i dugmad za tastere kojih nema na iOS tastaturi.
struct ConsoleView: View {
    let text: String
    var onSend: ((String) -> Void)? = nil
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text.isEmpty ? String(localized: "Konzola je prazna.") : text)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .onChange(of: text) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .padding(10)
            .background(Brand.night)
            .foregroundStyle(Brand.cyan)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let onSend {
                HStack(spacing: 6) {
                    TextField("Kucaj u konzolu…", text: $input)
                        .font(.system(.callout, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .submitLabel(.send)
                        .onSubmit {
                            onSend(input + "\r")
                            input = ""
                            focused = true
                        }
                    Button { onSend(input + "\r"); input = "" } label: { Image(systemName: "return") }
                        .accessibilityLabel("Enter")
                    Button("Tab") { onSend(input + "\t"); input = "" }
                    Button("^C") { onSend("\u{03}") }
                        .accessibilityLabel("Control C")
                }
                .buttonStyle(.bordered)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Na velikom ekranu iznad konzole prikazujemo specifikaciju VM-a.
struct VMInfoGrid: View {
    let vm: VMConfiguration
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow { Text("Arhitektura").foregroundStyle(.secondary); Text(vm.architecture.label) }
            GridRow { Text("CPU / RAM").foregroundStyle(.secondary); Text("\(vm.cpuCores) jezgra · \(vm.memoryMB) MB") }
            GridRow { Text("Disk").foregroundStyle(.secondary); Text("\(vm.diskSizeGB) GB qcow2") }
            GridRow { Text("ISO").foregroundStyle(.secondary); Text(vm.isoFileName ?? String(localized: "nema")) }
            GridRow { Text("Prikaz").foregroundStyle(.secondary); Text(vm.display.label) }
            if vm.architecture.isX86 {
                GridRow { Text("Hardver").foregroundStyle(.secondary); Text(vm.hardware.label) }
            }
            GridRow {
                Text("Portovi").foregroundStyle(.secondary)
                Text(vm.portForwards.isEmpty ? String(localized: "nema") :
                     vm.portForwards.map { "\($0.hostPort) → \($0.guestPort)" }.joined(separator: ", "))
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pokazuje tačnu ssh komandu za Mac: IP telefona na Wi-Fi mreži i prosleđeni port.
struct SSHInfoView: View {
    let port: Int
    var user = "ubuntu"
    /// cloud-init je završio (VM sa seed-om): SSH sigurno radi.
    var ready = false
    @State private var ip = NetworkInfo.wifiIPv4()
    @State private var copied = false

    private var command: String { "ssh -p \(port) \(user)@\(ip ?? String(localized: "<IP telefona>"))" }

    var body: some View {
        // Uspravno na Duo-u (~360 pt) komanda i dugme ne staju u isti red.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                commandText
                Spacer(minLength: 0)
                copyButton
            }
            VStack(alignment: .leading, spacing: 8) {
                commandText
                copyButton
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { ip = NetworkInfo.wifiIPv4() }
    }

    private var commandText: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "terminal").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(command).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                if ready {
                    Label("SSH je spreman", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                } else {
                    Text(ip == nil ? String(localized: "Telefon nije na Wi-Fi mreži") : String(localized: "Sa Mac-a na istoj Wi-Fi mreži"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = command
            copied = true
        } label: {
            Label(copied ? String(localized: "Kopirano") : String(localized: "Kopiraj"), systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

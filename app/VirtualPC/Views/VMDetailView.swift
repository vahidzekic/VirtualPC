import SwiftUI

struct VMDetailView: View {
    let vm: VMConfiguration
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @State private var showConsole = false
    @State private var fullScreen = false

    var body: some View {
        let state = engine.state(of: vm)
        let wide = hSize == .regular
        VStack(spacing: 12) {
            // Na niskom ekranu (iPhone landscape) konzola dobija sav prostor.
            if wide && vSize != .compact { VMInfoGrid(vm: vm) }
            if let port = vm.sshHostPort {
                SSHInfoView(port: port, user: vm.sshUser ?? "ubuntu",
                            ready: state == .running && vm.seedFileName != nil
                                && (engine.consoleOutput[vm.id] ?? "").contains(CloudInit.readyMarker))
            }
            HStack {
                Text(state.label).font(.subheadline)
                Spacer()
                if state == .running {
                    Button("Zaustavi", role: .destructive) { engine.stop(vm) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Pokreni") { engine.start(vm, store: store) }
                        .buttonStyle(.borderedProminent)
                        .disabled(state == .starting || state == .stopping)
                }
            }
            if vm.isoFileName != nil && state == .stopped {
                Toggle("Pokreni sa CD-a (instalacija)", isOn: Binding(
                    get: { vm.bootFromCD },
                    set: { var v = vm; v.bootFromCD = $0; try? store.save(v) }))
                .font(.subheadline)
            }
            if vm.display == .graphical, let display = engine.displays[vm.id] {
                Picker("Prikaz", selection: $showConsole) {
                    Text("Ekran").tag(false)
                    Text("Konzola").tag(true)
                }
                .pickerStyle(.segmented)
                if showConsole {
                    ConsoleView(text: engine.consoleOutput[vm.id] ?? "",
                                onSend: engine.canType(vm) ? { engine.sendToConsole(vm, $0) } : nil)
                } else {
                    VMDisplayView(session: display, onFullScreen: { fullScreen = true })
                        .fullScreenCover(isPresented: $fullScreen) { VMFullScreenDisplay(session: display) }
                }
            } else {
                ConsoleView(text: engine.consoleOutput[vm.id] ?? "",
                            onSend: engine.canType(vm) ? { engine.sendToConsole(vm, $0) } : nil)
            }
        }
        .padding(wide ? 24 : 16)
        .navigationTitle(vm.name)
        .navigationBarTitleDisplayMode(wide ? .large : .inline)
        .toolbar {
            Menu {
                ExportMenuItems(vm: vm)
            } label: {
                Label("Izvezi", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("exportMenu")
        }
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
                    Text(text.isEmpty ? "Konzola je prazna." : text)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .onChange(of: text) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .padding(8)
            .background(.black.opacity(0.9))
            .foregroundStyle(.green)
            .clipShape(RoundedRectangle(cornerRadius: 8))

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
                    Button("↵") { onSend(input + "\r"); input = "" }
                    Button("Tab") { onSend(input + "\t"); input = "" }
                    Button("^C") { onSend("\u{03}") }
                }
                .buttonStyle(.bordered)
                .font(.callout)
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
            GridRow { Text("ISO").foregroundStyle(.secondary); Text(vm.isoFileName ?? "nema") }
            GridRow { Text("Prikaz").foregroundStyle(.secondary); Text(vm.display.label) }
            if vm.architecture.isX86 {
                GridRow { Text("Hardver").foregroundStyle(.secondary); Text(vm.hardware.label) }
            }
            GridRow {
                Text("Portovi").foregroundStyle(.secondary)
                Text(vm.portForwards.isEmpty ? "nema" :
                     vm.portForwards.map { "\($0.hostPort) → \($0.guestPort)" }.joined(separator: ", "))
            }
        }
        .font(.callout)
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

    private var command: String { "ssh -p \(port) \(user)@\(ip ?? "<IP telefona>")" }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "terminal")
            VStack(alignment: .leading, spacing: 2) {
                Text(command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                if ready {
                    Label("SSH je spreman", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                } else {
                    Text(ip == nil ? "Telefon nije na Wi-Fi mreži" : "Sa Mac-a na istoj Wi-Fi mreži")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(copied ? "Kopirano" : "Kopiraj") {
                UIPasteboard.general.string = command
                copied = true
            }
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .onAppear { ip = NetworkInfo.wifiIPv4() }
    }
}

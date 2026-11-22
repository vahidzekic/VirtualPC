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
            if let port = vm.sshHostPort { SSHInfoView(port: port) }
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
                    ConsoleView(text: engine.consoleOutput[vm.id] ?? "")
                } else {
                    VMDisplayView(session: display, onFullScreen: { fullScreen = true })
                        .fullScreenCover(isPresented: $fullScreen) { VMFullScreenDisplay(session: display) }
                }
            } else {
                ConsoleView(text: engine.consoleOutput[vm.id] ?? "")
            }
        }
        .padding(wide ? 24 : 16)
        .navigationTitle(vm.name)
        .navigationBarTitleDisplayMode(wide ? .large : .inline)
    }
}

/// MVP: samo prikaz izlaza. Sledeći korak je unos preko serial.sock i grafički ekran preko VNC-a.
struct ConsoleView: View {
    let text: String
    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Konzola je prazna." : text)
                .font(.system(.footnote, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(8)
        .background(.black.opacity(0.9))
        .foregroundStyle(.green)
        .clipShape(RoundedRectangle(cornerRadius: 8))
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
    @State private var ip = NetworkInfo.wifiIPv4()
    @State private var copied = false

    private var command: String { "ssh -p \(port) ubuntu@\(ip ?? "<IP telefona>")" }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "terminal")
            VStack(alignment: .leading, spacing: 2) {
                Text(command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Text(ip == nil ? "Telefon nije na Wi-Fi mreži" : "Sa Mac-a na istoj Wi-Fi mreži")
                    .font(.caption).foregroundStyle(.secondary)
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

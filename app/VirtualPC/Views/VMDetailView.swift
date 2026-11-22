import SwiftUI

struct VMDetailView: View {
    let vm: VMConfiguration
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        let state = engine.state(of: vm)
        let wide = hSize == .regular
        VStack(spacing: 12) {
            // Na niskom ekranu (iPhone landscape) konzola dobija sav prostor.
            if wide && vSize != .compact { VMInfoGrid(vm: vm) }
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
            ConsoleView(text: engine.consoleOutput[vm.id] ?? "")
        }
        .padding(wide ? 24 : 16)
        .navigationTitle(vm.name)
        .navigationBarTitleDisplayMode(wide ? .large : .inline)
    }
}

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

struct VMInfoGrid: View {
    let vm: VMConfiguration
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow { Text("Arhitektura").foregroundStyle(.secondary); Text(vm.architecture.label) }
            GridRow { Text("CPU / RAM").foregroundStyle(.secondary); Text("\(vm.cpuCores) jezgra · \(vm.memoryMB) MB") }
            GridRow { Text("Disk").foregroundStyle(.secondary); Text("\(vm.diskSizeGB) GB qcow2") }
            GridRow { Text("ISO").foregroundStyle(.secondary); Text(vm.isoFileName ?? "nema") }
            GridRow { Text("Prikaz").foregroundStyle(.secondary); Text(vm.display.label) }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

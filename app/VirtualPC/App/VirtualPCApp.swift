import SwiftUI

@main
struct VirtualPCApp: App {
    @StateObject private var store = VMStore()
    @StateObject private var engine = VMEngineManager()
    @StateObject private var transfer = TransferCenter()
    @StateObject private var ubuntu = UbuntuCloudInstaller()

    /// Za testiranje bez dodira (npr. `xcrun devicectl device process launch ... -- -autostart "Alpine"`):
    /// pokreće VM sa tim ID-jem ili imenom odmah po otvaranju aplikacije.
    @MainActor private func autostartIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-autostart"), i + 1 < args.count else { return }
        let key = args[i + 1]
        // ID ili ime; ako više VM-ova ima isto ime, uzima se najnoviji.
        guard let vm = store.machines.first(where: { $0.id.uuidString == key.uppercased() })
                ?? store.machines.last(where: { $0.name == key }) else { return }
        engine.start(vm, store: store)
    }

    var body: some Scene {
        WindowGroup {
            AdaptiveRoot {
                VMListView()
            }
            // Modifikator čita TransferCenter iz okruženja, pa environmentObject mora biti spolja.
            .modifier(TransferPresentation())
            .environmentObject(store)
            .environmentObject(engine)
            .environmentObject(transfer)
            .environmentObject(ubuntu)
            .task { autostartIfRequested() }
            // "Otvori u VirtualPC" iz Files-a, AirDrop-a ili Mail-a (.vpcvm, .ova, .vdi...).
            .onOpenURL { url in transfer.analyze([url]) }
        }
    }
}

/// iPhone Duo otvoren ima prozor 466×678 pt, a iOS ga prijavljuje kao "compact".
/// Uspravno je preusko za dve kolone (konzola bi dobila ~100 pt), pa tada ostaje jedna kolona.
/// Položeno (678 pt i šire) forsiramo "regular", pa NavigationSplitView prikazuje listu levo i VM desno.
struct AdaptiveRoot<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var systemSize
    @ViewBuilder var content: Content
    static var splitMinWidth: CGFloat { 640 }

    static func wantsSplit(_ geo: GeometryProxy) -> Bool {
        let fullWidth = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
        return fullWidth >= splitMinWidth && geo.size.width > geo.size.height
    }

    var body: some View {
        GeometryReader { geo in
            content
                .environment(\.horizontalSizeClass,
                             Self.wantsSplit(geo) ? .regular : systemSize)
        }
    }
}

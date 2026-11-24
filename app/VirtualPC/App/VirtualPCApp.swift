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
                // Unutar AdaptiveRoot, da kartica napretka i sheet-ovi prate prozor (i -uiFrame u Debug-u).
                // environmentObject-i su spolja, a okruženje se prenosi i ovamo.
                VMListView()
                    .modifier(TransferPresentation())
            }
            .environmentObject(store)
            .environmentObject(engine)
            .environmentObject(transfer)
            .environmentObject(ubuntu)
            .task {
                #if DEBUG
                UIDemo.setUp(store: store, transfer: transfer)
                #endif
                autostartIfRequested()
            }
            // "Otvori u VirtualPC" iz Files-a, AirDrop-a ili Mail-a (.vpcvm, .ova, .vdi...).
            .onOpenURL { url in transfer.analyze([url]) }
        }
    }
}

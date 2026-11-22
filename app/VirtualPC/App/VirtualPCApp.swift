import SwiftUI

@main
struct VirtualPCApp: App {
    @StateObject private var store = VMStore()
    @StateObject private var engine = VMEngineManager()

    var body: some Scene {
        WindowGroup {
            AdaptiveRoot {
                VMListView()
            }
            .environmentObject(store)
            .environmentObject(engine)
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

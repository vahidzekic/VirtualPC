import SwiftUI

// MARK: - Raspored za iPhone Duo

/// Kako je trenutno raspoređen glavni prozor.
/// - `single`: jedna kolona (lista, pa VM preko cele širine). Duo otvoren uspravno, sklopljen telefon.
/// - `split`: lista levo, VM desno. Duo otvoren položeno, iPad, široki prozori.
enum LayoutMode: Equatable {
    case single, split
}

private struct LayoutModeKey: EnvironmentKey {
    static let defaultValue: LayoutMode = .single
}

extension EnvironmentValues {
    var layoutMode: LayoutMode {
        get { self[LayoutModeKey.self] }
        set { self[LayoutModeKey.self] = newValue }
    }
}

/// iPhone Duo otvoren ima prozor 466×678 pt, ali uspravno je upotrebljivo samo ~382 pt širine
/// (desno je kolona statusne trake od 84 pt), pa tada ostaje jedna kolona: konzola bi u dve kolone
/// dobila ~100 pt. Položeno (678 pt i šire) prikazujemo dve kolone.
///
/// Raspored biramo sami prema stvarnoj veličini prozora, a ne prema size class-u: iOS Duo uvek
/// prijavljuje kao "compact", a NavigationSplitView se sklapa po UIKit trait-u, ne po SwiftUI okruženju.
struct AdaptiveRoot<Content: View>: View {
    @ViewBuilder var content: Content

    static var splitMinWidth: CGFloat { 640 }

    static func mode(for size: CGSize, insets: EdgeInsets) -> LayoutMode {
        let fullWidth = size.width + insets.leading + insets.trailing
        return fullWidth >= splitMinWidth && size.width > size.height ? .split : .single
    }

    var body: some View {
        GeometryReader { geo in
            content
                .environment(\.layoutMode, Self.mode(for: geo.size, insets: geo.safeAreaInsets))
        }
        .debugFrame()
    }
}

// MARK: - Brend (logo C "Preklopni Duo")

enum Brand {
    static let violet = Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFF / 255)
    static let cyan = Color(red: 0x22 / 255, green: 0xD3 / 255, blue: 0xEE / 255)
    static let night = Color(red: 0x0A / 255, green: 0x0D / 255, blue: 0x24 / 255)
    static let nightTop = Color(red: 0x1A / 255, green: 0x21 / 255, blue: 0x50 / 255)

    /// Ljubičasto → cijan, kao "PC" u logotipu.
    static let gradient = LinearGradient(colors: [violet, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let nightGradient = LinearGradient(colors: [nightTop, night], startPoint: .top, endPoint: .bottom)
}

/// Ikonica VM-a u listi: zaobljen kvadrat u bojama brenda, sivi dok VM ne radi.
struct VMIcon: View {
    let vm: VMConfiguration
    let state: VMState
    var size: CGFloat = 40

    private var symbol: String {
        switch vm.architecture {
        case .aarch64: vm.display == .graphical ? "display" : "terminal"
        case .x86_64, .i386: "pc"
        }
    }
    private var active: Bool { state == .running || state == .starting || state == .paused }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(active ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Brand.nightGradient))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Brand.cyan)
            }
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(state.tint)
                    .frame(width: size * 0.28, height: size * 0.28)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)
    }
}

extension VMState {
    var tint: Color {
        switch self {
        case .running: .green
        case .starting, .stopping, .paused: .orange
        case .failed: .red
        case .stopped: .gray
        }
    }
    var shortLabel: String {
        if case .failed = self { return String(localized: "Greška") }
        return label
    }
}

// MARK: - Provera izgleda bez telefona (samo Debug)

/// Za snimke ekrana u simulatoru: `-uiFrame 466x678` (Duo uspravno) ili `-uiFrame 678x466` (položeno)
/// sabija aplikaciju u prozor te veličine, a `-uiInset 84` dodaje desnu kolonu statusne trake.
/// Tako se raspored proverava i na simulatoru koji ne može da se otvori ni okrene.
private struct DebugFrame: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if let spec = Self.spec {
            content
                // Kolona statusne trake: uspravno desno, položeno gore (kao na telefonu).
                .padding(.trailing, spec.portrait ? spec.inset : 0)
                .padding(.top, spec.portrait ? 0 : spec.inset / 2)
                .frame(width: spec.width, height: spec.height)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.gray.opacity(0.5)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.gray.opacity(0.25).ignoresSafeArea())
        } else {
            content
        }
        #else
        content
        #endif
    }

    #if DEBUG
    struct Spec { let width, height, inset: CGFloat; var portrait: Bool { height > width } }

    static let spec: Spec? = {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let parts = value("-uiFrame")?.split(separator: "x").compactMap({ Double($0) }), parts.count == 2
        else { return nil }
        return Spec(width: parts[0], height: parts[1], inset: value("-uiInset").flatMap(Double.init) ?? 0)
    }()
    #endif
}

extension View {
    func debugFrame() -> some View { modifier(DebugFrame()) }
}

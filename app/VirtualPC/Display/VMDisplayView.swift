import SwiftUI
import UIKit

/// Grafički ekran VM-a sa trakom tastera iznad njega.
/// Prst radi kao touchpad: prevuci = pomeri kursor, tap = levi klik, tap sa dva prsta = desni klik,
/// zadrži pa prevuci = prevlačenje (levi taster držan), dva prsta gore/dole = točkić.
struct VMDisplayView: View {
    @ObservedObject var session: VNCSession
    var onFullScreen: (() -> Void)?
    @State private var keyboardVisible = false

    var body: some View {
        VStack(spacing: 6) {
            KeyBar(session: session, keyboardVisible: $keyboardVisible, onFullScreen: onFullScreen)
            ZStack {
                Color.black
                VNCSurface(session: session, keyboardVisible: $keyboardVisible)
                if session.image == nil || session.status != .connected {
                    VStack(spacing: 8) {
                        if case .closed(let err) = session.status {
                            Image(systemName: "display.trianglebadge.exclamationmark").font(.largeTitle)
                            Text(err ?? "Ekran je zatvoren")
                        } else {
                            ProgressView().tint(.white)
                            Text("Čekam ekran VM-a…")
                        }
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .font(.callout)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// Tasteri koji na iPhone tastaturi ne postoje ili su potrebni u Windows-u.
private struct KeyBar: View {
    @ObservedObject var session: VNCSession
    @Binding var keyboardVisible: Bool
    var onFullScreen: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key(systemImage: keyboardVisible ? "keyboard.chevron.compact.down" : "keyboard",
                    label: "Tastatura") { keyboardVisible.toggle() }
                key("Esc") { session.tap(Keysym.escape) }
                key("Start") { session.tap(Keysym.windows) }
                key("Ctrl+Alt+Del") { session.combo([Keysym.control, Keysym.alt, Keysym.delete]) }
                key("Alt+F4") { session.combo([Keysym.alt, Keysym.f(4)]) }
                key("Tab") { session.tap(Keysym.tab) }
                key(systemImage: "arrow.left", label: "Levo") { session.tap(Keysym.left) }
                key(systemImage: "arrow.up", label: "Gore") { session.tap(Keysym.up) }
                key(systemImage: "arrow.down", label: "Dole") { session.tap(Keysym.down) }
                key(systemImage: "arrow.right", label: "Desno") { session.tap(Keysym.right) }
                Menu("F1–F12") {
                    ForEach(1...12, id: \.self) { n in Button("F\(n)") { session.tap(Keysym.f(n)) } }
                }
                .buttonStyle(.bordered)
                key(systemImage: "cursorarrow.click.2", label: "Desni klik") { session.click(4) }
                key(systemImage: session.soundEnabled ? "speaker.wave.2" : "speaker.slash",
                    label: "Zvuk") { session.soundEnabled.toggle() }
                if let onFullScreen {
                    key(systemImage: "arrow.up.left.and.arrow.down.right", label: "Ceo ekran", action: onFullScreen)
                }
            }
            .font(.footnote)
            .padding(.horizontal, 2)
        }
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.bordered)
    }

    private func key(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: systemImage) }
            .buttonStyle(.bordered)
            .accessibilityLabel(label)
    }
}

/// Prikaz preko celog ekrana (npr. iPhone Duo položen).
struct VMFullScreenDisplay: View {
    @ObservedObject var session: VNCSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VMDisplayView(session: session)
            .padding(6)
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).symbolRenderingMode(.hierarchical)
                }
                .padding(8)  // overlay je već unutar sigurne zone (i desne kolone statusa na Duo-u)
                .accessibilityLabel("Zatvori ceo ekran")
            }
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
    }
}

// MARK: - UIKit površina (slika + dodir + tastatura)

private struct VNCSurface: UIViewRepresentable {
    let session: VNCSession
    @Binding var keyboardVisible: Bool

    func makeUIView(context: Context) -> VNCSurfaceView {
        let v = VNCSurfaceView()
        v.session = session
        v.onKeyboardHidden = { DispatchQueue.main.async { keyboardVisible = false } }
        return v
    }

    func updateUIView(_ v: VNCSurfaceView, context: Context) {
        v.session = session
        v.image = session.image
        if keyboardVisible && !v.isFirstResponder { v.becomeFirstResponder() }
        if !keyboardVisible && v.isFirstResponder { _ = v.resignFirstResponder() }
    }
}

final class VNCSurfaceView: UIView, UIKeyInput {
    weak var session: VNCSession?
    var onKeyboardHidden: (() -> Void)?
    /// Brzina kursora u touchpad modu: tačke ekrana telefona → pikseli ekrana VM-a.
    var trackpadSpeed: CGFloat = 1.6

    var image: CGImage? {
        didSet {
            guard image !== oldValue else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            imageLayer.contents = image
            CATransaction.commit()
        }
    }

    private let imageLayer = CALayer()
    private var lastPan = CGPoint.zero
    private var lastScroll: CGFloat = 0
    private var dragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.magnificationFilter = .linear
        imageLayer.minificationFilter = .trilinear
        layer.addSublayer(imageLayer)
        isMultipleTouchEnabled = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(onScroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let rightTap = UITapGestureRecognizer(target: self, action: #selector(onRightTap(_:)))
        rightTap.numberOfTouchesRequired = 2
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 8
        pan.require(toFail: hold)
        [pan, scroll, tap, rightTap, hold].forEach(addGestureRecognizer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    /// Pravougaonik u kom je slika VM-a (aspect fit).
    private var screenRect: CGRect {
        guard let size = session?.screenSize, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    /// Tačka na ekranu telefona → piksel ekrana VM-a.
    private func vmPoint(_ p: CGPoint) -> CGPoint {
        guard let size = session?.screenSize else { return .zero }
        let r = screenRect
        return CGPoint(x: min(max(0, (p.x - r.minX) / r.width * size.width), size.width - 1),
                       y: min(max(0, (p.y - r.minY) / r.height * size.height), size.height - 1))
    }

    /// Pomeraj prsta u tačkama → pomeraj u pikselima VM-a (u touchpad modu ubrzan).
    private func move(by d: CGPoint) {
        guard let session else { return }
        let r = screenRect
        let k = session.screenSize.width / max(r.width, 1)
        session.moveBy(dx: d.x * k * trackpadSpeed, dy: d.y * k * trackpadSpeed)
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let session else { return }
        let p = g.location(in: self)
        if session.absolutePointer {
            session.moveTo(vmPoint(p))
            return
        }
        switch g.state {
        case .began: lastPan = p
        case .changed:
            move(by: CGPoint(x: p.x - lastPan.x, y: p.y - lastPan.y))
            lastPan = p
        default: break
        }
    }

    @objc private func onHold(_ g: UILongPressGestureRecognizer) {
        guard let session else { return }
        let p = g.location(in: self)
        switch g.state {
        case .began:
            if session.absolutePointer { session.moveTo(vmPoint(p)) }
            lastPan = p
            dragging = true
            session.setButton(1, down: true)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            if session.absolutePointer { session.moveTo(vmPoint(p)) }
            else { move(by: CGPoint(x: p.x - lastPan.x, y: p.y - lastPan.y)) }
            lastPan = p
        default:
            if dragging { session.setButton(1, down: false) }
            dragging = false
        }
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let session else { return }
        if session.absolutePointer { session.moveTo(vmPoint(g.location(in: self))) }
        session.click(1)
    }

    @objc private func onRightTap(_ g: UITapGestureRecognizer) {
        guard let session else { return }
        if session.absolutePointer { session.moveTo(vmPoint(g.location(in: self))) }
        session.click(4)
    }

    @objc private func onScroll(_ g: UIPanGestureRecognizer) {
        let y = g.translation(in: self).y
        if g.state == .began { lastScroll = 0 }
        // Jedan "klik" točkića na svakih 24 tačke.
        while y - lastScroll > 24 { session?.scroll(up: true); lastScroll += 24 }
        while lastScroll - y > 24 { session?.scroll(up: false); lastScroll -= 24 }
    }

    // MARK: Ekranska tastatura (UIKeyInput)

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    func insertText(_ text: String) { session?.type(text) }
    func deleteBackward() { session?.tap(Keysym.backspace) }
    var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
    var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }
    var spellCheckingType: UITextSpellCheckingType { get { .no } set {} }
    var smartQuotesType: UITextSmartQuotesType { get { .no } set {} }
    var smartDashesType: UITextSmartDashesType { get { .no } set {} }
    var keyboardType: UIKeyboardType { get { .asciiCapable } set {} }

    override func resignFirstResponder() -> Bool {
        let r = super.resignFirstResponder()
        onKeyboardHidden?()
        return r
    }

    // MARK: Hardverska tastatura

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, down: true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, down: false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, down: false) { super.pressesCancelled(presses, with: event) }
    }

    private func handle(_ presses: Set<UIPress>, down: Bool) -> Bool {
        guard let session else { return false }
        var handled = false
        for press in presses {
            guard let key = press.key else { continue }
            if let sym = Keysym.forHID(key.keyCode) {
                session.key(sym, down: down)
                handled = true
            } else if let ch = key.charactersIgnoringModifiers.lowercased().first,
                      let k = Keysym.forCharacter(ch) {
                // Shift šalje sama tastatura kao poseban taster, pa ovde ide neshiftovan znak.
                session.key(k.keysym, down: down)
                handled = true
            }
        }
        return handled
    }
}

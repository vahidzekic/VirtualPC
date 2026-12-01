import SwiftUI
import UIKit

/// Grafički ekran VM-a sa trakom tastera iznad njega.
///
/// Dodir (direktno, kad gost ima USB tablet, npr. Windows XP): tap = klik tačno tu,
/// prevuci = kursor prati prst, zadrži pa prevuci = prevlačenje.
/// Dodir (touchpad, uvek za PS/2 miš u Win98): prevuci = pomeri kursor, tap = levi klik.
/// U oba načina: tap sa dva prsta = desni klik, dva prsta gore/dole = točkić,
/// štipanje = zum, dva prsta dok je zumirano = pomeranje slike.
struct VMDisplayView: View {
    @ObservedObject var session: VNCSession
    var onFullScreen: (() -> Void)?
    @State private var keyboardVisible = false
    @State private var zoomed = false

    var body: some View {
        VStack(spacing: 6) {
            KeyBar(session: session, keyboardVisible: $keyboardVisible, zoomed: $zoomed, onFullScreen: onFullScreen)
            ZStack {
                Color.black
                VNCSurface(session: session, keyboardVisible: $keyboardVisible, zoomed: $zoomed)
                    .accessibilityIdentifier("vmScreen")
                if !session.hasImage || session.status != .connected {
                    VStack(spacing: 8) {
                        if case .closed(let err) = session.status {
                            Image(systemName: "display.trianglebadge.exclamationmark").font(.largeTitle)
                            Text(err ?? String(localized: "Ekran je zatvoren"))
                        } else {
                            ProgressView().tint(.white)
                            Text("Čekam ekran VM-a…")
                        }
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding()
                    .allowsHitTesting(false)
                }
            }
            // Okvir ima tačan odnos stranica ekrana gosta: uspravno na Duo-u (≈360 pt širine) 4:3 slika
            // je visoka ≈270 pt, pa umesto crnih traka iznad i ispod slika stoji gore, a ispod je
            // slobodan prostor (uputstvo za dodir). Položeno je visina ta koja ograničava, kao i pre.
            .aspectRatio(aspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .layoutPriority(1)
            ViewThatFits(in: .vertical) {
                TouchHints(session: session, onFullScreen: onFullScreen)
                Color.clear.frame(height: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var aspect: CGFloat {
        let s = session.screenSize
        return s.width > 0 && s.height > 0 ? s.width / s.height : 4.0 / 3.0
    }
}

/// Prostor ispod slike kada je ekran telefona viši od ekrana VM-a (uspravno).
private struct TouchHints: View {
    @ObservedObject var session: VNCSession
    var onFullScreen: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(session.absolutePointer && session.touchMode == .direct
                  ? String(localized: "Dodirni gde želiš da klikneš") : String(localized: "Prevuci prstom da pomeriš kursor, dodirni za klik"),
                  systemImage: "hand.point.up.left")
            Label("Dva prsta: desni klik i točkić · Štipni za zum", systemImage: "hand.pinch")
            if let onFullScreen {
                Button(action: onFullScreen) {
                    Label("Ceo ekran (okreni telefon za veću sliku)", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)
                .padding(.top, 4)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }
}

/// Tasteri koji na iPhone tastaturi ne postoje ili su potrebni u Windows-u.
private struct KeyBar: View {
    @ObservedObject var session: VNCSession
    @Binding var keyboardVisible: Bool
    @Binding var zoomed: Bool
    var onFullScreen: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key(systemImage: keyboardVisible ? "keyboard.chevron.compact.down" : "keyboard",
                    label: String(localized: "Tastatura"), on: keyboardVisible) { keyboardVisible.toggle() }
                latch("Ctrl", Keysym.control)
                latch("Alt", Keysym.alt)
                latch("Shift", Keysym.shift)
                key("Esc") { session.tap(Keysym.escape) }
                key("Tab") { session.tap(Keysym.tab) }
                key(systemImage: "return", label: String(localized: "Enter")) { session.tap(Keysym.enter) }
                key(systemImage: "arrow.left", label: String(localized: "Levo")) { session.tap(Keysym.left) }
                key(systemImage: "arrow.up", label: String(localized: "Gore")) { session.tap(Keysym.up) }
                key(systemImage: "arrow.down", label: String(localized: "Dole")) { session.tap(Keysym.down) }
                key(systemImage: "arrow.right", label: String(localized: "Desno")) { session.tap(Keysym.right) }
                key("Start") { session.tap(Keysym.windows) }
                Menu("Windows") {
                    Button("Ctrl+Alt+Del") { session.combo([Keysym.control, Keysym.alt, Keysym.delete]) }
                    Button("Alt+Tab") { session.combo([Keysym.alt, Keysym.tab]) }
                    Button("Alt+F4") { session.combo([Keysym.alt, Keysym.f(4)]) }
                    Button("Ctrl+Esc (Start)") { session.combo([Keysym.control, Keysym.escape]) }
                    Button("Win+E (Explorer)") { session.combo([Keysym.windows, Keysym.letter("e")]) }
                    Button("Win+R (Run)") { session.combo([Keysym.windows, Keysym.letter("r")]) }
                    Button("Meni tastera (desni klik)") { session.tap(Keysym.menu) }
                    Button("Win (drži)") { session.toggleLatch(Keysym.windows) }
                }
                .buttonStyle(.bordered)
                Menu("F1–F12") {
                    ForEach(1...12, id: \.self) { n in Button("F\(n)") { session.tap(Keysym.f(n)) } }
                }
                .buttonStyle(.bordered)
                Menu("Još") {
                    Button("Home") { session.tap(Keysym.home) }
                    Button("End") { session.tap(Keysym.end) }
                    Button("Page Up") { session.tap(Keysym.pageUp) }
                    Button("Page Down") { session.tap(Keysym.pageDown) }
                    Button("Insert") { session.tap(Keysym.insert) }
                    Button("Delete") { session.tap(Keysym.delete) }
                    Button("Backspace") { session.tap(Keysym.backspace) }
                    Button("Print Screen") { session.tap(Keysym.printScreen) }
                    Button("Pause/Break") { session.tap(Keysym.pause) }
                }
                .buttonStyle(.bordered)
                key(systemImage: "cursorarrow.click.2", label: String(localized: "Desni klik")) { session.click(4) }
                if session.absolutePointer {
                    key(systemImage: session.touchMode == .direct ? "hand.point.up.left" : "rectangle.and.hand.point.up.left",
                        label: session.touchMode == .direct ? String(localized: "Dodir: direktno") : String(localized: "Dodir: touchpad")) {
                        session.touchMode = session.touchMode == .direct ? .trackpad : .direct
                    }
                }
                if zoomed {
                    key(systemImage: "arrow.down.right.and.arrow.up.left", label: String(localized: "Uklopi ekran")) { zoomed = false }
                }
                key(systemImage: session.soundEnabled ? "speaker.wave.2" : "speaker.slash",
                    label: String(localized: "Zvuk")) { session.soundEnabled.toggle() }
                if let onFullScreen {
                    key(systemImage: "arrow.up.left.and.arrow.down.right", label: String(localized: "Ceo ekran"), action: onFullScreen)
                }
            }
            .font(.footnote)
            .padding(.horizontal, 2)
        }
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.bordered)
    }

    @ViewBuilder
    private func key(systemImage: String, label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        let b = Button(action: action) { Image(systemName: systemImage) }.accessibilityLabel(label)
        if on { b.buttonStyle(.borderedProminent) } else { b.buttonStyle(.bordered) }
    }

    /// Modifikator koji ostaje pritisnut do sledećeg tastera ili klika (npr. Ctrl pa C).
    @ViewBuilder
    private func latch(_ title: String, _ keysym: UInt32) -> some View {
        let b = Button(title) { session.toggleLatch(keysym) }
            .accessibilityAddTraits(session.latched.contains(keysym) ? .isSelected : [])
        if session.latched.contains(keysym) { b.buttonStyle(.borderedProminent) } else { b.buttonStyle(.bordered) }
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
    @Binding var zoomed: Bool

    func makeUIView(context: Context) -> VNCSurfaceView {
        let v = VNCSurfaceView()
        v.onKeyboardHidden = { DispatchQueue.main.async { keyboardVisible = false } }
        v.onZoomedChange = { zoomed = $0 }
        v.attach(session)
        return v
    }

    func updateUIView(_ v: VNCSurfaceView, context: Context) {
        if v.session !== session { v.attach(session) }
        v.softKeyboard = keyboardVisible
        if keyboardVisible && !v.isFirstResponder { v.becomeFirstResponder() }
        if !zoomed && v.isZoomed { v.resetZoom() }
        v.setNeedsLayout()                  // nova rezolucija gosta menja pravougaonik slike
    }

    static func dismantleUIView(_ v: VNCSurfaceView, coordinator: ()) {
        v.session?.removeFrameObserver(v)
    }
}

final class VNCSurfaceView: UIView, UIKeyInput, UIGestureRecognizerDelegate {
    private(set) weak var session: VNCSession?
    var onKeyboardHidden: (() -> Void)?
    var onZoomedChange: ((Bool) -> Void)?
    /// Brzina kursora u touchpad modu: tačke ekrana telefona → pikseli ekrana VM-a.
    var trackpadSpeed: CGFloat = 1.6
    /// Ekranska tastatura. Bez nje površina i dalje prima hardversku tastaturu.
    var softKeyboard = false {
        didSet { if softKeyboard != oldValue && isFirstResponder { reloadInputViews() } }
    }

    private let imageLayer = CALayer()
    private var image: CGImage? {
        didSet {
            guard image !== oldValue else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            imageLayer.contents = image
            if let image, image.width != oldValue?.width || image.height != oldValue?.height {
                imageLayer.frame = screenRect
            }
            CATransaction.commit()
        }
    }

    private var lastPan = CGPoint.zero
    private var lastScroll: CGFloat = 0
    private var dragging = false
    private var pinching = false
    private var pressedKeys: [Int: UInt32] = [:]   // HID kod → poslat keysym (za tačno puštanje)

    // Zum: 1 = cela slika uklopljena; offset pomera zumiranu sliku od centra (u tačkama).
    private var zoom: CGFloat = 1
    private var offset = CGPoint.zero
    private static let maxZoom: CGFloat = 4
    var isZoomed: Bool { zoom > 1.01 }
    private var reportedZoomed = false

    /// Prazan "inputView" sakriva ekransku tastaturu dok je površina i dalje first responder.
    private lazy var noKeyboard = UIView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .linear
        imageLayer.minificationFilter = .trilinear
        layer.addSublayer(imageLayer)
        isMultipleTouchEnabled = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        let twoFinger = UIPanGestureRecognizer(target: self, action: #selector(onTwoFingerPan(_:)))
        twoFinger.minimumNumberOfTouches = 2
        twoFinger.maximumNumberOfTouches = 2
        twoFinger.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let rightTap = UITapGestureRecognizer(target: self, action: #selector(onRightTap(_:)))
        rightTap.numberOfTouchesRequired = 2
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 8
        pan.require(toFail: hold)
        [pan, twoFinger, pinch, tap, rightTap, hold].forEach(addGestureRecognizer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func attach(_ s: VNCSession) {
        session?.removeFrameObserver(self)
        session = s
        s.addFrameObserver(self) { [weak self] img in self?.image = img }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Hardverska tastatura radi odmah, bez otvaranja ekranske.
        if window != nil { DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        clampOffset()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.frame = screenRect
        CATransaction.commit()
    }

    // MARK: Geometrija

    /// Pravougaonik slike VM-a uklopljene u površinu (bez zuma).
    private var fitRect: CGRect {
        guard let size = session?.screenSize, size.width > 0, size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    /// Pravougaonik u kom se slika VM-a trenutno crta (sa zumom i pomerajem).
    private var screenRect: CGRect {
        let f = fitRect
        let w = f.width * zoom, h = f.height * zoom
        return CGRect(x: (bounds.width - w) / 2 + offset.x, y: (bounds.height - h) / 2 + offset.y,
                      width: w, height: h)
    }

    /// Zumirana slika ne sme da otkrije crnu ivicu tamo gde je veća od površine.
    private func clampOffset() {
        let f = fitRect
        let mx = max(0, (f.width * zoom - bounds.width) / 2)
        let my = max(0, (f.height * zoom - bounds.height) / 2)
        offset.x = min(max(offset.x, -mx), mx)
        offset.y = min(max(offset.y, -my), my)
    }

    private func applyGeometry() {
        clampOffset()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.frame = screenRect
        CATransaction.commit()
        // SwiftUI (dugme "Uklopi ekran") odmah saznaje za promenu, pa nikad ne vidi zastarelo stanje.
        if isZoomed != reportedZoomed {
            reportedZoomed = isZoomed
            onZoomedChange?(isZoomed)
        }
    }

    func resetZoom() {
        zoom = 1
        offset = .zero
        applyGeometry()
    }

    /// Tačka na ekranu telefona → piksel ekrana VM-a.
    private func vmPoint(_ p: CGPoint) -> CGPoint {
        guard let size = session?.screenSize else { return .zero }
        let r = screenRect
        return CGPoint(x: min(max(0, (p.x - r.minX) / r.width * size.width), size.width - 1),
                       y: min(max(0, (p.y - r.minY) / r.height * size.height), size.height - 1))
    }

    /// Pomeraj prsta u tačkama → pomeraj u pikselima VM-a. Brzina ne zavisi od zuma,
    /// pa se kursor kreće isto kao na uklopljenoj slici.
    private func move(by d: CGPoint) {
        guard let session else { return }
        let k = session.screenSize.width / max(fitRect.width, 1)
        session.moveBy(dx: d.x * k * trackpadSpeed, dy: d.y * k * trackpadSpeed)
    }

    // MARK: Dodir

    private func focus() {
        if !isFirstResponder { _ = becomeFirstResponder() }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let session else { return }
        let p = g.location(in: self)
        if session.directTouch {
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
            if session.directTouch { session.moveTo(vmPoint(p)) }
            lastPan = p
            dragging = true
            session.setButton(1, down: true)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            if session.directTouch { session.moveTo(vmPoint(p)) }
            else { move(by: CGPoint(x: p.x - lastPan.x, y: p.y - lastPan.y)) }
            lastPan = p
        default:
            if dragging { session.setButton(1, down: false) }
            dragging = false
        }
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let session else { return }
        focus()
        if session.directTouch { session.moveTo(vmPoint(g.location(in: self))) }
        session.click(1)
    }

    @objc private func onRightTap(_ g: UITapGestureRecognizer) {
        guard let session else { return }
        focus()
        if session.directTouch { session.moveTo(vmPoint(g.location(in: self))) }
        session.click(4)
    }

    /// Dva prsta: točkić miša, a dok je slika zumirana, pomeranje slike.
    @objc private func onTwoFingerPan(_ g: UIPanGestureRecognizer) {
        if isZoomed || pinching {
            let t = g.translation(in: self)
            offset.x += t.x
            offset.y += t.y
            g.setTranslation(.zero, in: self)
            applyGeometry()
            return
        }
        let y = g.translation(in: self).y
        if g.state == .began { lastScroll = 0 }
        // Jedan "klik" točkića na svakih 24 tačke.
        while y - lastScroll > 24 { session?.scroll(up: true); lastScroll += 24 }
        while lastScroll - y > 24 { session?.scroll(up: false); lastScroll -= 24 }
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began: pinching = true
        case .changed:
            let newZoom = min(max(zoom * g.scale, 1), Self.maxZoom)
            g.scale = 1
            guard newZoom != zoom else { return }
            // Tačka slike ispod prstiju ostaje ispod prstiju.
            let c = g.location(in: self)
            let r = screenRect
            let fx = (c.x - r.minX) / r.width, fy = (c.y - r.minY) / r.height
            let f = fitRect
            let w = f.width * newZoom, h = f.height * newZoom
            offset = CGPoint(x: c.x - fx * w - (bounds.width - w) / 2,
                             y: c.y - fy * h - (bounds.height - h) / 2)
            zoom = newZoom
            applyGeometry()
        default:
            pinching = false
            if zoom < 1.05 { resetZoom() }
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Štipanje i pomeranje sa dva prsta idu zajedno (zum + pomeranje u istom pokretu).
        (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer) ||
        (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }

    // MARK: Ekranska tastatura (UIKeyInput)

    override var canBecomeFirstResponder: Bool { true }
    override var inputView: UIView? { softKeyboard ? nil : noKeyboard }
    var hasText: Bool { true }
    func insertText(_ text: String) { session?.type(text) }
    func deleteBackward() { session?.tap(Keysym.backspace) }
    var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
    var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }
    var spellCheckingType: UITextSpellCheckingType { get { .no } set {} }
    var smartQuotesType: UITextSmartQuotesType { get { .no } set {} }
    var smartDashesType: UITextSmartDashesType { get { .no } set {} }
    var smartInsertDeleteType: UITextSmartInsertDeleteType { get { .no } set {} }
    var keyboardType: UIKeyboardType { get { .asciiCapable } set {} }

    override func becomeFirstResponder() -> Bool {
        let r = super.becomeFirstResponder()
        // Bez trake sa predlozima/prečicama iznad tastature: ne znači ništa za VM.
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        return r
    }

    override func resignFirstResponder() -> Bool {
        let r = super.resignFirstResponder()
        releaseHardwareKeys()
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
            let code = key.keyCode.rawValue
            if down {
                guard let sym = Keysym.forHID(key.keyCode) else { continue }
                pressedKeys[code] = sym
                session.key(sym, down: true)
                handled = true
            } else if let sym = pressedKeys.removeValue(forKey: code) {
                session.key(sym, down: false)
                handled = true
            }
        }
        return handled
    }

    /// Ako površina izgubi fokus dok je taster držan, gost ne sme da ostane sa "zaglavljenim" tasterom.
    private func releaseHardwareKeys() {
        pressedKeys.values.forEach { session?.key($0, down: false) }
        pressedKeys = [:]
    }
}

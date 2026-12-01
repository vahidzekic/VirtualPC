import UIKit

/// Region izvršne memorije koji je odobrio debugger, plus RW alias za upis (W^X).
struct JITRegion {
    let rx: UnsafeMutableRawPointer
    let rw: UnsafeMutableRawPointer
    let size: Int
}

/// Uključuje JIT preko StikDebug-a (iOS 27, TXM). Redosled po docs/JIT-iPhone-Duo.md:
/// čekaj CS_DEBUGGED → jednom pripremi ceo TCG buffer → proveri → RW alias → detach → spremno.
@MainActor
final class JITManager: ObservableObject {
    enum State: Equatable {
        case off, waitingForDebugger, preparing, ready(sizeMB: Int), failed(String)
        var label: String {
            switch self {
            case .off: String(localized: "JIT nije uključen (sporo)")
            case .waitingForDebugger: String(localized: "Čekam StikDebug…")
            case .preparing: String(localized: "Pripremam JIT memoriju…")
            case .ready(let mb): String(localized: "JIT spreman (\(mb) MB)")
            case .failed(let m): String(localized: "JIT greška: \(m)")
            }
        }
    }

    @Published private(set) var state: State = .off
    private(set) var region: JITRegion?

    /// Region se posle detach-a ne može povećati, pa ga dimenzionišemo unapred (Husk: 256 MiB).
    nonisolated static let regionSize = 256 * 1024 * 1024
    nonisolated static let bundleID = "com.vahidzekic.virtualpc.app"

    var isReady: Bool { if case .ready = state { return true } else { return false } }

    #if !NO_JIT
    var stikDebugURL: URL {
        var c = URLComponents()
        c.scheme = "stikdebug"
        c.host = "enable-jit"
        c.queryItems = [
            URLQueryItem(name: "bundle-id", value: Self.bundleID),
            URLQueryItem(name: "pid", value: String(getpid())),
            URLQueryItem(name: "script-name", value: "universal.js"),
        ]
        return c.url!
    }

    var stikDebugInstalled: Bool { UIApplication.shared.canOpenURL(stikDebugURL) }
    #endif

    /// Tap na "Uključi JIT": otvori StikDebug, pa čekaj da se zakači.
    func enable() {
        guard !isReady else { return }
        #if NO_JIT
        state = .failed(String(localized: "JIT nije dostupan u App Store verziji"))
        #elseif targetEnvironment(simulator)
        state = .failed(String(localized: "JIT ne radi u simulatoru"))
        #else
        if JITStatus.isAvailable { Task { await prepare() }; return }
        guard stikDebugInstalled else {
            state = .failed(String(localized: "StikDebug nije instaliran"))
            return
        }
        state = .waitingForDebugger
        UIApplication.shared.open(stikDebugURL)
        Task { await waitForDebuggerThenPrepare() }
        #endif
    }

    private func waitForDebuggerThenPrepare() async {
        for _ in 0..<240 {                       // do 2 minuta
            if JITStatus.isAvailable { await prepare(); return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        state = .failed(String(localized: "StikDebug se nije zakačio"))
    }

    private func prepare() async {
        // Nikad brk pre CS_DEBUGGED: neservisiran brk = SIGTRAP.
        guard JITStatus.isAvailable else { state = .failed(String(localized: "debugger nije zakačen")); return }
        state = .preparing
        let size = Self.regionSize
        let result: Result<JITRegion, JITError> = await Task.detached(priority: .userInitiated) {
            #if arch(arm64) && !targetEnvironment(simulator) && !NO_JIT
            var rx: UnsafeMutableRawPointer?
            for _ in 0..<3 {
                let p = JIT26PrepareRegion(nil, size)
                if JITRegionLooksValid(p, size) != 0 { rx = p; break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard let rx else { return .failure(.badRegion) }
            var rw: UnsafeMutableRawPointer?
            let kr = JITMakeRWAlias(rx, size, &rw)
            guard kr == 0, let rw else { return .failure(.remap(kr)) }
            JIT26Detach()
            return .success(JITRegion(rx: rx, rw: rw, size: size))
            #else
            return .failure(.unsupported)
            #endif
        }.value

        switch result {
        case .success(let r):
            region = r
            state = .ready(sizeMB: r.size / 1_048_576)
        case .failure(let e):
            state = .failed(e.message)
        }
    }

    enum JITError: Error {
        case badRegion, remap(Int32), unsupported
        var message: String {
            switch self {
            case .badRegion: String(localized: "debugger nije dao ispravan region")
            case .remap(let kr): String(localized: "vm_remap nije uspeo (\(kr))")
            case .unsupported: String(localized: "nije podržano na ovom uređaju")
            }
        }
    }
}

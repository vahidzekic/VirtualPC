// Keeps the app (and thus QEMU and the SSH forward) running while the VM is
// up and the screen is locked / app is backgrounded. UTM does the same with
// an active AVAudioSession + UIBackgroundModes "audio". Without this iOS
// suspends the process ~seconds after backgrounding and the guest freezes.
// App Store review will reject this; fine for sideloaded builds.
import AVFoundation
import UIKit

@MainActor
final class KeepAlive {
    static let shared = KeepAlive()
    private var player: AVAudioPlayer?

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true   // foreground: no auto-lock
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
        // 1 s of silence, looped forever (a WAV header + zeros).
        player = try? AVAudioPlayer(data: Self.silentWAV(seconds: 1))
        player?.numberOfLoops = -1
        player?.volume = 0
        player?.play()
    }

    func end() {
        player?.stop(); player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private static func silentWAV(seconds: Int, rate: Int = 8000) -> Data {
        let samples = rate * seconds
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + samples); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(rate); u32(rate); u16(1); u16(8)
        d.append(contentsOf: Array("data".utf8)); u32(samples)
        d.append(Data(repeating: 0x80, count: samples))   // 8-bit PCM silence
        return d
    }
}

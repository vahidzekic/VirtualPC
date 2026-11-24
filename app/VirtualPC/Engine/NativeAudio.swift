import AVFoundation

/// Audio sesija za nativni QEMU zvuk (audiodev "coreaudio" = RemoteIO u našem iOS build-u).
/// RemoteIO svira samo dok je sesija aktivna, a posle prekida (poziv, Siri, alarm) iOS ga zaustavi
/// i ne pokreće ponovo, pa ga ovde vraćamo kroz qemu_ios_audio_resume.
@MainActor
final class NativeAudio {
    static let shared = NativeAudio()
    private var users = 0
    private var observer: NSObjectProtocol?

    /// Pre qemu_init: RemoteIO se pravi tokom pokretanja QEMU-a.
    func begin() {
        users += 1
        activate()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            MainActor.assumeIsolated {
                NativeAudio.shared.activate()
                QEMURunner.resumeNativeAudio()
            }
        }
    }

    func end() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        // Sesiju gasi BackgroundKeeper ako je drži; inače je ostavljamo, iOS je sam pusti kad ništa ne svira.
    }

    private func activate() {
        let session = AVAudioSession.sharedInstance()
        // Isto kao BackgroundKeeper i VNCAudioPlayer: .playback (čuje se i na nečujnom režimu),
        // .mixWithOthers da se VM ne bije sa muzikom na telefonu.
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}

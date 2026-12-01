import AVFoundation

/// iOS zaustavlja aplikaciju čim ode u pozadinu. Dok VM radi, puštamo tišinu preko audio sesije
/// (isto radi UTM opcija "Run in background"), pa VM i SSH ostaju živi kad zaključaš telefon.
/// Samo sideload (Debug/JIT) verzija; App Store verzija ovo isključuje (vidi isSupported).
@MainActor
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()
    private var engine: AVAudioEngine?
    private var users = 0

    /// App Store/TestFlight (NO_JIT): bez tihog zvuka u pozadini, jer App Review (2.5.4) dozvoljava
    /// audio u pozadini samo za zvuk koji se stvarno čuje. VM se pauzira kad aplikacija ode u pozadinu.
    static var isSupported: Bool {
        #if NO_JIT
        return false
        #else
        return true
        #endif
    }

    func acquire() {
        guard Self.isSupported else { return }
        users += 1
        guard engine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let e = AVAudioEngine()
            let player = AVAudioPlayerNode()
            let format = e.mainMixerNode.outputFormat(forBus: 0)
            e.attach(player)
            e.connect(player, to: e.mainMixerNode, format: format)
            e.mainMixerNode.outputVolume = 0
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate))!
            buffer.frameLength = buffer.frameCapacity      // tišina (nule)
            try e.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            engine = e
        } catch {
            engine = nil
        }
    }

    func release() {
        guard Self.isSupported else { return }
        users = max(0, users - 1)
        guard users == 0, let e = engine else { return }
        e.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

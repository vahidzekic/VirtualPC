import AVFoundation

/// iOS zaustavlja aplikaciju čim ode u pozadinu. Dok VM radi, puštamo tišinu preko audio sesije
/// (isto radi UTM opcija "Run in background"), pa VM i SSH ostaju živi kad zaključaš telefon.
/// Ovo je za sideload verziju; za App Store verziju ovo verovatno mora da se ukloni.
@MainActor
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()
    private var engine: AVAudioEngine?
    private var users = 0

    func acquire() {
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
        users = max(0, users - 1)
        guard users == 0, let e = engine else { return }
        e.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

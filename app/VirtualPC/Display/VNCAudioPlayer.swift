import AVFoundation

/// Pušta zvuk gosta (npr. Sound Blaster 16 u Win98) koji QEMU šalje kroz VNC audio proširenje.
/// Format je 16-bit signed interleaved stereo (vidi VNCClient.audioSampleRate/audioChannels).
final class VNCAudioPlayer {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(VNCClient.audioSampleRate),
                                       channels: AVAudioChannelCount(VNCClient.audioChannels))!
    private let queue = DispatchQueue(label: "VNCAudio")
    private var running = false
    private var pending = 0                     // baferi zakazani a još nepušteni

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func start() {
        queue.async { [self] in
            guard !running else { return }
            do {
                // .mixWithOthers da se ne bije sa BackgroundKeeper-om i muzikom na telefonu.
                try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
                try AVAudioSession.sharedInstance().setActive(true)
                try engine.start()
                player.play()
                running = true
            } catch {
                running = false
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard running else { return }
            player.stop()
            engine.stop()
            running = false
            pending = 0
        }
    }

    /// PCM blok iz QEMU-a: S16 LE interleaved → Float32 po kanalima.
    func enqueue(_ data: Data) {
        queue.async { [self] in
            if !running { return }
            // Ako kasnimo (npr. VM je bio zaustavljen u pozadini), bolje je preskočiti nego da zvuk kasni.
            guard pending < 16 else { return }
            let channels = VNCClient.audioChannels
            let frames = data.count / (2 * channels)
            guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                  let out = buf.floatChannelData else { return }
            buf.frameLength = AVAudioFrameCount(frames)
            data.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                for f in 0..<frames {
                    for c in 0..<channels {
                        out[c][f] = Float(Int16(littleEndian: samples[f * channels + c])) / 32768
                    }
                }
            }
            pending += 1
            player.scheduleBuffer(buf) { [weak self] in
                self?.queue.async { self?.pending -= 1 }
            }
        }
    }
}

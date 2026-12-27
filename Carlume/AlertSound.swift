import AVFoundation

/// A short alarm tone for alerts, played by Carlume itself. iPhone notification sounds are
/// muted by the ring switch, so this makes sure a warning is heard: on screen, in the
/// background and with the phone on silent. It plays at the media volume, through CarPlay
/// or Bluetooth when connected, and only lowers music for a moment.
final class AlertSound: NSObject, AVAudioPlayerDelegate {
    static let shared = AlertSound()
    private var player: AVAudioPlayer?
    /// The audio session can take a while to switch on, so it's never touched on the main
    /// thread (Xcode warns that would freeze the screen).
    private let queue = DispatchQueue(label: "carlume.alert-sound", qos: .userInitiated)
    private var categorySet = false

    private lazy var gentle = Self.wav(beeps: 1, freq: 660)
    private lazy var warning = Self.wav(beeps: 2, freq: 880)
    private lazy var urgent = Self.wav(beeps: 4, freq: 1046)

    var enabled: Bool {
        UserDefaults.standard.bool(forKey: AppSettings.alertNotifications) && UserDefaults.standard.bool(forKey: AppSettings.alertSound)
    }

    func play(_ level: AlertLevel) {
        guard enabled else { return }
        let data: Data
        switch level {
        case .info: data = gentle
        case .warning: data = warning
        case .danger: data = urgent
        }
        queue.async { [self] in
            let session = AVAudioSession.sharedInstance()
            do {
                if !categorySet {
                    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
                    categorySet = true
                }
                try session.setActive(true)
                let p = try AVAudioPlayer(data: data)
                p.delegate = self
                p.volume = 1
                player = p
                p.play()
            } catch {
                player = nil
            }
        }
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        queue.async { [self] in
            guard p === player else { return }
            player = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// A tone made in code (16-bit mono WAV), so the app needs no sound file.
    private static func wav(beeps: Int, freq: Double) -> Data {
        let rate = 44_100.0
        var samples: [Int16] = []
        for _ in 0..<beeps {
            let n = Int(rate * 0.18)
            for i in 0..<n {
                let fade = min(1.0, Double(i) / 400, Double(n - i) / 400)
                let v = sin(2 * Double.pi * freq * Double(i) / rate) * 0.8 * fade
                samples.append(Int16(v * Double(Int16.max)))
            }
            samples.append(contentsOf: repeatElement(Int16(0), count: Int(rate * 0.12)))
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in samples { withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }
}

import AppKit

/// Lightweight sound player backed by AppKit `NSSound`.
/// Resolution order per effect:
/// 1. Local app bundle `Resources/sounds/<name>.wav` (if user bundled custom/Coucou sounds locally)
/// 2. Runtime Coucou sound pack at `/Applications/Coucou.app/Contents/Resources/sounds/<name>.wav`
/// 3. Built-in procedural soft PCM chime fallback (ensures open-source builds work out of the box with zero third-party assets!)
final class SoundManager {
    enum Effect: String, CaseIterable {
        case open
        case close
        case think
        case work
        case finish
        case error
        case love

        var defaultVolume: Float {
            switch self {
            case .open:   return 0.55
            case .close:  return 0.45
            case .think:  return 0.50
            case .work:   return 0.45
            case .finish: return 0.60
            case .error:  return 0.60
            case .love:   return 0.65
            }
        }

        var cooldown: TimeInterval {
            switch self {
            case .open, .close: return 0.12
            case .think:        return 0.45
            case .work:         return 0.60
            case .finish:       return 0.40
            case .error:        return 0.40
            case .love:         return 0.25
            }
        }
    }

    private static let enabledKey = "NotchCatSoundEnabled"
    private static let coucouFallbackDir = URL(fileURLWithPath: "/Applications/Coucou.app/Contents/Resources/sounds", isDirectory: true)

    private var cachedData: [Effect: Data] = [:]
    private var activeSounds: [NSSound] = []
    private var lastPlayedAt: [Effect: TimeInterval] = [:]

    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
        }
    }

    init() {
        preloadAll()
    }

    private func preloadAll() {
        for effect in Effect.allCases {
            if let url = Bundle.main.url(forResource: effect.rawValue, withExtension: "wav", subdirectory: "sounds"),
               let data = try? Data(contentsOf: url) {
                cachedData[effect] = data
                continue
            }
            let coucouURL = Self.coucouFallbackDir.appendingPathComponent("\(effect.rawValue).wav")
            if let data = try? Data(contentsOf: coucouURL) {
                cachedData[effect] = data
                continue
            }
            cachedData[effect] = Self.synthesizeFallbackWav(for: effect)
        }
    }

    func play(_ effect: Effect) {
        guard isEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let prev = lastPlayedAt[effect], (now - prev) < effect.cooldown {
            return
        }
        guard let data = cachedData[effect], let sound = NSSound(data: data) else { return }
        lastPlayedAt[effect] = now

        activeSounds.removeAll { !$0.isPlaying }
        sound.volume = effect.defaultVolume
        activeSounds.append(sound)
        sound.play()
    }

    /// Generates tiny, soft in-memory 16-bit PCM WAV chimes for open-source users without Coucou installed.
    private static func synthesizeFallbackWav(for effect: Effect) -> Data {
        let notes: [(freq: Double, start: Double, dur: Double, amp: Double)]
        switch effect {
        case .open:   notes = [(523.25, 0.00, 0.08, 0.25), (659.25, 0.05, 0.11, 0.22)]
        case .close:  notes = [(587.33, 0.00, 0.07, 0.22), (440.00, 0.04, 0.10, 0.20)]
        case .think:  notes = [(493.88, 0.00, 0.09, 0.22), (622.25, 0.08, 0.12, 0.20)]
        case .work:   notes = [(587.33, 0.00, 0.07, 0.20), (783.99, 0.06, 0.09, 0.18)]
        case .finish: notes = [(523.25, 0.00, 0.10, 0.22), (659.25, 0.08, 0.10, 0.22), (783.99, 0.16, 0.18, 0.25)]
        case .error:  notes = [(349.23, 0.00, 0.11, 0.26), (277.18, 0.10, 0.18, 0.24)]
        case .love:   notes = [(659.25, 0.00, 0.09, 0.24), (880.00, 0.07, 0.15, 0.24)]
        }

        let sampleRate = 24000
        let totalDur = (notes.map { $0.start + $0.dur }.max() ?? 0.2) + 0.02
        let sampleCount = Int(Double(sampleRate) * totalDur)
        var pcm = [Int16](repeating: 0, count: sampleCount)

        for i in 0..<sampleCount {
            let t = Double(i) / Double(sampleRate)
            var sum = 0.0
            for n in notes where t >= n.start && t < n.start + n.dur {
                let lt = t - n.start
                let env = sin(min(1.0, lt / 0.012) * .pi * 0.5) * exp(-lt * 14.0)
                sum += sin(2.0 * .pi * n.freq * lt) * n.amp * env
            }
            let clamped = max(-1.0, min(1.0, sum))
            pcm[i] = Int16(clamped * Double(Int16.max))
        }

        let dataSize = UInt32(sampleCount * 2)
        let chunkSize = 36 + dataSize
        var wav = Data()
        wav.append(contentsOf: "RIFF".utf8)
        wav.append(contentsOf: withUnsafeBytes(of: chunkSize.littleEndian) { Array($0) })
        wav.append(contentsOf: "WAVEfmt ".utf8)
        wav.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        wav.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        wav.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        wav.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })
        wav.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate * 2).littleEndian) { Array($0) })
        wav.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian) { Array($0) })
        wav.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian) { Array($0) })
        wav.append(contentsOf: "data".utf8)
        wav.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })
        pcm.withUnsafeBytes { wav.append(contentsOf: $0) }
        return wav
    }
}

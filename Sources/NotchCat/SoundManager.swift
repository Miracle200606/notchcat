import AppKit

/// Lightweight sound player backed by AppKit `NSSound`.
/// Loads the original NotchCat WAV pack from `Resources/sounds/` (MIT License),
/// with an in-memory PCM fallback if sound assets are ever missing.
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
    private static let volumeKey = "NotchCatSoundVolume"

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

    /// User-configurable master volume in [0.0, 1.0], persisted across launches (default 0.70).
    var volume: Float {
        get {
            if UserDefaults.standard.object(forKey: Self.volumeKey) == nil {
                return 0.70
            }
            return max(0.0, min(1.0, UserDefaults.standard.float(forKey: Self.volumeKey)))
        }
        set {
            let clamped = max(0.0, min(1.0, newValue))
            UserDefaults.standard.set(clamped, forKey: Self.volumeKey)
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
            cachedData[effect] = Self.synthesizeFallbackWav(for: effect)
        }
    }

    func play(_ effect: Effect, volumeScale: Float = 1.0, ignoreCooldown: Bool = false) {
        guard isEnabled, volume > 0.005 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !ignoreCooldown, let prev = lastPlayedAt[effect], (now - prev) < effect.cooldown {
            return
        }
        guard let data = cachedData[effect], let sound = NSSound(data: data) else { return }
        lastPlayedAt[effect] = now

        activeSounds.removeAll { !$0.isPlaying }
        sound.volume = max(0.0, min(1.0, effect.defaultVolume * volume * volumeScale))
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

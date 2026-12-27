import AVFoundation
import AppKit
import CoreAudio

/// Low-latency sound player backed by pre-prepared `AVAudioPlayer` instances.
/// - Preloads and calls `prepareToPlay()` on startup so CoreAudio never clips the attack.
/// - Reuses a bounded per-effect pool (re-prepared after finishing via delegate) to avoid
///   per-play WAV decoding overhead and leaked audio buffers.
/// - Safe against `NaN` defaults, corrupt WAV assets, and mute/volume changes mid-playback.
/// - Automatically runs a whisper-inaudible (~ -96 dBFS) keep-alive stream ONLY while the
///   default output device is an external USB/Bluetooth DAC (e.g. EPZ TP35 Pro), preventing
///   hardware auto-mute relays from swallowing the first note. Stops immediately on built-in
///   speakers, mute, or display sleep.
final class SoundManager: NSObject, AVAudioPlayerDelegate {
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
            case .open:   return 0.60
            case .close:  return 0.50
            case .think:  return 0.52
            case .work:   return 0.48
            case .finish: return 0.72
            case .error:  return 0.65
            case .love:   return 0.68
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
    private static let maxConcurrentPlayers = 6

    private var cachedData: [Effect: Data] = [:]
    private var standbyPlayers: [Effect: [AVAudioPlayer]] = [:]
    private var activePlayers: [(player: AVAudioPlayer, effect: Effect, volumeScale: Float)] = []
    private var lastPlayedAt: [Effect: TimeInterval] = [:]

    // Smart external USB/Bluetooth DAC keep-alive state
    private var screenAsleep = false
    private var defaultOutputIsExternal = false
    private var keepAliveEngine: AVAudioEngine?
    private var keepAliveSource: AVAudioSourceNode?
    private var configChangeObserver: NSObjectProtocol?
    private var routeListenerBlock: AudioObjectPropertyListenerBlock?
    private let routeListenerAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if !newValue {
                stopAllActive()
            }
            updateKeepAliveState()
        }
    }

    /// User-configurable master volume in [0.0, 1.0], persisted across launches (default 0.70).
    var volume: Float {
        get {
            if UserDefaults.standard.object(forKey: Self.volumeKey) == nil {
                return 0.70
            }
            let raw = UserDefaults.standard.float(forKey: Self.volumeKey)
            guard raw.isFinite else { return 0.70 }
            return max(0.0, min(1.0, raw))
        }
        set {
            let safe = newValue.isFinite ? newValue : 0.70
            let clamped = max(0.0, min(1.0, safe))
            UserDefaults.standard.set(clamped, forKey: Self.volumeKey)
            if clamped <= 0.005 {
                stopAllActive()
            } else {
                for entry in activePlayers {
                    entry.player.volume = effectiveGain(for: entry.effect, master: clamped, scale: entry.volumeScale)
                }
            }
            updateKeepAliveState()
        }
    }

    override init() {
        super.init()
        preloadAll()
        defaultOutputIsExternal = Self.isDefaultOutputExternalDAC()
        installAudioRouteListeners()
        updateKeepAliveState()
    }

    deinit {
        shutdown()
    }

    func setScreenAsleep(_ asleep: Bool) {
        screenAsleep = asleep
        updateKeepAliveState()
    }

    func shutdown() {
        stopKeepAlive()
        stopAllActive()
        if let block = routeListenerBlock {
            var addr = routeListenerAddress
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                DispatchQueue.main,
                block
            )
            routeListenerBlock = nil
        }
        if let obs = configChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            configChangeObserver = nil
        }
    }

    private func installAudioRouteListeners() {
        var addr = routeListenerAddress
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let nowExternal = Self.isDefaultOutputExternalDAC()
                let changed = (nowExternal != self.defaultOutputIsExternal)
                self.defaultOutputIsExternal = nowExternal
                if changed || nowExternal {
                    // Restart cleanly on route switch so engine binds to the new output device.
                    self.stopKeepAlive()
                    self.updateKeepAliveState()
                }
            }
        }
        routeListenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            block
        )

        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.defaultOutputIsExternal = Self.isDefaultOutputExternalDAC()
            self.stopKeepAlive()
            self.updateKeepAliveState()
        }
    }

    static func isDefaultOutputExternalDAC() -> Bool {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &devAddr, 0, nil, &size, &deviceID) == noErr,
              deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return false
        }

        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &tAddr, 0, nil, &tSize, &transport) == noErr else {
            return false
        }
        return transport == kAudioDeviceTransportTypeUSB
            || transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private func updateKeepAliveState() {
        let shouldRun = isEnabled && volume > 0.005 && !screenAsleep && defaultOutputIsExternal
        if shouldRun {
            startKeepAliveIfNeeded()
        } else {
            stopKeepAlive()
        }
    }

    private func startKeepAliveIfNeeded() {
        guard keepAliveEngine == nil else { return }
        let engine = AVAudioEngine()
        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        guard outputFormat.sampleRate > 0, outputFormat.channelCount > 0 else { return }
        let sampleRate = outputFormat.sampleRate
        let channels = outputFormat.channelCount
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels) else { return }

        // Fast allocation-free LCG producing ultra-quiet ~ -96 dBFS non-zero dither
        // so Cirrus Logic / USB DAC auto-mute relays stay awake without any audible hum.
        var lcgState: UInt64 = 0x9E37_79B9_7F4A_7C15
        let amp: Float = 1.6e-5 // ~ -96 dBFS

        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            for i in 0..<frames {
                lcgState = lcgState &* 6364136223846793005 &+ 1442695040888963407
                let signed = Float(Int32(truncatingIfNeeded: lcgState >> 33)) / Float(Int32.max)
                let sample = signed * amp
                for buf in abl {
                    guard let ptr = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    ptr[i] = sample
                }
            }
            return noErr
        }

        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 1.0
        engine.prepare()
        do {
            try engine.start()
            self.keepAliveSource = source
            self.keepAliveEngine = engine
        } catch {
            engine.stop()
        }
    }

    private func stopKeepAlive() {
        if let engine = keepAliveEngine {
            engine.stop()
            if let source = keepAliveSource {
                engine.detach(source)
            }
        }
        keepAliveSource = nil
        keepAliveEngine = nil
    }

    private func preloadAll() {
        for effect in Effect.allCases {
            var loaded: Data?
            if let url = Bundle.main.url(forResource: effect.rawValue, withExtension: "wav", subdirectory: "sounds"),
               let data = try? Data(contentsOf: url),
               let testPlayer = try? AVAudioPlayer(data: data) {
                loaded = data
                testPlayer.delegate = self
                testPlayer.prepareToPlay()
                standbyPlayers[effect] = [testPlayer]
            }
            if let loaded {
                cachedData[effect] = loaded
            } else {
                let fallback = Self.synthesizeFallbackWav(for: effect)
                cachedData[effect] = fallback
                if let player = try? AVAudioPlayer(data: fallback) {
                    player.delegate = self
                    player.prepareToPlay()
                    standbyPlayers[effect] = [player]
                }
            }
        }
    }

    func play(_ effect: Effect, volumeScale: Float = 1.0, ignoreCooldown: Bool = false) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.play(effect, volumeScale: volumeScale, ignoreCooldown: ignoreCooldown)
            }
            return
        }
        guard isEnabled, volume > 0.005 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !ignoreCooldown, let prev = lastPlayedAt[effect], (now - prev) < effect.cooldown {
            return
        }
        guard let player = dequeuePreparedPlayer(for: effect) else { return }
        lastPlayedAt[effect] = now

        // Enforce concurrency cap by recycling oldest active player if needed.
        while activePlayers.count >= Self.maxConcurrentPlayers {
            let oldest = activePlayers.removeFirst()
            oldest.player.stop()
            recycle(oldest.player, for: oldest.effect)
        }

        player.currentTime = 0
        player.volume = effectiveGain(for: effect, master: volume, scale: volumeScale)
        activePlayers.append((player: player, effect: effect, volumeScale: volumeScale))
        player.play()
    }

    private func effectiveGain(for effect: Effect, master: Float, scale: Float) -> Float {
        let safeScale = scale.isFinite ? max(0.0, scale) : 1.0
        return max(0.0, min(1.0, effect.defaultVolume * master * safeScale))
    }

    private func dequeuePreparedPlayer(for effect: Effect) -> AVAudioPlayer? {
        if var pool = standbyPlayers[effect], let ready = pool.popLast() {
            standbyPlayers[effect] = pool
            return ready
        }
        guard let data = cachedData[effect], let player = try? AVAudioPlayer(data: data) else {
            return nil
        }
        player.delegate = self
        player.prepareToPlay()
        return player
    }

    private func recycle(_ player: AVAudioPlayer, for effect: Effect) {
        var pool = standbyPlayers[effect] ?? []
        if pool.count < 2 {
            player.currentTime = 0
            player.prepareToPlay()
            pool.append(player)
            standbyPlayers[effect] = pool
        }
    }

    private func stopAllActive() {
        let running = activePlayers
        activePlayers.removeAll()
        for entry in running {
            entry.player.stop()
            recycle(entry.player, for: entry.effect)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if let idx = activePlayers.firstIndex(where: { $0.player === player }) {
            let finished = activePlayers.remove(at: idx)
            recycle(finished.player, for: finished.effect)
        }
    }

    /// Generates tiny, soft in-memory 16-bit PCM WAV chimes with 40ms lead-in pad as fallback.
    private static func synthesizeFallbackWav(for effect: Effect) -> Data {
        let notes: [(freq: Double, start: Double, dur: Double, amp: Double)]
        switch effect {
        case .open:   notes = [(523.25, 0.04, 0.08, 0.25), (659.25, 0.09, 0.11, 0.22)]
        case .close:  notes = [(587.33, 0.04, 0.07, 0.22), (440.00, 0.08, 0.10, 0.20)]
        case .think:  notes = [(493.88, 0.04, 0.09, 0.22), (622.25, 0.12, 0.12, 0.20)]
        case .work:   notes = [(587.33, 0.04, 0.07, 0.20), (783.99, 0.10, 0.09, 0.18)]
        case .finish: notes = [(523.25, 0.04, 0.10, 0.22), (659.25, 0.12, 0.10, 0.22), (783.99, 0.20, 0.18, 0.25)]
        case .error:  notes = [(349.23, 0.04, 0.11, 0.26), (277.18, 0.14, 0.18, 0.24)]
        case .love:   notes = [(659.25, 0.04, 0.09, 0.24), (880.00, 0.11, 0.15, 0.24)]
        }

        let sampleRate = 24000
        let totalDur = (notes.map { $0.start + $0.dur }.max() ?? 0.24) + 0.02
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

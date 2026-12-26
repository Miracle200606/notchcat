import AppKit

struct MusicTrackInfo: Equatable {
    var isRunning: Bool = false
    var isPlaying: Bool = false
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var artwork: NSImage?

    static func == (lhs: MusicTrackInfo, rhs: MusicTrackInfo) -> Bool {
        lhs.isRunning == rhs.isRunning
            && lhs.isPlaying == rhs.isPlaying
            && lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && lhs.album == rhs.album
            && (lhs.artwork === rhs.artwork)
    }

    var trackKey: String {
        "\(title)|\(artist)|\(album)"
    }
}

/// Lightweight, event-driven Apple Music integration.
/// - Zero polling: receives instant track/state updates via `com.apple.Music.playerInfo`.
/// - Never launches Apple Music automatically on startup.
/// - Executes playback commands (`playpause`, `next track`, `previous track`) and artwork lookup
///   on a serial background queue so UI animations stay locked at 120 Hz.
final class AppleMusicController {
    private static let musicBundleID = "com.apple.Music"
    private static let playerInfoNotification = Notification.Name("com.apple.Music.playerInfo")

    var onChange: ((MusicTrackInfo) -> Void)?
    private(set) var info = MusicTrackInfo()

    private let scriptQueue = DispatchQueue(label: "local.notchcat.music", qos: .utility)
    private var distributedObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var lastArtworkKey: String = ""

    init() {
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.playerInfoNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handlePlayerInfoNotification(note)
        }

        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.musicBundleID else {
                return
            }
            self?.handleMusicTerminated()
        }

        // Only query initial state if Apple Music is already running (never auto-launch it!)
        if isMusicRunning() {
            refreshStateFromRunningApp()
        }
    }

    func shutdown() {
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
            self.distributedObserver = nil
        }
        if let terminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminateObserver)
            self.terminateObserver = nil
        }
    }

    func togglePlayPause() {
        if !isMusicRunning() {
            openMusicApp(andPlay: true)
            return
        }
        runMusicScript("tell application \"Music\" to playpause") { [weak self] in
            self?.refreshStateFromRunningApp()
        }
    }

    func nextTrack() {
        guard isMusicRunning() else { return }
        runMusicScript("tell application \"Music\" to next track") { [weak self] in
            self?.refreshStateFromRunningApp()
        }
    }

    func previousTrack() {
        guard isMusicRunning() else { return }
        runMusicScript("tell application \"Music\" to previous track") { [weak self] in
            self?.refreshStateFromRunningApp()
        }
    }

    func openMusicApp(andPlay: Bool = false) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.musicBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = !andPlay
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, _ in
            guard andPlay else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self?.runMusicScript("tell application \"Music\" to play") {
                    self?.refreshStateFromRunningApp()
                }
            }
        }
    }

    private func isMusicRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.musicBundleID).isEmpty
    }

    private func handlePlayerInfoNotification(_ note: Notification) {
        guard let userInfo = note.userInfo else { return }
        let stateStr = (userInfo["Player State"] as? String) ?? ""
        let title = (userInfo["Name"] as? String) ?? ""
        let artist = (userInfo["Artist"] as? String) ?? ""
        let album = (userInfo["Album"] as? String) ?? ""

        if stateStr == "Stopped" {
            var next = info
            next.isRunning = isMusicRunning()
            next.isPlaying = false
            if title.isEmpty {
                next.title = ""
                next.artist = ""
                next.album = ""
                next.artwork = nil
                lastArtworkKey = ""
            }
            updateInfo(next)
            return
        }

        var next = info
        next.isRunning = true
        next.isPlaying = (stateStr == "Playing")
        next.title = title
        next.artist = artist
        next.album = album

        let key = next.trackKey
        if key != lastArtworkKey {
            next.artwork = nil
        }
        updateInfo(next)

        if !title.isEmpty && key != lastArtworkKey {
            fetchArtworkAsync(forKey: key)
        }
    }

    private func handleMusicTerminated() {
        lastArtworkKey = ""
        updateInfo(MusicTrackInfo())
    }

    private func refreshStateFromRunningApp() {
        scriptQueue.async { [weak self] in
            guard let self else { return }
            let source = """
            tell application "Music"
                if it is running then
                    set st to player state as string
                    if st is "stopped" then
                        return "stopped|||"
                    else
                        set tName to name of current track
                        set tArtist to artist of current track
                        set tAlbum to album of current track
                        return st & "||" & tName & "||" & tArtist & "||" & tAlbum
                    end if
                end if
            end tell
            """
            guard let script = NSAppleScript(source: source) else { return }
            var err: NSDictionary?
            let result = script.executeAndReturnError(&err)
            guard err == nil, let str = result.stringValue else { return }
            let parts = str.components(separatedBy: "||")
            guard parts.count >= 4 else { return }
            let st = parts[0].lowercased()
            let title = parts[1]
            let artist = parts[2]
            let album = parts[3]

            DispatchQueue.main.async {
                var next = self.info
                next.isRunning = true
                next.isPlaying = (st == "playing")
                next.title = title
                next.artist = artist
                next.album = album
                let key = next.trackKey
                if key != self.lastArtworkKey {
                    next.artwork = nil
                }
                self.updateInfo(next)
                if !title.isEmpty && key != self.lastArtworkKey {
                    self.fetchArtworkAsync(forKey: key)
                }
            }
        }
    }

    private func fetchArtworkAsync(forKey expectedKey: String) {
        scriptQueue.async { [weak self] in
            guard let self else { return }
            let source = """
            tell application "Music"
                if it is running and player state is not stopped then
                    if (count of artworks of current track) > 0 then
                        return raw data of artwork 1 of current track
                    end if
                end if
            end tell
            """
            guard let script = NSAppleScript(source: source) else { return }
            var err: NSDictionary?
            let result = script.executeAndReturnError(&err)
            guard err == nil else { return }
            let rawData = result.data
            let img: NSImage? = rawData.isEmpty ? nil : NSImage(data: rawData)

            DispatchQueue.main.async {
                guard self.info.trackKey == expectedKey else { return }
                self.lastArtworkKey = expectedKey
                var next = self.info
                next.artwork = img
                self.updateInfo(next)
            }
        }
    }

    private func runMusicScript(_ source: String, completion: (() -> Void)? = nil) {
        scriptQueue.async {
            if let script = NSAppleScript(source: source) {
                var err: NSDictionary?
                script.executeAndReturnError(&err)
            }
            if let completion {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: completion)
            }
        }
    }

    private func updateInfo(_ next: MusicTrackInfo) {
        guard next != info else { return }
        info = next
        onChange?(next)
    }
}

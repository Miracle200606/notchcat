import AppKit
import CryptoKit
import Darwin
import Foundation

struct ReleaseManifest: Codable, Equatable {
    let format: Int
    let tag: String
    let asset: String
    let sha256: String
    let size: Int64
    let signature: String
}

struct RollbackNotice: Codable, Equatable {
    let targetVersion: String
    let reason: String
}

struct PendingUpdateHandshake: Codable, Equatable {
    let nonce: String
    let expectedVersion: String
    /// Optional for backward compatibility with v1.2.0's applier; validated strictly inside stagingBaseDir.
    let readyPath: String?
}

struct ReadyUpdateHandshake: Codable, Equatable {
    let pid: Int32
    let version: String
    let nonce: String
}

enum UpdateState: Equatable {
    case idle
    case checking(manual: Bool)
    case upToDate(version: String)
    case available(ReleaseManifest, bannerDismissed: Bool)
    case downloading(ReleaseManifest, progress: Double)
    case verifying(ReleaseManifest)
    case installing(ReleaseManifest)
    case manualRequired(ReleaseManifest?, reason: String)
    case failed(message: String, manifest: ReleaseManifest?)
}

enum ManifestVerificationError: Error, Equatable {
    case noTrustedKeys
    case payloadTooLarge
    case invalidJSON
    case invalidFormat
    case invalidTag
    case invalidAsset
    case invalidHash
    case invalidSize
    case invalidSignature
}

enum InstallTargetDecision: Equatable {
    case inPlace(URL)
    case relocateToApplications(URL)
    case manualRequired(String)
}

enum UpdateVersion {
    /// Parses strict 3-part SemVer (optional leading `v`/`V`, optional `+build`).
    /// Rejects prerelease suffixes (`-...`), missing/extra segments, or non-numeric parts.
    static func parse(_ raw: String) -> [Int]? {
        var s = raw
        guard !s.isEmpty else { return nil }
        if s.first == "v" || s.first == "V" {
            s.removeFirst()
        }
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        guard !s.contains("-") else { return nil }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(3)
        for part in parts {
            guard !part.isEmpty,
                  part.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                  let n = Int(part) else {
                return nil
            }
            nums.append(n)
        }
        return nums
    }

    static func normalized(_ raw: String) -> String? {
        guard let parts = parse(raw) else { return nil }
        return parts.map(String.init).joined(separator: ".")
    }

    static func isNewer(_ remote: String, than current: String) -> Bool {
        guard let r = parse(remote), let c = parse(current) else { return false }
        for i in 0..<3 {
            if r[i] != c[i] { return r[i] > c[i] }
        }
        return false
    }

    static func isEqual(_ a: String, _ b: String) -> Bool {
        guard let pa = parse(a), let pb = parse(b) else { return false }
        return pa == pb
    }
}

/// Manages background update checks, Ed25519 manifest & SHA-256 verification,
/// pre-flight bundle validation, staging, and launching the detached `--apply-update` applier.
final class UpdateManager {
    static let autoUpdateEnabledKey = "NotchCatAutoUpdateEnabled"
    static let skippedVersionKey = "NotchCatUpdateSkippedVersion"
    static let lastCheckAtKey = "NotchCatUpdateLastCheckAt"
    static let publicKeysPlistKey = "NotchCatUpdatePublicKeys"

    static let repoOwner = "Miracle200606"
    static let repoName = "notchcat"
    static let bundleIdentifier = "local.miracle200606.NotchCat"
    static let maxManifestBytes = 4096
    static let maxArchiveBytes: Int64 = 52_428_800 // 50 MB
    static let maxRedirects = 5
    static let checkIntervalSeconds: TimeInterval = 86_400
    static let checkLeewaySeconds: Int = 3_600
    static let startupCheckDelaySeconds: TimeInterval = 15.0
    static let wakeCheckDelaySeconds: TimeInterval = 30.0
    static let upToDateDisplaySeconds: TimeInterval = 4.5
    static let allowedHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]

    private let bundle: Bundle
    private let defaults: UserDefaults
    private let sessionConfiguration: URLSessionConfiguration
    private let nowProvider: () -> Date
    private let currentVersionOverride: String?
    private let publicKeysOverride: [String]?
    private let startupDelayOverride: TimeInterval?

    private let workQueue = DispatchQueue(label: "local.miracle200606.NotchCat.update", qos: .utility)
    private var session: URLSession?
    private var sessionDelegate: UpdateSessionDelegate?
    private var activeTask: URLSessionTask?
    private var activeProcess: Process?
    private var activeStagingDir: URL?
    private var activeStagedLocalURL: URL?
    private var activePendingNonce: String?
    private var activeOperationIsManual = false
    private var lastBackgroundFailureAt: Date?
    private var operationID: UInt64 = 0

    private var backgroundTimer: DispatchSourceTimer?
    private var startupDelayWork: DispatchWorkItem?
    private var wakeDelayWork: DispatchWorkItem?
    private var upToDateResetWork: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?

    private(set) var state: UpdateState = .idle {
        didSet {
            assert(Thread.isMainThread, "UpdateManager.state must be mutated on the main thread")
            if state != oldValue {
                onStateChange?(state)
            }
        }
    }

    var onStateChange: ((UpdateState) -> Void)?
    var onBeforeTerminate: (() -> Void)?

    var hasScheduledBackgroundTimer: Bool {
        backgroundTimer != nil
    }

    var currentVersion: String {
        if let override = currentVersionOverride { return override }
        return (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    var trustedPublicKeys: [String] {
        #if NOTCHCAT_UPDATE_TEST_HOOKS
        if let envKey = ProcessInfo.processInfo.environment["NOTCHCAT_TEST_PUBLIC_KEY"], !envKey.isEmpty {
            return [envKey]
        }
        #endif
        if let override = publicKeysOverride { return override }
        return (bundle.object(forInfoDictionaryKey: Self.publicKeysPlistKey) as? [String]) ?? []
    }

    var isAutoCheckEnabled: Bool {
        get {
            if defaults.object(forKey: Self.autoUpdateEnabledKey) == nil {
                return true
            }
            return defaults.bool(forKey: Self.autoUpdateEnabledKey)
        }
        set {
            // Never revert state or cancel staging once handed off to `--apply-update`.
            if case .installing = state { return }
            defaults.set(newValue, forKey: Self.autoUpdateEnabledKey)
            if newValue {
                scheduleBackgroundChecks()
            } else {
                stopBackgroundChecks()
                // Only cancel in-flight automatic background operations; preserve explicit user-initiated checks/downloads.
                if !activeOperationIsManual {
                    cancelActiveOperation()
                }
            }
        }
    }

    var skippedVersion: String? {
        get { defaults.string(forKey: Self.skippedVersionKey) }
        set {
            if let v = newValue {
                defaults.set(v, forKey: Self.skippedVersionKey)
            } else {
                defaults.removeObject(forKey: Self.skippedVersionKey)
            }
        }
    }

    init(
        bundle: Bundle = .main,
        defaults: UserDefaults = .standard,
        sessionConfiguration: URLSessionConfiguration = .ephemeral,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.bundle = bundle
        self.defaults = defaults
        self.sessionConfiguration = sessionConfiguration
        self.nowProvider = nowProvider
        self.currentVersionOverride = nil
        self.publicKeysOverride = nil
        self.startupDelayOverride = nil
    }

    #if NOTCHCAT_UNIT_TEST
    init(
        currentVersionOverride: String,
        publicKeysOverride: [String],
        defaults: UserDefaults,
        sessionConfiguration: URLSessionConfiguration = .ephemeral,
        nowProvider: @escaping () -> Date = Date.init,
        startupDelayOverride: TimeInterval? = nil
    ) {
        self.bundle = .main
        self.defaults = defaults
        self.sessionConfiguration = sessionConfiguration
        self.nowProvider = nowProvider
        self.currentVersionOverride = currentVersionOverride
        self.publicKeysOverride = publicKeysOverride
        self.startupDelayOverride = startupDelayOverride
    }

    func forceStateForTesting(_ newState: UpdateState, activeStagingDir: URL? = nil) {
        self.activeStagingDir = activeStagingDir
        self.state = newState
    }
    #endif

    // MARK: - Support Paths

    static var appSupportDir: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support/NotchCat", isDirectory: true)
    }

    static var stagingBaseDir: URL {
        appSupportDir.appendingPathComponent("UpdateStaging", isDirectory: true)
    }

    static var pendingHandshakePath: URL {
        stagingBaseDir.appendingPathComponent("pending.json", isDirectory: false)
    }

    static var rollbackNoticePath: URL {
        appSupportDir.appendingPathComponent("update-rollback.json", isDirectory: false)
    }

    static var manifestEndpointURL: URL {
        #if NOTCHCAT_UPDATE_TEST_HOOKS
        if let raw = ProcessInfo.processInfo.environment["NOTCHCAT_TEST_MANIFEST_URL"],
           let url = URL(string: raw) {
            return url
        }
        #endif
        return URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/latest/download/update-v1.json")!
    }

    static func archiveDownloadURL(for manifest: ReleaseManifest) -> URL? {
        #if NOTCHCAT_UPDATE_TEST_HOOKS
        if let base = ProcessInfo.processInfo.environment["NOTCHCAT_TEST_DOWNLOAD_BASE_URL"],
           let baseURL = URL(string: base) {
            return baseURL.appendingPathComponent(manifest.asset)
        }
        #endif
        return URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/download/\(manifest.tag)/\(manifest.asset)")
    }

    static func releasePageURL(for manifest: ReleaseManifest?) -> URL {
        if let manifest, Self.isValidReleaseTag(manifest.tag),
           let url = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/tag/\(manifest.tag)") {
            return url
        }
        return URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/latest")!
    }

    // MARK: - Lifecycle

    func start() {
        // Sweep stale orphan staging dirs (> 1h) and leftover sibling swap dirs on background queue.
        let now = nowProvider()
        let parentDir = bundle.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent()
        workQueue.async {
            Self.sweepOrphanStaging(in: Self.stagingBaseDir, now: now, maxAge: 3600)
            Self.sweepStaleSwapDirectories(in: parentDir, now: now, maxAge: 3600)
        }

        // Surface any rollback notice from a failed upgrade attempt.
        if let notice = consumeRollbackNotice() {
            state = .failed(message: "更新至 \(notice.targetVersion) 失败，已恢复旧版本", manifest: nil)
        }

        // First-run grace period: initialize missing lastCheckAt to `now` so users get 24h to opt out.
        if defaults.object(forKey: Self.lastCheckAtKey) == nil {
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastCheckAtKey)
        } else {
            let last = defaults.double(forKey: Self.lastCheckAtKey)
            if last > now.timeIntervalSince1970 {
                // Clock rollback guard.
                defaults.set(now.timeIntervalSince1970, forKey: Self.lastCheckAtKey)
            }
        }

        if isAutoCheckEnabled {
            scheduleBackgroundChecks()
        } else {
            stopBackgroundChecks()
        }
    }

    func notifyMainRunLoopReady() {
        let pendingURL = Self.pendingHandshakePath
        let fm = FileManager.default
        var st = stat()
        guard lstat(pendingURL.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0 && st.st_size <= 4096,
              let data = try? Data(contentsOf: pendingURL),
              let pending = try? JSONDecoder().decode(PendingUpdateHandshake.self, from: data),
              !pending.nonce.isEmpty else {
            return
        }
        // Only acknowledge readiness if this running bundle matches the expected target version.
        guard UpdateVersion.isEqual(currentVersion, pending.expectedVersion) else {
            return
        }

        // Validate readyPath stays strictly inside stagingBaseDir and is not a symlink (H1).
        guard let rawReadyPath = pending.readyPath,
              let readyURL = Self.validatedReadyPath(rawReadyPath, within: Self.stagingBaseDir) else {
            return
        }

        let ready = ReadyUpdateHandshake(
            pid: getpid(),
            version: currentVersion,
            nonce: pending.nonce
        )
        guard let encoded = try? JSONEncoder().encode(ready) else { return }

        let tmpURL = readyURL.appendingPathExtension("tmp.\(getpid()).\(Self.randomHexNonce(bytes: 4))")
        let fd = open(tmpURL.path, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, 0o600)
        guard fd >= 0 else { return }
        let wrote = encoded.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let n = write(fd, base.advanced(by: offset), remaining)
                if n > 0 {
                    offset += n
                    remaining -= n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
        let closeRC = close(fd)
        guard wrote, closeRC == 0, rename(tmpURL.path, readyURL.path) == 0 else {
            unlink(tmpURL.path)
            return
        }
        try? fm.removeItem(at: pendingURL)
    }

    static func validatedReadyPath(_ rawPath: String, within baseDir: URL) -> URL? {
        let candidate = URL(fileURLWithPath: rawPath, isDirectory: false)
        guard candidate.lastPathComponent == "ready.json" else { return nil }
        let baseResolved = baseDir.resolvingSymlinksInPath()
        let basePrefix = baseResolved.path.hasSuffix("/") ? baseResolved.path : baseResolved.path + "/"
        let parent = candidate.deletingLastPathComponent()
        var parentStat = stat()
        guard lstat(parent.path, &parentStat) == 0, (parentStat.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }
        let parentResolved = parent.resolvingSymlinksInPath().path
        guard parentResolved.hasPrefix(basePrefix) else { return nil }
        var targetStat = stat()
        if lstat(candidate.path, &targetStat) == 0 && (targetStat.st_mode & S_IFMT) != S_IFREG {
            return nil
        }
        return URL(fileURLWithPath: parentResolved, isDirectory: true).appendingPathComponent("ready.json", isDirectory: false)
    }

    func consumeRollbackNotice() -> RollbackNotice? {
        let url = Self.rollbackNoticePath
        let fm = FileManager.default
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        defer { try? fm.removeItem(at: url) }
        guard (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0 && st.st_size <= 4096,
              let data = try? Data(contentsOf: url),
              let notice = try? JSONDecoder().decode(RollbackNotice.self, from: data) else {
            return nil
        }
        return notice
    }

    func prepareForTermination() {
        stopBackgroundChecks()
        upToDateResetWork?.cancel()
        upToDateResetWork = nil
        if case .installing = state {
            // Preserve active staging dir & detached `--apply-update` process; flush prefs safely.
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
            return
        }
        cancelActiveOperation(resetState: false)
    }

    // MARK: - Background Scheduling (Strict Zero-Network Gate)

    private func scheduleBackgroundChecks() {
        stopBackgroundChecks()
        guard isAutoCheckEnabled else { return }

        let delay = startupDelayOverride ?? Self.startupCheckDelaySeconds
        let work = DispatchWorkItem { [weak self] in
            self?.triggerBackgroundCheckIfDue()
        }
        startupDelayWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(
            wallDeadline: .now() + Self.checkIntervalSeconds,
            repeating: Self.checkIntervalSeconds,
            leeway: .seconds(Self.checkLeewaySeconds)
        )
        timer.setEventHandler { [weak self] in
            self?.triggerBackgroundCheckIfDue()
        }
        backgroundTimer = timer
        timer.resume()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemWake()
        }
    }

    private func stopBackgroundChecks() {
        startupDelayWork?.cancel()
        startupDelayWork = nil
        wakeDelayWork?.cancel()
        wakeDelayWork = nil
        backgroundTimer?.cancel()
        backgroundTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    private func handleSystemWake() {
        guard isAutoCheckEnabled else { return }
        wakeDelayWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.triggerBackgroundCheckIfDue()
        }
        wakeDelayWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeCheckDelaySeconds, execute: work)
    }

    private func triggerBackgroundCheckIfDue() {
        guard isAutoCheckEnabled else { return }
        let nowDate = nowProvider()
        let now = nowDate.timeIntervalSince1970
        let last = defaults.double(forKey: Self.lastCheckAtKey)
        if last > now {
            defaults.set(now, forKey: Self.lastCheckAtKey)
            return
        }
        // Backoff 1h after failed automatic check so repeated system wakes don't hammer GitHub.
        if let failAt = lastBackgroundFailureAt, nowDate.timeIntervalSince(failAt) < 3600 {
            return
        }
        guard now - last >= Self.checkIntervalSeconds else { return }
        checkForUpdates(manual: false)
    }

    // MARK: - Public Actions

    func checkForUpdates(manual: Bool) {
        switch state {
        case .checking, .downloading, .verifying, .installing:
            return
        default:
            break
        }

        upToDateResetWork?.cancel()
        upToDateResetWork = nil

        let keys = trustedPublicKeys
        let validKeys = Self.parsePublicKeys(keys)
        if validKeys.isEmpty {
            if manual {
                state = .manualRequired(nil, reason: "未配置有效签名公钥，请前往发布页手动下载")
            }
            return
        }

        let opID = nextOperationID()
        activeOperationIsManual = manual
        state = .checking(manual: manual)

        let url = Self.manifestEndpointURL
        guard Self.isAllowedRemoteURL(url) else {
            finishCheckFailure(opID: opID, manual: manual, message: "更新地址不受信任")
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        req.setValue("NotchCat/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (sess, delegate) = makeSession(maxBytes: Int64(Self.maxManifestBytes), destinationURL: nil, expectedSize: nil, onProgress: nil)
        self.session = sess
        self.sessionDelegate = delegate

        let task = sess.dataTask(with: req)
        delegate.onComplete = { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.operationID == opID else { return }
                self.cleanupSession()
                switch result {
                case .failure(let err):
                    let nsErr = err as NSError
                    if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                        return
                    }
                    self.finishCheckFailure(opID: opID, manual: manual, message: "检查更新失败，请稍后重试")
                case .success(let (statusCode, data)):
                    guard (200...299).contains(statusCode) else {
                        if statusCode == 404 {
                            if manual {
                                self.state = .manualRequired(nil, reason: "当前发布未附带更新清单，请前往发布页查看")
                            } else {
                                self.state = .idle
                            }
                        } else {
                            self.finishCheckFailure(opID: opID, manual: manual, message: "检查更新失败 (HTTP \(statusCode))")
                        }
                        return
                    }
                    switch Self.verifyManifest(data, publicKeyBase64List: keys) {
                    case .failure(.noTrustedKeys):
                        if manual {
                            self.state = .manualRequired(nil, reason: "未配置有效签名公钥，请前往发布页手动下载")
                        } else {
                            self.state = .idle
                        }
                    case .failure:
                        self.finishCheckFailure(opID: opID, manual: manual, message: "更新清单验签失败")
                    case .success(let manifest):
                        self.lastBackgroundFailureAt = nil
                        self.defaults.set(self.nowProvider().timeIntervalSince1970, forKey: Self.lastCheckAtKey)
                        self.handleVerifiedManifest(manifest, manual: manual)
                    }
                }
            }
        }
        self.activeTask = task
        task.resume()
    }

    private func handleVerifiedManifest(_ manifest: ReleaseManifest, manual: Bool) {
        guard UpdateVersion.isNewer(manifest.tag, than: currentVersion) else {
            if manual {
                state = .upToDate(version: currentVersion)
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    if case .upToDate = self.state {
                        self.state = .idle
                    }
                }
                upToDateResetWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.upToDateDisplaySeconds, execute: work)
            } else {
                state = .idle
            }
            return
        }

        if !manual, let skipped = skippedVersion, UpdateVersion.isEqual(manifest.tag, skipped) {
            state = .idle
            return
        }

        // Check whether current install location can be updated or requires relocation/manual fallback.
        switch currentInstallTargetDecision() {
        case .inPlace, .relocateToApplications:
            state = .available(manifest, bannerDismissed: false)
        case .manualRequired(let reason):
            state = .manualRequired(manifest, reason: reason)
        }
    }

    private func finishCheckFailure(opID: UInt64, manual: Bool, message: String) {
        guard operationID == opID else { return }
        activeOperationIsManual = false
        if manual {
            state = .failed(message: message, manifest: nil)
        } else {
            lastBackgroundFailureAt = nowProvider()
            state = .idle
        }
    }

    func dismissBannerForSession() {
        if case .available(let manifest, _) = state {
            state = .available(manifest, bannerDismissed: true)
        } else if case .failed = state {
            state = .idle
        } else if case .manualRequired = state {
            state = .idle
        }
    }

    func skipAvailableVersion() {
        let targetManifest: ReleaseManifest?
        switch state {
        case .available(let m, _): targetManifest = m
        case .manualRequired(let m, _): targetManifest = m
        case .failed(_, let m): targetManifest = m
        default: targetManifest = nil
        }
        if let m = targetManifest, let norm = UpdateVersion.normalized(m.tag) {
            skippedVersion = norm
        }
        state = .idle
    }

    func openReleasePage() {
        let manifest: ReleaseManifest?
        switch state {
        case .available(let m, _), .downloading(let m, _), .verifying(let m), .installing(let m):
            manifest = m
        case .manualRequired(let m, _), .failed(_, let m):
            manifest = m
        default:
            manifest = nil
        }
        NSWorkspace.shared.open(Self.releasePageURL(for: manifest))
    }

    func cancelActiveOperation() {
        cancelActiveOperation(resetState: true)
    }

    private func cancelActiveOperation(resetState: Bool) {
        if case .installing = state { return }
        _ = nextOperationID()
        activeOperationIsManual = false
        activeTask?.cancel()
        activeTask = nil
        cleanupSession()
        if let proc = activeProcess, proc.isRunning {
            proc.terminate()
        }
        activeProcess = nil
        cleanupActiveStaging()
        if resetState {
            state = .idle
        }
    }

    func startInstall() {
        let manifest: ReleaseManifest
        switch state {
        case .available(let m, _): manifest = m
        case .failed(_, let m?): manifest = m
        default: return
        }

        let targetDecision = currentInstallTargetDecision()
        let targetURL: URL
        switch targetDecision {
        case .inPlace(let u), .relocateToApplications(let u):
            targetURL = u
        case .manualRequired(let reason):
            state = .manualRequired(manifest, reason: reason)
            return
        }

        // Disk free space pre-check: >= max(100 MB, 3 * manifest.size)
        let requiredBytes = max(Int64(100 * 1024 * 1024), manifest.size * 3)
        if let avail = Self.availableDiskSpace(at: targetURL.deletingLastPathComponent()), avail < requiredBytes {
            state = .failed(message: "磁盘可用空间不足，无法更新", manifest: manifest)
            return
        }

        guard let downloadURL = Self.archiveDownloadURL(for: manifest),
              Self.isAllowedRemoteURL(downloadURL) else {
            state = .failed(message: "安装包下载地址不受信任", manifest: manifest)
            return
        }

        let opID = nextOperationID()
        activeOperationIsManual = true
        let fm = FileManager.default
        let stagingDir = Self.stagingBaseDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: Self.appSupportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = chmod(Self.appSupportDir.path, 0o700)
            try fm.createDirectory(at: Self.stagingBaseDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = chmod(Self.stagingBaseDir.path, 0o700)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = chmod(stagingDir.path, 0o700)
        } catch {
            activeOperationIsManual = false
            state = .failed(message: "无法创建临时更新目录", manifest: manifest)
            return
        }
        activeStagingDir = stagingDir

        let zipURL = stagingDir.appendingPathComponent("payload.zip", isDirectory: false)
        state = .downloading(manifest, progress: 0.0)

        var req = URLRequest(url: downloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 300.0)
        req.setValue("NotchCat/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        var lastProgressUpdate = Date.distantPast
        var lastReportedPercent = -1

        let (sess, delegate) = makeSession(
            maxBytes: manifest.size,
            destinationURL: zipURL,
            expectedSize: manifest.size
        ) { [weak self] progress in
            let now = Date()
            let pct = Int((progress * 100.0).rounded(.down))
            guard pct != lastReportedPercent && (pct >= lastReportedPercent + 1 || now.timeIntervalSince(lastProgressUpdate) >= 0.1) else {
                return
            }
            lastProgressUpdate = now
            lastReportedPercent = pct
            DispatchQueue.main.async {
                guard let self, self.operationID == opID else { return }
                self.state = .downloading(manifest, progress: min(1.0, max(0.0, progress)))
            }
        }
        self.session = sess
        self.sessionDelegate = delegate

        let task = sess.dataTask(with: req)
        delegate.onComplete = { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.operationID == opID else { return }
                self.cleanupSession()
                switch result {
                case .failure(let err):
                    let nsErr = err as NSError
                    if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                        return
                    }
                    self.cleanupActiveStaging()
                    self.state = .failed(message: "下载更新包失败，请重试", manifest: manifest)
                case .success(let (statusCode, _)):
                    guard (200...299).contains(statusCode) else {
                        self.cleanupActiveStaging()
                        self.state = .failed(message: "下载失败 (HTTP \(statusCode))", manifest: manifest)
                        return
                    }
                    self.verifyAndStageInstall(
                        opID: opID,
                        manifest: manifest,
                        zipURL: zipURL,
                        stagingDir: stagingDir,
                        targetURL: targetURL
                    )
                }
            }
        }
        self.activeTask = task
        task.resume()
    }

    private func verifyAndStageInstall(
        opID: UInt64,
        manifest: ReleaseManifest,
        zipURL: URL,
        stagingDir: URL,
        targetURL: URL
    ) {
        state = .verifying(manifest)
        let runningURL = bundle.bundleURL.resolvingSymlinksInPath()

        workQueue.async { [weak self] in
            guard let self else { return }

            // 1. Verify downloaded file exact byte size + streaming SHA-256
            guard Self.verifyDownloadedFile(at: zipURL, expectedSize: manifest.size, expectedSHA256: manifest.sha256) else {
                self.failOnMain(opID: opID, message: "安装包完整性校验失败", manifest: manifest)
                return
            }
            guard self.isCurrentOperation(opID) else { return }

            // 2. Extract via /usr/bin/ditto -xk
            let extractDir = stagingDir.appendingPathComponent("extract", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                self.failOnMain(opID: opID, message: "无法准备解压目录", manifest: manifest)
                return
            }
            guard self.runSubprocess(opID: opID, executable: "/usr/bin/ditto", arguments: ["-xk", zipURL.path, extractDir.path]) == 0 else {
                self.failOnMain(opID: opID, message: "解压更新包失败", manifest: manifest)
                return
            }
            guard self.isCurrentOperation(opID) else { return }

            // 3. Validate extracted bundle (symlink escape, Info.plist, version == tag, codesign)
            if let reason = Self.validateExtractedBundle(
                extractDir: extractDir,
                expectedTag: manifest.tag,
                verifyCodesign: true,
                runProcess: { exec, args in
                    self.runSubprocess(opID: opID, executable: exec, arguments: args)
                }
            ) {
                self.failOnMain(opID: opID, message: reason, manifest: manifest)
                return
            }
            guard self.isCurrentOperation(opID) else { return }

            let extractedApp = extractDir.appendingPathComponent("NotchCat.app", isDirectory: true)
            // Clear quarantine if inherited (ignore non-zero if attribute absent)
            _ = self.runSubprocess(opID: opID, executable: "/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", extractedApp.path])

            // 4. Pre-stage onto target parent volume BEFORE quitting old process
            let parentDir = targetURL.deletingLastPathComponent()
            let stagedLocal = parentDir.appendingPathComponent(".NotchCat.app.new.\(UUID().uuidString)", isDirectory: true)
            let prestageOK = self.moveOrCopyBundle(opID: opID, from: extractedApp, to: stagedLocal)
            guard prestageOK else {
                try? FileManager.default.removeItem(at: stagedLocal)
                self.failOnMain(opID: opID, message: "无法写入目标安装目录，请检查权限或磁盘空间", manifest: manifest)
                return
            }
            guard self.isCurrentOperation(opID) else {
                try? FileManager.default.removeItem(at: stagedLocal)
                return
            }

            // 5. Write pending handshake & copy current binary to detached staging path
            let nonce = Self.randomHexNonce(bytes: 16)
            let readyURL = stagingDir.appendingPathComponent("ready.json", isDirectory: false)
            let pending = PendingUpdateHandshake(
                nonce: nonce,
                expectedVersion: manifest.tag,
                readyPath: readyURL.path
            )
            let pendingURL = Self.pendingHandshakePath
            DispatchQueue.main.sync {
                if self.operationID == opID {
                    self.activePendingNonce = nonce
                }
            }
            guard self.isCurrentOperation(opID) else {
                try? FileManager.default.removeItem(at: stagedLocal)
                return
            }
            do {
                let pendingData = try JSONEncoder().encode(pending)
                let tmpPending = pendingURL.appendingPathExtension("tmp.\(getpid()).\(Self.randomHexNonce(bytes: 4))")
                let fd = open(tmpPending.path, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, 0o600)
                guard fd >= 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                let wrote = pendingData.withUnsafeBytes { rawBuf -> Bool in
                    guard let base = rawBuf.baseAddress else { return false }
                    var remaining = rawBuf.count
                    var offset = 0
                    while remaining > 0 {
                        let n = write(fd, base.advanced(by: offset), remaining)
                        if n > 0 { offset += n; remaining -= n }
                        else if n < 0 && errno == EINTR { continue }
                        else { return false }
                    }
                    return true
                }
                let closeRC = close(fd)
                guard wrote, closeRC == 0, rename(tmpPending.path, pendingURL.path) == 0 else {
                    unlink(tmpPending.path)
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            } catch {
                try? FileManager.default.removeItem(at: stagedLocal)
                self.failOnMain(opID: opID, message: "无法写入更新握手文件", manifest: manifest)
                return
            }

            let applierCopy = stagingDir.appendingPathComponent("NotchCat", isDirectory: false)
            let currentExec = runningURL.appendingPathComponent("Contents/MacOS/NotchCat", isDirectory: false)
            do {
                if FileManager.default.fileExists(atPath: applierCopy.path) {
                    try FileManager.default.removeItem(at: applierCopy)
                }
                try FileManager.default.copyItem(at: currentExec, to: applierCopy)
                _ = chmod(applierCopy.path, 0o700)
            } catch {
                try? FileManager.default.removeItem(at: stagedLocal)
                Self.removePendingFile(at: pendingURL, ifMatchingNonce: nonce)
                self.failOnMain(opID: opID, message: "无法准备独立替换进程", manifest: manifest)
                return
            }

            DispatchQueue.main.async {
                guard self.operationID == opID else {
                    try? FileManager.default.removeItem(at: stagedLocal)
                    Self.removePendingFile(at: pendingURL, ifMatchingNonce: nonce)
                    return
                }
                self.activeStagedLocalURL = stagedLocal
                self.launchApplierAndTerminate(
                    manifest: manifest,
                    applierExecutable: applierCopy,
                    targetURL: targetURL,
                    stagedLocalURL: stagedLocal,
                    runningURL: runningURL,
                    stagingDir: stagingDir,
                    pendingURL: pendingURL
                )
            }
        }
    }

    private func launchApplierAndTerminate(
        manifest: ReleaseManifest,
        applierExecutable: URL,
        targetURL: URL,
        stagedLocalURL: URL,
        runningURL: URL,
        stagingDir: URL,
        pendingURL: URL
    ) {
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        onBeforeTerminate?()

        let args = [
            applierExecutable.path,
            "--apply-update",
            "--old-pid", "\(getpid())",
            "--target", targetURL.path,
            "--staged", stagedLocalURL.path,
            "--running", runningURL.path,
            "--staging", stagingDir.path,
            "--pending", pendingURL.path,
            "--rollback", Self.rollbackNoticePath.path,
            "--version", manifest.tag
        ]

        let spawned = Self.spawnDetached(executable: applierExecutable.path, argv: args)
        guard spawned else {
            try? FileManager.default.removeItem(at: stagedLocalURL)
            try? FileManager.default.removeItem(at: pendingURL)
            cleanupActiveStaging()
            state = .failed(message: "无法启动更新替换进程", manifest: manifest)
            return
        }

        // Enter non-revertible installing state and gracefully terminate old instance.
        state = .installing(manifest)
        NSApp.terminate(nil)
    }

    // MARK: - Subprocess & Spawn Helpers

    private func isCurrentOperation(_ opID: UInt64) -> Bool {
        DispatchQueue.main.sync { self.operationID == opID }
    }

    private func failOnMain(opID: UInt64, message: String, manifest: ReleaseManifest?) {
        DispatchQueue.main.async {
            guard self.operationID == opID else { return }
            self.cleanupActiveStaging()
            self.state = .failed(message: message, manifest: manifest)
        }
    }

    private func runSubprocess(opID: UInt64, executable: String, arguments: [String]) -> Int32 {
        guard isCurrentOperation(opID) else { return -1 }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return -1
        }

        var stillValid = false
        DispatchQueue.main.sync {
            if self.operationID == opID {
                self.activeProcess = proc
                stillValid = true
            }
        }
        if !stillValid {
            if proc.isRunning { proc.terminate() }
            proc.waitUntilExit()
            return -1
        }

        defer {
            DispatchQueue.main.sync {
                if self.activeProcess === proc {
                    self.activeProcess = nil
                }
            }
        }
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private func moveOrCopyBundle(opID: UInt64, from src: URL, to dst: URL) -> Bool {
        if rename(src.path, dst.path) == 0 {
            return true
        }
        if errno == EXDEV {
            return runSubprocess(opID: opID, executable: "/usr/bin/ditto", arguments: [src.path, dst.path]) == 0
        }
        return false
    }

    static func spawnDetached(executable: String, argv: [String]) -> Bool {
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        let flags: Int16 = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)
        posix_spawnattr_setflags(&attr, flags)

        var cArgs: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs where ptr != nil { free(ptr) }
        }

        var childPid: pid_t = 0
        let rc = posix_spawn(&childPid, executable, &fileActions, &attr, &cArgs, environ)
        return rc == 0 && childPid > 0
    }

    // MARK: - Static Pure Validation & Utility Functions

    static func isValidReleaseTag(_ tag: String) -> Bool {
        guard tag.hasPrefix("v"),
              tag.utf8.allSatisfy({ $0 == 0x76 || $0 == 0x2E || ($0 >= 0x30 && $0 <= 0x39) }) else {
            return false
        }
        return UpdateVersion.parse(tag) != nil
    }

    static func parsePublicKeys(_ base64List: [String]) -> [Curve25519.Signing.PublicKey] {
        base64List.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: trimmed), data.count == 32 else { return nil }
            return try? Curve25519.Signing.PublicKey(rawRepresentation: data)
        }
    }

    static func canonicalSigningPayload(for manifest: ReleaseManifest) -> Data {
        let s = "notchcat-update-v1\n\(manifest.tag)\n\(manifest.asset)\n\(manifest.sha256)\n\(manifest.size)\n"
        return Data(s.utf8)
    }

    static func verifyManifest(
        _ data: Data,
        publicKeyBase64List: [String]
    ) -> Result<ReleaseManifest, ManifestVerificationError> {
        let validKeys = parsePublicKeys(publicKeyBase64List)
        guard !validKeys.isEmpty else {
            return .failure(.noTrustedKeys)
        }
        guard data.count <= maxManifestBytes else {
            return .failure(.payloadTooLarge)
        }
        guard let manifest = try? JSONDecoder().decode(ReleaseManifest.self, from: data) else {
            return .failure(.invalidJSON)
        }
        guard manifest.format == 1 else {
            return .failure(.invalidFormat)
        }
        guard isValidReleaseTag(manifest.tag) else {
            return .failure(.invalidTag)
        }
        guard manifest.asset == "NotchCat-\(manifest.tag)-arm64.zip" else {
            return .failure(.invalidAsset)
        }
        guard manifest.sha256.utf8.count == 64,
              manifest.sha256.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else {
            return .failure(.invalidHash)
        }
        guard manifest.size > 0 && manifest.size <= maxArchiveBytes else {
            return .failure(.invalidSize)
        }
        guard let sigData = Data(base64Encoded: manifest.signature), sigData.count == 64 else {
            return .failure(.invalidSignature)
        }
        let payload = canonicalSigningPayload(for: manifest)
        for key in validKeys {
            if key.isValidSignature(sigData, for: payload) {
                return .success(manifest)
            }
        }
        return .failure(.invalidSignature)
    }

    static func verifyDownloadedFile(at url: URL, expectedSize: Int64, expectedSHA256: String) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            let chunk: Data
            do {
                guard let d = try fh.read(upToCount: 65_536), !d.isEmpty else { break }
                chunk = d
            } catch {
                return false
            }
            total += Int64(chunk.count)
            if total > expectedSize { return false }
            hasher.update(data: chunk)
        }
        guard total == expectedSize else { return false }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return digest == expectedSHA256
    }

    static func isAllowedRemoteURL(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil,
              let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            return false
        }
        #if NOTCHCAT_UPDATE_TEST_HOOKS
        if ProcessInfo.processInfo.environment["NOTCHCAT_TEST_MANIFEST_URL"] != nil,
           scheme == "http", (host == "127.0.0.1" || host == "localhost") {
            return true
        }
        #endif
        guard scheme == "https" else { return false }
        if let port = url.port, port != 443 { return false }
        return allowedHosts.contains(host)
    }

    static func resolveInstallTarget(
        runningURL: URL,
        isReadOnlyVolume: Bool,
        isWritableDirectory: (URL) -> Bool
    ) -> InstallTargetDecision {
        let appsURL = URL(fileURLWithPath: "/Applications/NotchCat.app", isDirectory: true)
        let isTranslocated = runningURL.path.contains("/AppTranslocation/")
        if isTranslocated || isReadOnlyVolume {
            let appsParent = appsURL.deletingLastPathComponent()
            if isWritableDirectory(appsParent) {
                return .relocateToApplications(appsURL)
            }
            return .manualRequired("当前运行位置只读且应用程序目录不可写，请前往发布页手动安装")
        }
        let parent = runningURL.deletingLastPathComponent()
        if isWritableDirectory(parent) {
            return .inPlace(runningURL)
        }
        return .manualRequired("当前安装目录需要管理员权限，请前往发布页手动下载安装")
    }

    func currentInstallTargetDecision() -> InstallTargetDecision {
        let runningURL = bundle.bundleURL.resolvingSymlinksInPath()
        let isReadOnly = (try? runningURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        return Self.resolveInstallTarget(
            runningURL: runningURL,
            isReadOnlyVolume: isReadOnly,
            isWritableDirectory: { FileManager.default.isWritableFile(atPath: $0.path) }
        )
    }

    static func validateExtractedBundle(
        extractDir: URL,
        expectedTag: String,
        verifyCodesign: Bool = true,
        runProcess: ((String, [String]) -> Int32)? = nil
    ) -> String? {
        let fm = FileManager.default
        let resolvedExtract = extractDir.resolvingSymlinksInPath()
        let appURL = resolvedExtract.appendingPathComponent("NotchCat.app", isDirectory: true)

        var st = stat()
        guard lstat(appURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            return "更新包缺少有效的 NotchCat.app"
        }

        let resolvedApp = appURL.resolvingSymlinksInPath()
        let allowedAppPrefix = resolvedApp.path.hasSuffix("/") ? resolvedApp.path : resolvedApp.path + "/"

        // Verify no symlinks (including dangling or relative `..` links) escape NotchCat.app.
        if let enumerator = fm.enumerator(
            at: appURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) {
            for case let itemURL as URL in enumerator {
                var itemStat = stat()
                guard lstat(itemURL.path, &itemStat) == 0 else {
                    return "更新包文件结构异常"
                }
                if (itemStat.st_mode & S_IFMT) == S_IFLNK {
                    guard let rawDest = try? fm.destinationOfSymbolicLink(atPath: itemURL.path) else {
                        return "更新包符号链接无法读取"
                    }
                    let expandedDest = URL(
                        fileURLWithPath: rawDest,
                        relativeTo: itemURL.deletingLastPathComponent()
                    ).standardizedFileURL.path
                    let resolvedDest = itemURL.resolvingSymlinksInPath().path
                    let expandedInside = expandedDest.hasPrefix(allowedAppPrefix) || expandedDest == resolvedApp.path
                    let resolvedInside = resolvedDest.hasPrefix(allowedAppPrefix) || resolvedDest == resolvedApp.path
                    if !expandedInside || !resolvedInside {
                        return "更新包包含非法符号链接"
                    }
                }
            }
        }

        // Verify key bundle entries are regular directories/files without setuid/setgid bits (M4).
        let requiredDirs = [
            appURL.appendingPathComponent("Contents", isDirectory: true),
            appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        ]
        for dir in requiredDirs {
            var ds = stat()
            guard lstat(dir.path, &ds) == 0, (ds.st_mode & S_IFMT) == S_IFDIR else {
                return "更新包目录结构异常"
            }
        }
        let requiredFiles = [
            appURL.appendingPathComponent("Contents/Info.plist", isDirectory: false),
            appURL.appendingPathComponent("Contents/MacOS/NotchCat", isDirectory: false),
            appURL.appendingPathComponent("Contents/MacOS/notchcat-hook", isDirectory: false)
        ]
        for file in requiredFiles {
            var fs = stat()
            guard lstat(file.path, &fs) == 0,
                  (fs.st_mode & S_IFMT) == S_IFREG,
                  (fs.st_mode & (S_ISUID | S_ISGID)) == 0 else {
                return "更新包关键文件类型或权限异常"
            }
        }

        // Read & validate Info.plist
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return "更新包 Info.plist 无法解析"
        }
        guard (plist["CFBundleIdentifier"] as? String) == bundleIdentifier,
              (plist["CFBundleExecutable"] as? String) == "NotchCat" else {
            return "更新包 Bundle 标识不匹配"
        }
        guard let shortVer = plist["CFBundleShortVersionString"] as? String,
              UpdateVersion.isEqual(shortVer, expectedTag) else {
            return "更新包版本号与清单不一致"
        }
        if let minOS = plist["LSMinimumSystemVersion"] as? String {
            let parts = minOS.split(separator: ".").compactMap { Int($0) }
            if let reqMajor = parts.first {
                let reqMinor = parts.count > 1 ? parts[1] : 0
                let reqPatch = parts.count > 2 ? parts[2] : 0
                let required = OperatingSystemVersion(majorVersion: reqMajor, minorVersion: reqMinor, patchVersion: reqPatch)
                if !ProcessInfo.processInfo.isOperatingSystemAtLeast(required) {
                    return "新版本需要 macOS \(minOS) 或更高版本"
                }
            }
        }

        // Verify executables exist and have execute permission
        let mainExec = appURL.appendingPathComponent("Contents/MacOS/NotchCat", isDirectory: false)
        let hookExec = appURL.appendingPathComponent("Contents/MacOS/notchcat-hook", isDirectory: false)
        guard access(mainExec.path, X_OK) == 0, access(hookExec.path, X_OK) == 0 else {
            return "更新包缺少必要可执行文件"
        }

        if verifyCodesign {
            let status: Int32
            if let runProcess {
                status = runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", appURL.path])
            } else {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                proc.arguments = ["--verify", "--deep", "--strict", appURL.path]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    status = proc.terminationStatus
                } catch {
                    status = -1
                }
            }
            guard status == 0 else {
                return "更新包签名结构校验失败"
            }
        }

        return nil
    }

    static func sweepOrphanStaging(in baseDir: URL, now: Date, maxAge: TimeInterval) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: baseDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return }
        for item in items {
            guard let mtime = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
                continue
            }
            if now.timeIntervalSince(mtime) >= maxAge {
                try? fm.removeItem(at: item)
            }
        }
    }

    static func sweepStaleSwapDirectories(in parentDir: URL, now: Date, maxAge: TimeInterval) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: parentDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return }
        for item in items {
            let name = item.lastPathComponent
            guard name.hasPrefix(".NotchCat.app.new.") || name.hasPrefix(".NotchCat.app.backup.") else {
                continue
            }
            guard let mtime = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
                continue
            }
            if now.timeIntervalSince(mtime) >= maxAge {
                try? fm.removeItem(at: item)
            }
        }
    }

    static func availableDiskSpace(at dir: URL) -> Int64? {
        guard let values = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let cap = values.volumeAvailableCapacityForImportantUsage else {
            return nil
        }
        return cap
    }

    private static func randomHexNonce(bytes: Int) -> String {
        var buf = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &buf)
        return buf.map { String(format: "%02x", $0) }.joined()
    }

    private func nextOperationID() -> UInt64 {
        operationID &+= 1
        return operationID
    }

    private func makeSession(
        maxBytes: Int64,
        destinationURL: URL?,
        expectedSize: Int64?,
        onProgress: ((Double) -> Void)?
    ) -> (URLSession, UpdateSessionDelegate) {
        cleanupSession()
        let delegate = UpdateSessionDelegate(
            maxBytes: maxBytes,
            destinationURL: destinationURL,
            expectedSize: expectedSize,
            onProgress: onProgress
        )
        let cfg = sessionConfiguration.copy() as? URLSessionConfiguration ?? .ephemeral
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        let sess = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        return (sess, delegate)
    }

    private func cleanupSession() {
        session?.invalidateAndCancel()
        session = nil
        sessionDelegate = nil
        activeTask = nil
    }

    static func removePendingFile(at url: URL, ifMatchingNonce nonce: String?) {
        guard let nonce, !nonce.isEmpty,
              let data = try? Data(contentsOf: url),
              let pending = try? JSONDecoder().decode(PendingUpdateHandshake.self, from: data),
              pending.nonce == nonce else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }

    private func cleanupActiveStaging() {
        let dirToDelete = activeStagingDir
        let stagedToDelete = activeStagedLocalURL
        let nonceToClear = activePendingNonce
        activeStagingDir = nil
        activeStagedLocalURL = nil
        activePendingNonce = nil
        let pendingURL = Self.pendingHandshakePath
        let removeNow = {
            if let dir = dirToDelete {
                try? FileManager.default.removeItem(at: dir)
            }
            if let staged = stagedToDelete {
                try? FileManager.default.removeItem(at: staged)
            }
            // Only remove pending.json if it still belongs to this canceled operation's nonce (H4).
            Self.removePendingFile(at: pendingURL, ifMatchingNonce: nonceToClear)
        }
        removeNow()
        if dirToDelete != nil || stagedToDelete != nil {
            workQueue.async {
                if let dir = dirToDelete { try? FileManager.default.removeItem(at: dir) }
                if let staged = stagedToDelete { try? FileManager.default.removeItem(at: staged) }
            }
        }
    }
}

// MARK: - Streaming / Redirect-Validating URLSession Delegate

private final class UpdateSessionDelegate: NSObject, URLSessionDataDelegate {
    private let maxBytes: Int64
    private let destinationURL: URL?
    private let expectedSize: Int64?
    private let onProgress: ((Double) -> Void)?

    var onComplete: ((Result<(Int, Data), Error>) -> Void)?

    private var redirectCount = 0
    private var statusCode = 0
    private var receivedBytes: Int64 = 0
    private var memoryBuffer = Data()
    private var fileHandle: FileHandle?
    private var abortedError: Error?

    init(
        maxBytes: Int64,
        destinationURL: URL?,
        expectedSize: Int64?,
        onProgress: ((Double) -> Void)?
    ) {
        self.maxBytes = maxBytes
        self.destinationURL = destinationURL
        self.expectedSize = expectedSize
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        redirectCount += 1
        guard redirectCount <= UpdateManager.maxRedirects,
              let url = request.url,
              UpdateManager.isAllowedRemoteURL(url) else {
            abortedError = URLError(.redirectToNonExistentLocation)
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            abortedError = URLError(.badServerResponse)
            completionHandler(.cancel)
            return
        }
        statusCode = http.statusCode
        if http.expectedContentLength > 0 && http.expectedContentLength > maxBytes {
            abortedError = URLError(.dataLengthExceedsMaximum)
            completionHandler(.cancel)
            return
        }
        if destinationURL != nil && !(200...299).contains(statusCode) {
            // Do not buffer multi-megabyte error bodies into memory (M1).
            completionHandler(.cancel)
            return
        }
        if let dest = destinationURL, (200...299).contains(statusCode) {
            FileManager.default.createFile(atPath: dest.path, contents: nil, attributes: [.posixPermissions: 0o600])
            do {
                fileHandle = try FileHandle(forWritingTo: dest)
            } catch {
                abortedError = error
                completionHandler(.cancel)
                return
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        receivedBytes += Int64(data.count)
        if receivedBytes > maxBytes {
            abortedError = URLError(.dataLengthExceedsMaximum)
            dataTask.cancel()
            return
        }
        if let fh = fileHandle {
            do {
                try fh.write(contentsOf: data)
            } catch {
                abortedError = error
                dataTask.cancel()
                return
            }
            if let expected = expectedSize, expected > 0 {
                onProgress?(Double(receivedBytes) / Double(expected))
            }
        } else if destinationURL == nil {
            memoryBuffer.append(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let fh = fileHandle {
            try? fh.close()
            fileHandle = nil
        }
        let callback = onComplete
        onComplete = nil
        if let abortedError {
            callback?(.failure(abortedError))
        } else if destinationURL != nil && statusCode != 0 && !(200...299).contains(statusCode) {
            callback?(.success((statusCode, Data())))
        } else if let error {
            callback?(.failure(error))
        } else {
            callback?(.success((statusCode, memoryBuffer)))
        }
    }
}

// MARK: - Detached Update Applier (`NotchCat --apply-update`)

enum UpdateApplier {
    struct Config {
        let oldPid: pid_t
        let targetURL: URL
        let stagedURL: URL
        let runningURL: URL
        let stagingDir: URL
        let pendingURL: URL
        let rollbackURL: URL
        let targetVersion: String
        var readyTimeoutSeconds: TimeInterval = 15.0
        var confirmDelaySeconds: TimeInterval = 0.4
        var oldExitTimeoutSeconds: TimeInterval = 10.0
        var launcher: ((URL) -> Int32)? = nil
    }

    static func run(arguments: [String]) -> Never {
        _ = setsid()
        closeInheritedFileDescriptors()

        guard let config = parseConfig(arguments: arguments) else {
            exit(2)
        }
        let ok = execute(config: config)
        exit(ok ? 0 : 1)
    }

    private static func closeInheritedFileDescriptors() {
        var rlim = rlimit()
        let maxFd: Int32
        if getrlimit(RLIMIT_NOFILE, &rlim) == 0 && rlim.rlim_cur > 3 && rlim.rlim_cur < 65_536 {
            maxFd = Int32(rlim.rlim_cur)
        } else {
            maxFd = 1024
        }
        for fd in 3..<maxFd {
            _ = close(fd)
        }
    }

    private static func parseConfig(arguments: [String]) -> Config? {
        var dict: [String: String] = [:]
        var i = 0
        while i + 1 < arguments.count {
            let key = arguments[i]
            let val = arguments[i + 1]
            if key.hasPrefix("--") {
                dict[key] = val
                i += 2
            } else {
                i += 1
            }
        }
        guard let pidStr = dict["--old-pid"], let oldPid = Int32(pidStr),
              let target = dict["--target"],
              let staged = dict["--staged"],
              let running = dict["--running"],
              let staging = dict["--staging"],
              let pending = dict["--pending"],
              let rollback = dict["--rollback"],
              let version = dict["--version"] else {
            return nil
        }
        let targetURL = URL(fileURLWithPath: target, isDirectory: true)
        let stagedURL = URL(fileURLWithPath: staged, isDirectory: true)
        let runningURL = URL(fileURLWithPath: running, isDirectory: true)
        let stagingDir = URL(fileURLWithPath: staging, isDirectory: true)
        let pendingURL = URL(fileURLWithPath: pending, isDirectory: false)
        let rollbackURL = URL(fileURLWithPath: rollback, isDirectory: false)

        // Validate CLI paths stay inside expected NotchCat boundaries (M2).
        guard validateCLIPaths(
            targetURL: targetURL,
            stagedURL: stagedURL,
            stagingDir: stagingDir,
            pendingURL: pendingURL,
            rollbackURL: rollbackURL
        ) else {
            return nil
        }

        return Config(
            oldPid: oldPid,
            targetURL: targetURL,
            stagedURL: stagedURL,
            runningURL: runningURL,
            stagingDir: stagingDir,
            pendingURL: pendingURL,
            rollbackURL: rollbackURL,
            targetVersion: version
        )
    }

    static func validateCLIPaths(
        targetURL: URL,
        stagedURL: URL,
        stagingDir: URL,
        pendingURL: URL,
        rollbackURL: URL
    ) -> Bool {
        let supportPath = UpdateManager.appSupportDir.resolvingSymlinksInPath().path
        let supportPrefix = supportPath.hasSuffix("/") ? supportPath : supportPath + "/"
        let stagingBase = UpdateManager.stagingBaseDir.resolvingSymlinksInPath().path
        let stagingPrefix = stagingBase.hasSuffix("/") ? stagingBase : stagingBase + "/"

        guard targetURL.lastPathComponent == "NotchCat.app",
              stagedURL.lastPathComponent.hasPrefix(".NotchCat.app.new."),
              stagedURL.deletingLastPathComponent().resolvingSymlinksInPath().path ==
                targetURL.deletingLastPathComponent().resolvingSymlinksInPath().path,
              stagingDir.resolvingSymlinksInPath().path.hasPrefix(stagingPrefix),
              pendingURL.lastPathComponent == "pending.json",
              pendingURL.deletingLastPathComponent().resolvingSymlinksInPath().path == stagingBase,
              rollbackURL.lastPathComponent == "update-rollback.json",
              rollbackURL.resolvingSymlinksInPath().path.hasPrefix(supportPrefix) else {
            return false
        }
        return true
    }

    static func execute(config: Config) -> Bool {
        let fm = FileManager.default

        // 1. Wait for old instance to exit and release notchcat.lock
        if config.oldPid > 0 {
            if !waitForProcessExit(pid: config.oldPid, timeout: config.oldExitTimeoutSeconds) {
                try? fm.removeItem(at: config.stagedURL)
                try? fm.removeItem(at: config.pendingURL)
                try? fm.removeItem(at: config.stagingDir)
                return false
            }
        }

        // Load handshake metadata before swap
        guard let pendingData = try? Data(contentsOf: config.pendingURL),
              let pending = try? JSONDecoder().decode(PendingUpdateHandshake.self, from: pendingData) else {
            try? fm.removeItem(at: config.stagedURL)
            try? fm.removeItem(at: config.pendingURL)
            try? fm.removeItem(at: config.stagingDir)
            return false
        }

        // 2. Single-step APFS atomic swap (or first-install rename if target does not exist)
        let hadBackup = fm.fileExists(atPath: config.targetURL.path)
        var usedSwap = false
        var backupURL = config.stagedURL

        if hadBackup {
            if renamex_np(config.stagedURL.path, config.targetURL.path, UInt32(RENAME_SWAP)) == 0 {
                usedSwap = true
                backupURL = config.stagedURL
            } else if errno == ENOTSUP {
                let fallbackBackup = config.targetURL.deletingLastPathComponent()
                    .appendingPathComponent(".NotchCat.app.backup.\(UUID().uuidString)", isDirectory: true)
                guard rename(config.targetURL.path, fallbackBackup.path) == 0 else {
                    try? fm.removeItem(at: config.stagedURL)
                    try? fm.removeItem(at: config.pendingURL)
                    try? fm.removeItem(at: config.stagingDir)
                    return false
                }
                if rename(config.stagedURL.path, config.targetURL.path) != 0 {
                    _ = rename(fallbackBackup.path, config.targetURL.path)
                    writeRollbackNotice(to: config.rollbackURL, version: config.targetVersion, reason: "swap_failed")
                    _ = launchBundle(config.targetURL, using: config.launcher)
                    try? fm.removeItem(at: config.stagedURL)
                    try? fm.removeItem(at: config.pendingURL)
                    try? fm.removeItem(at: config.stagingDir)
                    return false
                }
                backupURL = fallbackBackup
            } else {
                writeRollbackNotice(to: config.rollbackURL, version: config.targetVersion, reason: "swap_failed")
                _ = launchBundle(config.targetURL, using: config.launcher)
                try? fm.removeItem(at: config.stagedURL)
                try? fm.removeItem(at: config.pendingURL)
                try? fm.removeItem(at: config.stagingDir)
                return false
            }
        } else {
            if rename(config.stagedURL.path, config.targetURL.path) != 0 {
                writeRollbackNotice(to: config.rollbackURL, version: config.targetVersion, reason: "install_failed")
                if fm.fileExists(atPath: config.runningURL.path) {
                    _ = launchBundle(config.runningURL, using: config.launcher)
                }
                try? fm.removeItem(at: config.stagedURL)
                try? fm.removeItem(at: config.pendingURL)
                try? fm.removeItem(at: config.stagingDir)
                return false
            }
        }

        // 3. Launch updated bundle in background (-g -n) and poll stagingDir/ready.json read-only (H1).
        let launchCode = launchBundle(config.targetURL, using: config.launcher)
        let readyURL = config.stagingDir.appendingPathComponent("ready.json", isDirectory: false)
        let targetExecPath = config.targetURL.appendingPathComponent("Contents/MacOS/NotchCat").resolvingSymlinksInPath().path
        var verifiedNewPid: pid_t? = nil

        func checkReadyHandshake() -> pid_t? {
            guard let data = try? Data(contentsOf: readyURL),
                  let ready = try? JSONDecoder().decode(ReadyUpdateHandshake.self, from: data),
                  ready.nonce == pending.nonce,
                  UpdateVersion.isEqual(ready.version, config.targetVersion),
                  ready.pid > 0 else {
                return nil
            }
            if config.launcher == nil {
                guard executablePath(for: ready.pid) == targetExecPath else {
                    return nil
                }
            }
            usleep(useconds_t(max(10_000, config.confirmDelaySeconds * 1_000_000)))
            if kill(ready.pid, 0) == 0 {
                if config.launcher == nil {
                    return executablePath(for: ready.pid) == targetExecPath ? ready.pid : nil
                }
                return ready.pid
            }
            return nil
        }

        if launchCode == 0 {
            let deadline = Date().addingTimeInterval(config.readyTimeoutSeconds)
            while Date() < deadline {
                if let pid = checkReadyHandshake() {
                    verifiedNewPid = pid
                    break
                }
                usleep(100_000) // 100 ms poll
            }
            if verifiedNewPid == nil, let pid = checkReadyHandshake() {
                verifiedNewPid = pid
            }
        }

        if verifiedNewPid != nil {
            if hadBackup {
                try? fm.removeItem(at: backupURL)
            }
            try? fm.removeItem(at: config.pendingURL)
            try? fm.removeItem(at: config.stagingDir)
            return true
        }

        // 4. Failure rollback: terminate any lingering new process by exact executable path
        terminateProcessesMatchingExecutablePath(targetExecPath)

        if hadBackup {
            var restored = false
            if usedSwap {
                if renamex_np(backupURL.path, config.targetURL.path, UInt32(RENAME_SWAP)) == 0 {
                    restored = true
                    try? fm.removeItem(at: backupURL)
                }
            } else {
                let failedAside = config.targetURL.deletingLastPathComponent()
                    .appendingPathComponent(".NotchCat.app.failed.\(UUID().uuidString)", isDirectory: true)
                if rename(config.targetURL.path, failedAside.path) == 0 {
                    if rename(backupURL.path, config.targetURL.path) == 0 {
                        restored = true
                        try? fm.removeItem(at: failedAside)
                    } else {
                        _ = rename(failedAside.path, config.targetURL.path)
                    }
                }
            }
            if restored {
                writeRollbackNotice(to: config.rollbackURL, version: config.targetVersion, reason: "launch_timeout")
                _ = launchBundle(config.targetURL, using: config.launcher)
            } else {
                // Never launch unverified broken bundle or delete backup on failed restore (H3).
                writeRollbackNotice(to: config.rollbackURL, version: config.targetVersion, reason: "rollback_failed")
            }
        } else {
            writeRollbackNotice(to: config.rollbackURL, version: config.targetVersion, reason: "launch_timeout")
            try? fm.removeItem(at: config.targetURL)
            if config.runningURL.path != config.targetURL.path,
               fm.fileExists(atPath: config.runningURL.path) {
                _ = launchBundle(config.runningURL, using: config.launcher)
            }
        }

        try? fm.removeItem(at: config.pendingURL)
        try? fm.removeItem(at: config.stagingDir)
        return false
    }

    private static func executablePath(for pid: pid_t) -> String? {
        let bufSize = Int(MAXPATHLEN) * 4
        var pathBuf = [CChar](repeating: 0, count: bufSize)
        let len = proc_pidpath(pid, &pathBuf, UInt32(bufSize))
        guard len > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: pathBuf)).resolvingSymlinksInPath().path
    }

    private static func waitForProcessExit(pid: pid_t, timeout: TimeInterval) -> Bool {
        let initialPath = executablePath(for: pid)
        let start = Date()
        var sentSigterm = false
        while true {
            let rc = kill(pid, 0)
            if rc != 0 && (errno == ESRCH || errno == EPERM) {
                return true
            }
            if let initialPath, let curPath = executablePath(for: pid), curPath != initialPath {
                return true
            }
            let elapsed = Date().timeIntervalSince(start)
            if elapsed >= timeout {
                return false
            }
            if elapsed >= 5.0 && !sentSigterm {
                sentSigterm = true
                if initialPath == nil || executablePath(for: pid) == initialPath {
                    _ = kill(pid, SIGTERM)
                }
            }
            usleep(50_000) // 50 ms
        }
    }

    private static func launchBundle(_ url: URL, using launcher: ((URL) -> Int32)?) -> Int32 {
        if let launcher {
            return launcher(url)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-g", "-n", url.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    private static func writeRollbackNotice(to url: URL, version: String, reason: String) {
        let notice = RollbackNotice(targetVersion: version, reason: reason)
        guard let data = try? JSONEncoder().encode(notice) else { return }
        let parent = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        _ = chmod(url.path, 0o600)
    }

    private static func terminateProcessesMatchingExecutablePath(_ execPath: String) {
        let expectedResolved = URL(fileURLWithPath: execPath).resolvingSymlinksInPath().path
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let actualCount = proc_listallpids(&pids, bytes)
        guard actualCount > 0 else { return }

        let selfPid = getpid()
        var matched: [pid_t] = []
        let limit = min(Int(actualCount), pids.count)

        for i in 0..<limit {
            let pid = pids[i]
            guard pid > 0, pid != selfPid else { continue }
            guard let resolved = executablePath(for: pid), resolved == expectedResolved else { continue }
            if kill(pid, SIGTERM) == 0 {
                matched.append(pid)
            }
        }

        guard !matched.isEmpty else { return }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if matched.allSatisfy({ pid in
                (kill(pid, 0) != 0 && errno == ESRCH) || executablePath(for: pid) != expectedResolved
            }) {
                return
            }
            usleep(50_000)
        }
        var killed: [pid_t] = []
        for pid in matched where kill(pid, 0) == 0 && executablePath(for: pid) == expectedResolved {
            if kill(pid, SIGKILL) == 0 {
                killed.append(pid)
            }
        }
        let killDeadline = Date().addingTimeInterval(0.5)
        while Date() < killDeadline && !killed.isEmpty {
            if killed.allSatisfy({ kill($0, 0) != 0 && errno == ESRCH }) {
                return
            }
            usleep(25_000)
        }
    }
}

import AppKit
import CFNetwork
import Foundation

/// User preference for which quota rolling window (`5h` vs `7d`) the primary HUD bar displays.
enum QuotaWindowPreference: String, CaseIterable {
    case fiveHour = "5h"
    case sevenDay = "7d"

    private static let defaultsKey = "NotchCatQuotaWindowPrefV1"

    static var saved: QuotaWindowPreference {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let pref = QuotaWindowPreference(rawValue: raw) {
                return pref
            }
            return .fiveHour
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    var menuTitle: String {
        switch self {
        case .fiveHour: return "5 小时额度"
        case .sevenDay: return "7 天额度"
        }
    }
}

/// Parsed live subscription quota snapshot returned by official `agy usage --json`.
struct AntigravityQuotaSample: Equatable, Codable {
    struct Bucket: Equatable, Codable {
        let id: String
        let groupName: String
        let window: String            // "5h" | "weekly" | ...
        let remainingFraction: Double // 0.0...1.0
        let resetTime: Date?

        var remainingPercent: Int {
            Int(max(0, min(100, (remainingFraction * 100.0).rounded())))
        }
    }

    var geminiFiveHour: Bucket?
    var geminiWeekly: Bucket?
    var thirdPartyFiveHour: Bucket?
    var thirdPartyWeekly: Bucket?
    var updatedAt: Date

    func primaryBucket(preferring window: QuotaWindowPreference) -> Bucket? {
        switch window {
        case .fiveHour:
            return geminiFiveHour ?? geminiWeekly ?? thirdPartyFiveHour ?? thirdPartyWeekly
        case .sevenDay:
            return geminiWeekly ?? geminiFiveHour ?? thirdPartyWeekly ?? thirdPartyFiveHour
        }
    }
}

/// Parsed live usage sample from Codex rollout `token_count` records or official `codex app-server`.
struct CodexUsageSample: Equatable {
    struct PlanWindow: Equatable {
        let usedPercent: Double      // 0...100
        let resetsAt: Date?
        let windowMinutes: Int?

        var remainingPercent: Int {
            Int(max(0, min(100, (100.0 - usedPercent).rounded())))
        }
    }

    var fiveHour: PlanWindow?
    var sevenDay: PlanWindow?
    var lastTurnTokens: Int?
    var totalSessionTokens: Int?
    var contextWindow: Int?
    var updatedAt: Date

    var contextRemainingRatio: Double? {
        guard let used = lastTurnTokens, let cap = contextWindow, cap > 0 else { return nil }
        return max(0.0, min(1.0, 1.0 - (Double(used) / Double(cap))))
    }
}

/// Unified visual payload rendered by `PixelQuotaBarView` inside the expanded card's top-right HUD.
struct AgentQuotaDisplay: Equatable {
    enum Tone: Equatable {
        case ok      // emerald green
        case info    // crisp sky cyan
        case accent  // soft lavender (AGY daily activity)
        case warn    // warm amber
        case danger  // coral red
        case muted   // slate gray
    }

    let badgeText: String
    let valueText: String
    let fillRatio: Double
    let blockCount: Int
    let tone: Tone
    let tooltip: String
}

/// Tracks real, verified local usage & quota telemetry without fabricating numbers:
/// - **Antigravity**: Official subscription 5h / weekly remaining quota via `agy usage --json`
///   (strictly throttled, proxy-propagated, zero workspace scan, gated by user network policy),
///   smoothly falling back to persisted local daily turn count & duration (`今日 N轮 · Xm`).
/// - **Codex**: Official 5h/7d remaining quota (via `token_count.rate_limits` or `codex app-server`
///   `account/rateLimits/read`), automatically falling back to real live context window remaining %
///   (`CTX %`) when using custom API providers.
final class AgentQuotaTracker {
    var onChange: (() -> Void)?
    /// Gate for any outbound CLI quota fetch (wired to user's zero-network / auto-check preference).
    var networkAllowed: () -> Bool = { true }

    private static let agyStatsKey = "NotchCatAgyDailyStatsV1"
    private static let agyQuotaCacheKey = "NotchCatAgyQuotaCacheV1"
    private static let agyQuotaCacheMaxAge: TimeInterval = 12 * 3600.0
    private static let appServerMinInterval: TimeInterval = 300.0
    private static let appServerAuthBackoff: TimeInterval = 900.0
    private static let agyMinInterval: TimeInterval = 300.0
    private static let agyPostTurnMinInterval: TimeInterval = 60.0
    private static let agyInitialErrorBackoff: TimeInterval = 15.0
    private static let agyCachedErrorBackoff: TimeInterval = 120.0
    private static let agyFetchTimeout: TimeInterval = 22.0

    private var codexUsage: CodexUsageSample?
    private var lastAppServerFetchAt: Date = .distantPast
    private var appServerAuthMissingAt: Date?
    private var appServerInFlight = false

    private var agyQuota: AntigravityQuotaSample?
    private var hasLiveAgyQuotaThisSession = false
    private var lastAgyFetchAt: Date = .distantPast
    private var agyErrorAt: Date?
    private var agyFetchInFlight = false

    private var agyDayKey: String
    private var agyTurnsToday: Int = 0
    private var agySecondsToday: Double = 0

    var preferredWindow: QuotaWindowPreference {
        didSet {
            guard preferredWindow != oldValue else { return }
            if persistStats {
                QuotaWindowPreference.saved = preferredWindow
            }
            onChange?()
        }
    }

    private let persistStats: Bool

    init(persistStats: Bool = true) {
        self.persistStats = persistStats
        self.agyDayKey = Self.todayKey()
        self.preferredWindow = persistStats ? QuotaWindowPreference.saved : .fiveHour
        if persistStats {
            loadAgyDailyStats()
            loadAgyQuotaCache()
        }
    }

    func updateCodexUsage(_ sample: CodexUsageSample) {
        // Merge so an app-server rateLimits sample never wipes rollout CTX info (and vice versa).
        var merged = codexUsage ?? sample
        if let v = sample.fiveHour { merged.fiveHour = v }
        if let v = sample.sevenDay { merged.sevenDay = v }
        if let v = sample.lastTurnTokens { merged.lastTurnTokens = v }
        if let v = sample.totalSessionTokens { merged.totalSessionTokens = v }
        if let v = sample.contextWindow { merged.contextWindow = v }
        merged.updatedAt = sample.updatedAt

        guard merged != codexUsage else { return }
        codexUsage = merged
        onChange?()
    }

    func recordAntigravityTurn(duration: TimeInterval?) {
        rolloverDayIfNeeded()
        agyTurnsToday += 1
        if let duration, duration > 0, duration < 86_400 {
            agySecondsToday += duration
        }
        if persistStats {
            saveAgyDailyStats()
        }
        onChange?()
    }

    func display(for source: AgentSource) -> AgentQuotaDisplay {
        rolloverDayIfNeeded()
        switch source {
        case .codex:
            return codexDisplay()
        case .antigravity:
            return antigravityDisplay()
        }
    }

    /// Returns the live remaining percentage for a specific rolling window (for right-click menu labels).
    func remainingPercent(for source: AgentSource, window: QuotaWindowPreference) -> Int? {
        switch source {
        case .antigravity:
            guard let q = agyQuota else { return nil }
            let bucket = (window == .fiveHour)
                ? (q.geminiFiveHour ?? q.thirdPartyFiveHour)
                : (q.geminiWeekly ?? q.thirdPartyWeekly)
            return bucket?.remainingPercent
        case .codex:
            guard let u = codexUsage else { return nil }
            let win = (window == .fiveHour) ? u.fiveHour : u.sevenDay
            return win?.remainingPercent
        }
    }

    func updateAntigravityQuota(_ sample: AntigravityQuotaSample) {
        hasLiveAgyQuotaThisSession = true
        let changed = (sample != agyQuota)
        agyQuota = sample
        if persistStats {
            saveAgyQuotaCache(sample)
        }
        if changed {
            onChange?()
        }
    }

    func isRefreshing(for source: AgentSource) -> Bool {
        switch source {
        case .antigravity: return agyFetchInFlight
        case .codex:       return appServerInFlight
        }
    }

    /// Triggers an immediate manual quota refresh (bypassing throttle & error backoff, still gated by `networkAllowed`).
    func refreshNow(for source: AgentSource) {
        switch source {
        case .antigravity:
            refreshAntigravityQuotaIfNeeded(forceRetry: true)
        case .codex:
            refreshCodexPlanQuotaIfNeeded(forceRetry: true)
        }
    }

    /// Opportunistically queries official `agy usage --json` in the background.
    /// - Strictly gated by `networkAllowed()` (zero outbound traffic when offline mode is enabled).
    /// - Propagates active macOS system proxy (`HTTP_PROXY`/`HTTPS_PROXY`/`socks5h://`) to prevent
    ///   proxy/DNS leakage from Go CLI child processes launched by a GUI app.
    /// - Runs in `NSTemporaryDirectory()` so `agy` never scans workspace files or sends repo context.
    func refreshAntigravityQuotaIfNeeded(afterTurn: Bool = false, forceRetry: Bool = false) {
        guard networkAllowed() else { return }
        guard !agyFetchInFlight else { return }
        let now = Date()
        if !forceRetry, let errAt = agyErrorAt {
            let backoff = hasLiveAgyQuotaThisSession ? Self.agyCachedErrorBackoff : Self.agyInitialErrorBackoff
            if now.timeIntervalSince(errAt) < backoff {
                return
            }
        }
        if !forceRetry {
            let minInterval: TimeInterval
            if !hasLiveAgyQuotaThisSession {
                // Before first live fetch succeeds after reboot, allow prompt retries on expand.
                minInterval = Self.agyInitialErrorBackoff
            } else {
                minInterval = afterTurn ? Self.agyPostTurnMinInterval : Self.agyMinInterval
            }
            if now.timeIntervalSince(lastAgyFetchAt) < minInterval {
                return
            }
        }
        guard let agyPath = Self.findAgyExecutable() else { return }

        agyFetchInFlight = true
        lastAgyFetchAt = now
        onChange?()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sample = Self.fetchAgyUsage(agyPath: agyPath)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.agyFetchInFlight = false
                if let sample {
                    self.agyErrorAt = nil
                    self.updateAntigravityQuota(sample)
                } else {
                    self.agyErrorAt = Date()
                    self.onChange?()
                }
            }
        }
    }

    /// Opportunistically queries official `codex app-server` `account/rateLimits/read` in the background
    /// (throttled, proxy-safe, gated by `networkAllowed()`, silent on custom providers).
    func refreshCodexPlanQuotaIfNeeded(forceRetry: Bool = false) {
        guard networkAllowed() else { return }
        guard !appServerInFlight else { return }
        let now = Date()
        if !forceRetry, let authFail = appServerAuthMissingAt, now.timeIntervalSince(authFail) < Self.appServerAuthBackoff {
            return
        }
        if !forceRetry, now.timeIntervalSince(lastAppServerFetchAt) < Self.appServerMinInterval {
            return
        }
        guard let codexPath = Self.findCodexExecutable() else { return }

        appServerInFlight = true
        lastAppServerFetchAt = now
        onChange?()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Self.fetchAppServerRateLimits(codexPath: codexPath)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.appServerInFlight = false
                switch result {
                case .success(let sample):
                    self.appServerAuthMissingAt = nil
                    self.updateCodexUsage(sample)
                case .authRequired:
                    self.appServerAuthMissingAt = Date()
                    self.onChange?()
                case .unavailable:
                    self.onChange?()
                }
            }
        }
    }

    // MARK: - Display Formatters

    private func codexDisplay() -> AgentQuotaDisplay {
        if let usage = codexUsage {
            // Priority 1: Official OpenAI ChatGPT / Codex 5h/7d remaining quota (respects user window pref)
            let chosen: (badge: String, window: CodexUsageSample.PlanWindow)?
            switch preferredWindow {
            case .fiveHour:
                if let w = usage.fiveHour { chosen = ("5h", w) }
                else if let w = usage.sevenDay { chosen = ("7d", w) }
                else { chosen = nil }
            case .sevenDay:
                if let w = usage.sevenDay { chosen = ("7d", w) }
                else if let w = usage.fiveHour { chosen = ("5h", w) }
                else { chosen = nil }
            }
            if let chosen {
                let remPct = chosen.window.remainingPercent
                let ratio = Double(remPct) / 100.0
                let tone: AgentQuotaDisplay.Tone
                if remPct >= 50 { tone = .ok }
                else if remPct >= 20 { tone = .warn }
                else { tone = .danger }

                var lines: [String] = []
                if let countdown = Self.formatResetCountdown(chosen.window.resetsAt) {
                    lines.append("重置倒计时：\(countdown)（\(chosen.badge)）")
                }
                if let w5 = usage.fiveHour {
                    lines.append("Codex 5h：剩 \(w5.remainingPercent)%\(Self.formatResetSuffix(w5.resetsAt))")
                }
                if let w7 = usage.sevenDay {
                    lines.append("Codex 7d：剩 \(w7.remainingPercent)%\(Self.formatResetSuffix(w7.resetsAt))")
                }
                if let used = usage.lastTurnTokens, let cap = usage.contextWindow, cap > 0 {
                    lines.append("上下文：\(Self.formatTokens(used)) / \(Self.formatTokens(cap))")
                }
                return AgentQuotaDisplay(
                    badgeText: chosen.badge,
                    valueText: "\(remPct)%",
                    fillRatio: ratio,
                    blockCount: 10,
                    tone: tone,
                    tooltip: lines.joined(separator: "\n")
                )
            }

            // Priority 2: Real live context window remaining % (works on custom API providers too!)
            if let ratio = usage.contextRemainingRatio,
               let used = usage.lastTurnTokens,
               let cap = usage.contextWindow {
                let remPct = Int((ratio * 100.0).rounded())
                let tone: AgentQuotaDisplay.Tone
                if remPct >= 40 { tone = .info }
                else if remPct >= 15 { tone = .warn }
                else { tone = .danger }

                var tip = "Codex 上下文剩余 \(remPct)%（已用 \(Self.formatTokens(used)) / \(Self.formatTokens(cap))"
                if let total = usage.totalSessionTokens {
                    tip += " · 本会话累计 \(Self.formatTokens(total)) tokens"
                }
                tip += "）"
                return AgentQuotaDisplay(
                    badgeText: "CTX",
                    valueText: "\(remPct)%",
                    fillRatio: ratio,
                    blockCount: 10,
                    tone: tone,
                    tooltip: tip
                )
            }
        }

        return AgentQuotaDisplay(
            badgeText: "CTX",
            valueText: "--%",
            fillRatio: 0,
            blockCount: 10,
            tone: .muted,
            tooltip: "Codex 暂无会话用量数据"
        )
    }

    private func antigravityDisplay() -> AgentQuotaDisplay {
        let turns = agyTurnsToday
        let durText = Self.formatShortDuration(agySecondsToday)

        if let quota = agyQuota, let primary = quota.primaryBucket(preferring: preferredWindow) {
            let remPct = primary.remainingPercent
            let ratio = max(0.0, min(1.0, primary.remainingFraction))
            let tone: AgentQuotaDisplay.Tone
            if remPct >= 50 { tone = .ok }
            else if remPct >= 20 { tone = .warn }
            else { tone = .danger }

            let badge = (primary.window == "5h") ? "5h" : "7d"

            var lines: [String] = []
            if let countdown = Self.formatResetCountdown(primary.resetTime) {
                lines.append("重置倒计时：\(countdown)（\(badge)）")
            }
            if let g5 = quota.geminiFiveHour {
                lines.append("Gemini 5h：剩 \(g5.remainingPercent)%\(Self.formatResetSuffix(g5.resetTime))")
            }
            if let gw = quota.geminiWeekly {
                lines.append("Gemini 7d：剩 \(gw.remainingPercent)%\(Self.formatResetSuffix(gw.resetTime))")
            }
            if let t5 = quota.thirdPartyFiveHour {
                lines.append("Claude/GPT 5h：剩 \(t5.remainingPercent)%\(Self.formatResetSuffix(t5.resetTime))")
            }
            if let tw = quota.thirdPartyWeekly {
                lines.append("Claude/GPT 7d：剩 \(tw.remainingPercent)%\(Self.formatResetSuffix(tw.resetTime))")
            }
            if turns > 0 {
                lines.append("今日对话：\(turns) 轮 · 累计 \(Self.formatLongDuration(agySecondsToday))")
            }
            if networkAllowed() {
                lines.append(agyFetchInFlight ? "正在刷新额度…" : "点击额度条立即刷新")
            }

            return AgentQuotaDisplay(
                badgeText: badge,
                valueText: "\(remPct)%",
                fillRatio: ratio,
                blockCount: 10,
                tone: tone,
                tooltip: lines.joined(separator: "\n")
            )
        }

        let value = turns > 0 ? "\(turns)轮 \(durText)" : "0轮"
        // Soft visual progress meter (caps nicely at 10 turns/day for full bar)
        let ratio = min(1.0, Double(turns) / 10.0)
        let tip = turns > 0
            ? "Antigravity 今日统计：已完成 \(turns) 轮 · 累计耗时 \(Self.formatLongDuration(agySecondsToday))"
            : "Antigravity 今日尚未完成对话"
        return AgentQuotaDisplay(
            badgeText: "今日",
            valueText: value,
            fillRatio: ratio,
            blockCount: 8,
            tone: turns > 0 ? .accent : .muted,
            tooltip: tip
        )
    }

    // MARK: - Official `agy usage --json` Quota Query

    static func parseAgyUsageJSON(_ data: Data, now: Date = Date()) -> AntigravityQuotaSample? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["status"] as? String)?.uppercased() == "SUCCESS",
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        var sample = AntigravityQuotaSample(updatedAt: now)
        var hasAny = false

        for group in groups {
            let groupName = (group["name"] as? String) ?? ""
            let lowerGroup = groupName.lowercased()
            let isGeminiGroup = lowerGroup.contains("gemini")
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

            for b in buckets {
                guard let fracNum = b["remaining_fraction"] as? NSNumber else { continue }
                let id = (b["id"] as? String) ?? ""
                let window = ((b["window"] as? String) ?? "").lowercased()
                let resetStr = b["reset_time"] as? String
                let resetDate = resetStr.flatMap { isoFrac.date(from: $0) ?? isoPlain.date(from: $0) }
                let bucket = AntigravityQuotaSample.Bucket(
                    id: id,
                    groupName: groupName,
                    window: window,
                    remainingFraction: max(0.0, min(1.0, fracNum.doubleValue)),
                    resetTime: resetDate
                )

                if id == "gemini-5h" || (isGeminiGroup && window == "5h") {
                    sample.geminiFiveHour = bucket
                    hasAny = true
                } else if id == "gemini-weekly" || (isGeminiGroup && window == "weekly") {
                    sample.geminiWeekly = bucket
                    hasAny = true
                } else if id == "3p-5h" || (!isGeminiGroup && window == "5h") {
                    sample.thirdPartyFiveHour = bucket
                    hasAny = true
                } else if id == "3p-weekly" || (!isGeminiGroup && window == "weekly") {
                    sample.thirdPartyWeekly = bucket
                    hasAny = true
                }
            }
        }

        return hasAny ? sample : nil
    }

    private static func findAgyExecutable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Builds a proxy-safe environment for child CLI processes launched from a GUI app:
    /// preserves any explicit `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY` env vars; otherwise propagates
    /// active macOS System Proxy settings (`CFNetworkCopySystemProxySettings`, using `socks5h://` so
    /// DNS resolution also stays inside SOCKS5 and never leaks direct queries).
    static func proxySafeEnvironment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        let proxyKeys = ["HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"]
        let hasExplicitProxy = proxyKeys.contains { !(env[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        guard !hasExplicitProxy,
              let sys = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return env
        }

        if (sys[kCFNetworkProxiesHTTPEnable as String] as? Int) == 1,
           let host = sys[kCFNetworkProxiesHTTPProxy as String] as? String, !host.isEmpty,
           let port = sys[kCFNetworkProxiesHTTPPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTP_PROXY"] = url
            env["http_proxy"] = url
        }

        if (sys[kCFNetworkProxiesHTTPSEnable as String] as? Int) == 1,
           let host = sys[kCFNetworkProxiesHTTPSProxy as String] as? String, !host.isEmpty,
           let port = sys[kCFNetworkProxiesHTTPSPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTPS_PROXY"] = url
            env["https_proxy"] = url
        }

        if (sys[kCFNetworkProxiesSOCKSEnable as String] as? Int) == 1,
           let host = sys[kCFNetworkProxiesSOCKSProxy as String] as? String, !host.isEmpty,
           let port = sys[kCFNetworkProxiesSOCKSPort as String] as? Int, port > 0 {
            // Use socks5h:// so DNS resolution is also proxied (zero DNS leak).
            let socksURL = "socks5h://\(host):\(port)"
            env["ALL_PROXY"] = socksURL
            env["all_proxy"] = socksURL
            if env["HTTPS_PROXY"] == nil {
                env["HTTPS_PROXY"] = socksURL
                env["https_proxy"] = socksURL
            }
            if env["HTTP_PROXY"] == nil {
                env["HTTP_PROXY"] = socksURL
                env["http_proxy"] = socksURL
            }
        }

        if let exceptions = sys[kCFNetworkProxiesExceptionsList as String] as? [String], !exceptions.isEmpty {
            let joined = exceptions.joined(separator: ",")
            if env["NO_PROXY"] == nil { env["NO_PROXY"] = joined }
            if env["no_proxy"] == nil { env["no_proxy"] = joined }
        }

        return env
    }

    private static func fetchAgyUsage(agyPath: String) -> AntigravityQuotaSample? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: agyPath)
        process.arguments = ["usage", "--json"]
        // Isolate cwd to temp dir so `agy` never scans workspace files or loads repo metadata.
        process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        process.environment = proxySafeEnvironment()
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }
        defer { if process.isRunning { process.terminate() } }

        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + agyFetchTimeout, execute: timeout)
        defer { timeout.cancel() }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { return nil }
        return parseAgyUsageJSON(data)
    }

    // MARK: - Rollout `token_count` Parser

    static func parseTokenCountPayload(_ payload: [String: Any], timestamp: Date = Date()) -> CodexUsageSample? {
        var sample = CodexUsageSample(updatedAt: timestamp)
        var hasAny = false

        if let rl = payload["rate_limits"] as? [String: Any] {
            for key in ["primary", "secondary"] {
                guard let w = rl[key] as? [String: Any],
                      let used = (w["used_percent"] as? Double) ?? (w["usedPercent"] as? Double) else { continue }
                let mins = (w["window_minutes"] as? Int) ?? (w["windowDurationMins"] as? Int)
                let resetRaw = (w["resets_at"] as? Double) ?? (w["resetsAt"] as? Double)
                let win = CodexUsageSample.PlanWindow(
                    usedPercent: max(0, min(100, used)),
                    resetsAt: resetRaw.map { Date(timeIntervalSince1970: $0) },
                    windowMinutes: mins
                )
                if let mins, mins <= 24 * 60 {
                    sample.fiveHour = win
                } else if key == "primary" && mins == nil {
                    sample.fiveHour = win
                } else {
                    sample.sevenDay = win
                }
                hasAny = true
            }
        }

        if let info = payload["info"] as? [String: Any] {
            if let cap = info["model_context_window"] as? Int, cap > 0 {
                sample.contextWindow = cap
                hasAny = true
            }
            if let last = info["last_token_usage"] as? [String: Any],
               let total = last["total_tokens"] as? Int {
                sample.lastTurnTokens = total
                hasAny = true
            }
            if let tot = info["total_token_usage"] as? [String: Any],
               let total = tot["total_tokens"] as? Int {
                sample.totalSessionTokens = total
                hasAny = true
            }
        }

        return hasAny ? sample : nil
    }

    // MARK: - Official `codex app-server` Rate Limits Query

    private enum FetchOutcome {
        case success(CodexUsageSample)
        case authRequired
        case unavailable
    }

    private static func findCodexExecutable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "\(home)/.local/bin/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func fetchAppServerRateLimits(codexPath: String) -> FetchOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: codexPath)
        process.arguments = ["app-server"]
        process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        process.environment = proxySafeEnvironment()
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .unavailable
        }
        defer { if process.isRunning { process.terminate() } }

        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5.0, execute: timeout)
        defer { timeout.cancel() }

        let reqs = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"notchcat","version":"1.3"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"account/rateLimits/read"}"#,
        ].joined(separator: "\n") + "\n"
        input.fileHandleForWriting.write(Data(reqs.utf8))

        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return .unavailable }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<nl])
                buffer.removeSubrange(buffer.startIndex...nl)
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      obj["id"] as? Int == 2 else { continue }
                if let err = obj["error"] as? [String: Any] {
                    let msg = (err["message"] as? String ?? "").lowercased()
                    return msg.contains("auth") ? .authRequired : .unavailable
                }
                if let result = obj["result"] as? [String: Any],
                   let limits = result["rateLimits"] as? [String: Any],
                   let sample = parseTokenCountPayload(["rate_limits": limits]) {
                    return .success(sample)
                }
                return .unavailable
            }
        }
    }

    // MARK: - Daily Stats Persistence & Formatting

    private static func todayKey() -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private func rolloverDayIfNeeded() {
        let today = Self.todayKey()
        if today != agyDayKey {
            agyDayKey = today
            agyTurnsToday = 0
            agySecondsToday = 0
            if persistStats { saveAgyDailyStats() }
        }
    }

    private func loadAgyDailyStats() {
        guard let dict = UserDefaults.standard.dictionary(forKey: Self.agyStatsKey),
              let savedDay = dict["day"] as? String,
              savedDay == agyDayKey else { return }
        agyTurnsToday = dict["turns"] as? Int ?? 0
        agySecondsToday = dict["seconds"] as? Double ?? 0
    }

    private func saveAgyDailyStats() {
        UserDefaults.standard.set([
            "day": agyDayKey,
            "turns": agyTurnsToday,
            "seconds": agySecondsToday,
        ], forKey: Self.agyStatsKey)
    }

    /// Persists ONLY non-sensitive numeric quota fractions & reset timestamps (zero emails/tokens)
    /// so restarting macOS/NotchCat displays the latest known quota immediately while refreshing.
    private func loadAgyQuotaCache() {
        guard let data = UserDefaults.standard.data(forKey: Self.agyQuotaCacheKey),
              let cached = try? JSONDecoder().decode(AntigravityQuotaSample.self, from: data),
              Date().timeIntervalSince(cached.updatedAt) < Self.agyQuotaCacheMaxAge else {
            return
        }
        agyQuota = cached
    }

    private func saveAgyQuotaCache(_ sample: AntigravityQuotaSample) {
        if let data = try? JSONEncoder().encode(sample) {
            UserDefaults.standard.set(data, forKey: Self.agyQuotaCacheKey)
        }
    }

    private static func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }

    private static func formatShortDuration(_ secs: Double) -> String {
        let total = Int(secs.rounded())
        if total < 60 { return "\(total)s" }
        let m = total / 60
        if m < 60 { return "\(m)m" }
        return "\(m / 60)h\(m % 60)m"
    }

    private static func formatLongDuration(_ secs: Double) -> String {
        let total = Int(secs.rounded())
        let m = total / 60
        let s = total % 60
        return m > 0 ? "\(m)m \(s)s" : "\(s)s"
    }

    /// Standalone friendly Chinese reset countdown (e.g. "4小时53分后重置" / "6天21小时后重置").
    static func formatResetCountdown(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let rem = Int(date.timeIntervalSince(now))
        if rem <= 0 { return "即将重置" }
        let days = rem / 86_400
        let hours = (rem % 86_400) / 3600
        let mins = (rem % 3600) / 60
        if days > 0 {
            return hours > 0 ? "\(days)天\(hours)小时后重置" : "\(days)天后重置"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours)小时\(mins)分后重置" : "\(hours)小时后重置"
        }
        return "\(max(1, mins))分钟后重置"
    }

    private static func formatResetSuffix(_ date: Date?) -> String {
        guard let countdown = formatResetCountdown(date) else { return "" }
        return "（\(countdown)）"
    }
}

/// Frameless, interactive monochrome pixel energy/quota bar sitting cleanly on `#000000`.
/// Clicking the bar immediately triggers a fresh quota fetch with a crisp 3-block comet shimmer,
/// while locked left/right text slots guarantee 0px track shift across `"9%"`, `"100%"`, and `"刷新中"`.
final class PixelQuotaBarView: NSView {
    struct TrackLayout: Equatable {
        let barLeft: CGFloat
        let barRight: CGFloat
        let blockW: CGFloat
        let gap: CGFloat
        let startX: CGFloat
        let totalBarW: CGFloat
    }

    private static let rollDuration: TimeInterval = 0.28
    private static let settleFlashDuration: TimeInterval = 0.20

    var onClick: (() -> Void)?
    var isRefreshing: Bool = false {
        didSet {
            if isRefreshing != oldValue {
                if isRefreshing {
                    PixelFont.registerIfNeeded()
                    let font = PixelFont.ofSize(11)
                    let baseW = ceil((_display.valueText as NSString).size(withAttributes: [.font: font]).width)
                    lockedRefreshRightSlotWidth = Self.effectiveRightSlotWidth(
                        blockCount: _display.blockCount,
                        baseValueWidth: baseW,
                        lockedRefreshRightSlotWidth: nil,
                        isRefreshing: false
                    )
                } else {
                    refreshPhase = 0
                    lockedRefreshRightSlotWidth = nil
                }
                needsDisplay = true
            }
        }
    }

    private var _display: AgentQuotaDisplay = AgentQuotaDisplay(
        badgeText: "今日",
        valueText: "0轮",
        fillRatio: 0,
        blockCount: 8,
        tone: .muted,
        tooltip: ""
    )
    private var hasInitializedDisplay = false

    var display: AgentQuotaDisplay {
        get { _display }
        set { applyDisplay(newValue, animated: false) }
    }

    private var isHovered = false
    private var isPressed = false
    private var refreshPhase: Double = 0
    private var lockedRefreshRightSlotWidth: CGFloat?

    // Percentage counting & fill interpolation state
    private var rollActive = false
    private var rollElapsed: TimeInterval = 0
    private var fromFillRatio: Double = 0
    private var targetFillRatio: Double = 0
    private var currentFillRatio: Double = 0
    private var fromPercent: Double?
    private var targetPercent: Int?
    private var currentPercent: Int?
    private var settleFlashLife: Double = 0

    var isAnimating: Bool {
        isRefreshing || rollActive || settleFlashLife > 0.001
    }

    var renderedFillRatio: Double {
        max(0.0, min(1.0, currentFillRatio))
    }

    var renderedRightText: String {
        if isRefreshing {
            return "刷新中"
        }
        if rollActive, let pct = currentPercent {
            return "\(pct)%"
        }
        return _display.valueText
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    static func parsePercentage(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("%") else { return nil }
        let digits = trimmed.dropLast()
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let val = Int(digits) else {
            return nil
        }
        return val
    }

    static func effectiveRightSlotWidth(
        blockCount: Int,
        baseValueWidth: CGFloat,
        lockedRefreshRightSlotWidth: CGFloat?,
        isRefreshing: Bool
    ) -> CGFloat {
        if blockCount >= 10 {
            // Fixed 40pt right slot accommodates "9%", "79%", "100%", "--%", and "刷新中" (33pt) with >= 6pt gap.
            return 40.0
        }
        if isRefreshing, let locked = lockedRefreshRightSlotWidth {
            return max(54.0, locked)
        }
        return max(54.0, ceil(baseValueWidth + 6.0))
    }

    static func computeTrackLayout(
        totalWidth: CGFloat,
        blockCount: Int,
        rightSlotWidth: CGFloat
    ) -> TrackLayout? {
        let w = floor(totalWidth)
        let count = max(4, blockCount)
        let barLeft: CGFloat = (count >= 10) ? 24.0 : 28.0
        let barRight: CGFloat = floor(w - rightSlotWidth)
        let availW = barRight - barLeft
        guard availW >= 24 else { return nil }

        let gap: CGFloat = 2.0
        let blockW = max(2.0, floor((availW - CGFloat(count - 1) * gap) / CGFloat(count)))
        let totalBarW = CGFloat(count) * blockW + CGFloat(count - 1) * gap
        let startX = barLeft + floor((availW - totalBarW) / 2.0)
        return TrackLayout(
            barLeft: barLeft,
            barRight: barRight,
            blockW: blockW,
            gap: gap,
            startX: startX,
            totalBarW: totalBarW
        )
    }

    func applyDisplay(
        _ newDisplay: AgentQuotaDisplay,
        animated: Bool,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    ) {
        let oldDisplay = _display
        if hasInitializedDisplay && newDisplay == oldDisplay {
            return
        }

        let oldVisiblePct: Int? = hasInitializedDisplay
            ? (rollActive ? currentPercent : Self.parsePercentage(oldDisplay.valueText))
            : nil
        let newPct = Self.parsePercentage(newDisplay.valueText)
        let clampedNewRatio = max(0.0, min(1.0, newDisplay.fillRatio))

        let shouldRoll = hasInitializedDisplay
            && animated
            && !reduceMotion
            && oldDisplay.blockCount >= 10
            && newDisplay.blockCount == oldDisplay.blockCount
            && oldVisiblePct != nil
            && newPct != nil
            && (oldVisiblePct != newPct || abs(currentFillRatio - clampedNewRatio) > 0.005)

        _display = newDisplay
        hasInitializedDisplay = true
        toolTip = newDisplay.tooltip

        if !isRefreshing {
            lockedRefreshRightSlotWidth = nil
        }

        if shouldRoll, let oldP = oldVisiblePct, let newP = newPct {
            fromFillRatio = currentFillRatio
            targetFillRatio = clampedNewRatio
            fromPercent = Double(oldP)
            targetPercent = newP
            currentPercent = oldP
            rollElapsed = 0
            rollActive = true
        } else {
            rollActive = false
            rollElapsed = 0
            fromFillRatio = clampedNewRatio
            targetFillRatio = clampedNewRatio
            currentFillRatio = clampedNewRatio
            fromPercent = newPct.map(Double.init)
            targetPercent = newPct
            currentPercent = newPct
            settleFlashLife = 0
        }
        needsDisplay = true
    }

    func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        needsDisplay = true
    }

    func stepRefreshAnim(dt: TimeInterval) {
        stepAnim(dt: dt)
    }

    func stepAnim(dt: TimeInterval) {
        var dirty = false
        if isRefreshing {
            refreshPhase += dt
            dirty = true
        }
        if rollActive {
            rollElapsed += dt
            let t = min(1.0, max(0.0, rollElapsed / Self.rollDuration))
            let eased = 1.0 - pow(1.0 - t, 3.0)
            currentFillRatio = fromFillRatio + (targetFillRatio - fromFillRatio) * eased
            if let fp = fromPercent, let tp = targetPercent {
                currentPercent = Int((fp + (Double(tp) - fp) * eased).rounded())
            }
            if t >= 1.0 {
                let excess = max(0.0, rollElapsed - Self.rollDuration)
                rollActive = false
                currentFillRatio = targetFillRatio
                currentPercent = targetPercent
                settleFlashLife = max(0.0, 1.0 - excess / Self.settleFlashDuration)
            }
            dirty = true
        } else if settleFlashLife > 0 {
            settleFlashLife = max(0.0, settleFlashLife - dt / Self.settleFlashDuration)
            dirty = true
        }
        if dirty {
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.insetBy(dx: -4, dy: -4).contains(local)
        isPressed = false
        needsDisplay = true
        if inside {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PixelFont.registerIfNeeded()

        let w = floor(bounds.width)
        let h = floor(bounds.height)
        guard w >= 90, h >= 14 else { return }

        // Restrained, notch-harmonized tones (zero garish neon against pure #000000)
        let (fillCol, hiCol, textTint): (NSColor, NSColor, NSColor)
        switch _display.tone {
        case .ok:
            fillCol  = NSColor(calibratedRed: 0.30, green: 0.78, blue: 0.50, alpha: 1.0)
            hiCol    = NSColor(calibratedRed: 0.54, green: 0.90, blue: 0.68, alpha: 1.0)
            textTint = NSColor(calibratedWhite: 0.78, alpha: 1.0)
        case .info:
            fillCol  = NSColor(calibratedWhite: 0.76, alpha: 1.0)
            hiCol    = NSColor(calibratedWhite: 0.94, alpha: 1.0)
            textTint = NSColor(calibratedWhite: 0.80, alpha: 1.0)
        case .accent:
            fillCol  = NSColor(calibratedWhite: 0.72, alpha: 1.0)
            hiCol    = NSColor(calibratedWhite: 0.92, alpha: 1.0)
            textTint = NSColor(calibratedWhite: 0.72, alpha: 1.0)
        case .warn:
            fillCol  = NSColor(calibratedRed: 0.95, green: 0.74, blue: 0.24, alpha: 1.0)
            hiCol    = NSColor(calibratedRed: 1.00, green: 0.88, blue: 0.50, alpha: 1.0)
            textTint = NSColor(calibratedRed: 0.98, green: 0.84, blue: 0.46, alpha: 1.0)
        case .danger:
            fillCol  = NSColor(calibratedRed: 0.92, green: 0.38, blue: 0.40, alpha: 1.0)
            hiCol    = NSColor(calibratedRed: 1.00, green: 0.62, blue: 0.64, alpha: 1.0)
            textTint = NSColor(calibratedRed: 0.98, green: 0.60, blue: 0.62, alpha: 1.0)
        case .muted:
            fillCol  = NSColor(calibratedWhite: 0.34, alpha: 1.0)
            hiCol    = NSColor(calibratedWhite: 0.46, alpha: 1.0)
            textTint = DarkPixelTheme.textMuted
        }

        let pressShiftY: CGFloat = isPressed ? -1.0 : 0.0
        let leftColor = isHovered ? NSColor(calibratedWhite: 0.74, alpha: 1.0) : DarkPixelTheme.textMuted
        let refreshBreath = CGFloat(0.72 + 0.24 * (0.5 + 0.5 * sin(refreshPhase * 6.0)))
        let rightColor = isRefreshing
            ? NSColor(calibratedWhite: refreshBreath, alpha: 1.0)
            : (isHovered ? .white : textTint)

        let labelFont = PixelFont.ofSize(11)

        // Left compact label ("5h" / "7d" / "CTX" / "今日") directly at x = 0
        let leftStr = NSAttributedString(string: _display.badgeText, attributes: [
            .font: labelFont,
            .foregroundColor: leftColor
        ])
        let leftSize = leftStr.size()
        leftStr.draw(at: NSPoint(x: 0, y: floor((h - leftSize.height) / 2.0) - 0.5 + pressShiftY))

        // Right value label ("79%" / "刷新中" / "1轮 27s") flush right inside a locked-width slot
        let shownRightText = renderedRightText
        let rightStr = NSAttributedString(string: shownRightText, attributes: [
            .font: labelFont,
            .foregroundColor: rightColor
        ])
        let rightSize = rightStr.size()
        let rightX = floor(w - rightSize.width)
        rightStr.draw(at: NSPoint(x: rightX, y: floor((h - rightSize.height) / 2.0) - 0.5 + pressShiftY))

        let baseValW = ceil((_display.valueText as NSString).size(withAttributes: [.font: labelFont]).width)
        let rightSlotW = Self.effectiveRightSlotWidth(
            blockCount: _display.blockCount,
            baseValueWidth: baseValW,
            lockedRefreshRightSlotWidth: lockedRefreshRightSlotWidth,
            isRefreshing: isRefreshing
        )
        guard let track = Self.computeTrackLayout(
            totalWidth: w,
            blockCount: _display.blockCount,
            rightSlotWidth: rightSlotW
        ) else { return }

        let count = max(4, _display.blockCount)
        let blockH: CGFloat = 6
        let blockY = floor((h - blockH) / 2.0) + pressShiftY
        let filled = Int((renderedFillRatio * Double(count)).rounded())
        let cometCycle = count + 3
        let cometHead = isRefreshing ? (Int(refreshPhase * 12.0) % cometCycle) : -10

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        for i in 0..<count {
            let bx = track.startX + CGFloat(i) * (track.blockW + track.gap)
            let rect = CGRect(x: bx, y: blockY, width: track.blockW, height: blockH)

            // 1. Underlying block silhouette (preserved even during refresh!)
            if i < filled {
                var baseCol = isHovered ? (fillCol.blended(withFraction: 0.14, of: .white) ?? fillCol) : fillCol
                var topHi = hiCol
                if isRefreshing {
                    baseCol = fillCol.blended(withFraction: 0.25, of: .black) ?? fillCol
                    topHi = hiCol.blended(withFraction: 0.30, of: .black) ?? hiCol
                } else if settleFlashLife > 0.001 && i == filled - 1 {
                    let f = CGFloat(settleFlashLife)
                    baseCol = baseCol.blended(withFraction: 0.55 * f, of: .white) ?? baseCol
                    topHi = topHi.blended(withFraction: 0.80 * f, of: .white) ?? .white
                }
                ctx.setFillColor(baseCol.cgColor)
                ctx.fill(rect)
                ctx.setFillColor(topHi.cgColor)
                ctx.fill(CGRect(x: bx, y: blockY + blockH - 1, width: track.blockW, height: 1))
            } else {
                let emptyWhite: CGFloat = isHovered ? 0.19 : 0.14
                ctx.setFillColor(NSColor(calibratedWhite: emptyWhite, alpha: 1.0).cgColor)
                ctx.fill(rect)
            }

            // 2. 3-block graded pixel shimmer comet gliding left -> right while refreshing
            if isRefreshing {
                let lag = cometHead - i
                if lag == 0 {
                    let crest = hiCol.blended(withFraction: 0.65, of: .white) ?? .white
                    ctx.setFillColor(crest.withAlphaComponent(0.90).cgColor)
                    ctx.fill(rect)
                    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.98).cgColor)
                    ctx.fill(CGRect(x: bx, y: blockY + blockH - 1, width: track.blockW, height: 1))
                } else if lag == 1 {
                    let mid = hiCol.blended(withFraction: 0.35, of: .white) ?? hiCol
                    ctx.setFillColor(mid.withAlphaComponent(0.50).cgColor)
                    ctx.fill(rect)
                } else if lag == 2 {
                    ctx.setFillColor(hiCol.withAlphaComponent(0.22).cgColor)
                    ctx.fill(rect)
                }
            }
        }
        ctx.restoreGState()
    }
}

/// Custom dark-pixel floating HUD tooltip for `.nonactivatingPanel` windows (where native AppKit
/// `NSView.toolTip` is suppressed because NotchCat is a non-activating background accessory app).
final class PixelQuotaTooltipPanel {
    private final class ContentView: NSView {
        var lines: [String] = [] {
            didSet { needsDisplay = true }
        }
        var activePrefix: String = "" {
            didSet { needsDisplay = true }
        }

        override var isOpaque: Bool { false }

        static func measure(lines: [String]) -> NSSize {
            PixelFont.registerIfNeeded()
            let font = PixelFont.ofSize(11)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            var maxW: CGFloat = 0
            for line in lines {
                let w = ceil((line as NSString).size(withAttributes: attrs).width)
                if w > maxW { maxW = w }
            }
            let padX: CGFloat = 10
            let padY: CGFloat = 8
            let lineH: CGFloat = 15
            let gapY: CGFloat = 2
            let totalH = padY * 2 + CGFloat(lines.count) * lineH + CGFloat(max(0, lines.count - 1)) * gapY
            return NSSize(width: max(120, maxW + padX * 2), height: max(30, totalH))
        }

        override func draw(_ dirtyRect: NSRect) {
            PixelFont.registerIfNeeded()
            DarkPixelTheme.drawSteppedBox(
                in: bounds,
                pixelRadius: 5,
                fill: NSColor(calibratedWhite: 0.075, alpha: 0.98),
                border: NSColor(calibratedWhite: 0.24, alpha: 1.0),
                topHighlight: NSColor(calibratedWhite: 0.16, alpha: 1.0),
                bottomShade: NSColor(calibratedWhite: 0.025, alpha: 1.0),
                showRivets: false
            )

            let font = PixelFont.ofSize(11)
            let padX: CGFloat = 10
            let padY: CGFloat = 8
            let lineH: CGFloat = 15
            let gapY: CGFloat = 2
            let totalCount = lines.count

            for (idx, line) in lines.enumerated() {
                let isResetHeader = line.hasPrefix("重置倒计时：")
                let isDaily = line.hasPrefix("今日") || line.hasPrefix("上下文") || line.hasPrefix("点击额度条") || line.hasPrefix("正在刷新")
                let isActive = !activePrefix.isEmpty && line.contains(activePrefix) && !isResetHeader && idx <= 2
                let color: NSColor
                if isResetHeader {
                    color = NSColor(calibratedRed: 0.99, green: 0.84, blue: 0.44, alpha: 1.0)
                } else if isActive {
                    color = NSColor(calibratedWhite: 0.96, alpha: 1.0)
                } else if isDaily {
                    color = NSColor(calibratedWhite: 0.58, alpha: 1.0)
                } else {
                    color = NSColor(calibratedWhite: 0.80, alpha: 1.0)
                }
                let attr = NSAttributedString(string: line, attributes: [
                    .font: font,
                    .foregroundColor: color,
                ])
                let sz = attr.size()
                // Non-flipped Y: index 0 is top line
                let topFromTop = padY + CGFloat(idx) * (lineH + gapY)
                let y = floor(bounds.height - topFromTop - lineH + (lineH - sz.height) / 2.0)
                attr.draw(at: NSPoint(x: padX, y: y))
            }
            _ = totalCount
        }
    }

    private let panel: NSPanel
    private let contentView = ContentView()
    private var showWork: DispatchWorkItem?
    private var isHovered = false
    private var isVisible = false
    private var lastText: String = ""
    private var lastAnchorRect: NSRect = .zero

    init() {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.isFloatingPanel = true
        p.worksWhenModal = true
        p.ignoresMouseEvents = true
        p.animationBehavior = .none
        p.hidesOnDeactivate = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = contentView
        self.panel = p
    }

    func update(hovered: Bool, text: String, activeBadge: String, anchorScreenRect: NSRect) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hovered, !trimmed.isEmpty else {
            hide()
            return
        }

        lastAnchorRect = anchorScreenRect
        contentView.activePrefix = activeBadge

        if isVisible {
            if trimmed != lastText {
                lastText = trimmed
                layoutAndPresent(text: trimmed, anchorScreenRect: anchorScreenRect, animate: false)
            }
            return
        }

        if isHovered && trimmed == lastText {
            return
        }
        isHovered = true
        lastText = trimmed
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isHovered else { return }
            self.layoutAndPresent(text: self.lastText, anchorScreenRect: self.lastAnchorRect, animate: true)
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    func hide() {
        showWork?.cancel()
        showWork = nil
        isHovered = false
        guard isVisible else { return }
        isVisible = false
        panel.orderOut(nil)
    }

    private func layoutAndPresent(text: String, anchorScreenRect: NSRect, animate: Bool) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard !lines.isEmpty else {
            hide()
            return
        }
        let size = ContentView.measure(lines: lines)
        contentView.lines = lines
        contentView.frame = NSRect(origin: .zero, size: size)

        // Position cleanly directly below the quota bar, clamped inside the active screen
        var x = floor(anchorScreenRect.midX - size.width / 2.0)
        var y = floor(anchorScreenRect.minY - size.height - 6.0)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY)) }) ?? NSScreen.main {
            let vf = screen.visibleFrame
            x = max(vf.minX + 8, min(vf.maxX - size.width - 8, x))
            if y < vf.minY + 8 {
                y = floor(anchorScreenRect.maxY + 6.0)
            }
        }

        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        isVisible = true
        if animate {
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        }
    }
}

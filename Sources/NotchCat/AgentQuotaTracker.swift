import AppKit
import Foundation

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
/// - **Codex**: Official 5h/7d remaining quota (via `token_count.rate_limits` or `codex app-server`
///   `account/rateLimits/read`), automatically falling back to real live context window remaining %
///   (`CTX %`) when using custom API providers.
/// - **Antigravity**: Persisted local daily turn count & cumulative active duration (`今日 N轮 · Xm`).
final class AgentQuotaTracker {
    var onChange: (() -> Void)?

    private static let agyStatsKey = "NotchCatAgyDailyStatsV1"
    private static let appServerMinInterval: TimeInterval = 300.0
    private static let appServerAuthBackoff: TimeInterval = 900.0

    private var codexUsage: CodexUsageSample?
    private var lastAppServerFetchAt: Date = .distantPast
    private var appServerAuthMissingAt: Date?
    private var appServerInFlight = false

    private var agyDayKey: String
    private var agyTurnsToday: Int = 0
    private var agySecondsToday: Double = 0

    private let persistStats: Bool

    init(persistStats: Bool = true) {
        self.persistStats = persistStats
        self.agyDayKey = Self.todayKey()
        if persistStats {
            loadAgyDailyStats()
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

    /// Opportunistically queries official `codex app-server` `account/rateLimits/read` in the background
    /// (throttled and silent on custom providers that don't use OpenAI account auth).
    func refreshCodexPlanQuotaIfNeeded() {
        guard !appServerInFlight else { return }
        let now = Date()
        if let authFail = appServerAuthMissingAt, now.timeIntervalSince(authFail) < Self.appServerAuthBackoff {
            return
        }
        if now.timeIntervalSince(lastAppServerFetchAt) < Self.appServerMinInterval {
            return
        }
        guard let codexPath = Self.findCodexExecutable() else { return }

        appServerInFlight = true
        lastAppServerFetchAt = now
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
                case .unavailable:
                    break
                }
            }
        }
    }

    // MARK: - Display Formatters

    private func codexDisplay() -> AgentQuotaDisplay {
        if let usage = codexUsage {
            // Priority 1: Official OpenAI ChatGPT / Codex 5h/7d remaining quota
            if let fiveH = usage.fiveHour ?? usage.sevenDay {
                let isFive = (usage.fiveHour != nil)
                let remPct = fiveH.remainingPercent
                let ratio = Double(remPct) / 100.0
                let tone: AgentQuotaDisplay.Tone
                if remPct >= 50 { tone = .ok }
                else if remPct >= 20 { tone = .warn }
                else { tone = .danger }

                var tipParts: [String] = []
                if let w5 = usage.fiveHour {
                    tipParts.append("5h 剩余 \(w5.remainingPercent)%\(Self.formatResetSuffix(w5.resetsAt))")
                }
                if let w7 = usage.sevenDay {
                    tipParts.append("7d 剩余 \(w7.remainingPercent)%\(Self.formatResetSuffix(w7.resetsAt))")
                }
                if let used = usage.lastTurnTokens, let cap = usage.contextWindow, cap > 0 {
                    tipParts.append("上下文 \(Self.formatTokens(used))/\(Self.formatTokens(cap))")
                }
                return AgentQuotaDisplay(
                    badgeText: isFive ? "5h" : "7d",
                    valueText: "\(remPct)%",
                    fillRatio: ratio,
                    blockCount: 10,
                    tone: tone,
                    tooltip: "Codex 额度：" + tipParts.joined(separator: " · ")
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

    private static func formatResetSuffix(_ date: Date?) -> String {
        guard let date else { return "" }
        let rem = max(0, Int(date.timeIntervalSinceNow))
        if rem <= 0 { return "" }
        let h = rem / 3600
        let m = (rem % 3600) / 60
        if h >= 24 { return "（\(h / 24)d\(h % 24)h 后重置）" }
        if h > 0 { return "（\(h)h\(m)m 后重置）" }
        return "（\(max(1, m))m 后重置）"
    }
}

/// Frameless, notch-native monochrome pixel energy/quota bar sitting cleanly on `#000000`.
final class PixelQuotaBarView: NSView {
    var display: AgentQuotaDisplay = AgentQuotaDisplay(
        badgeText: "今日",
        valueText: "0轮",
        fillRatio: 0,
        blockCount: 8,
        tone: .muted,
        tooltip: ""
    ) {
        didSet {
            if display != oldValue {
                toolTip = display.tooltip
                needsDisplay = true
            }
        }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PixelFont.registerIfNeeded()

        let w = floor(bounds.width)
        let h = floor(bounds.height)
        guard w >= 90, h >= 14 else { return }

        // Restrained, notch-harmonized tones (zero garish neon against pure #000000)
        let (fillCol, hiCol, textTint): (NSColor, NSColor, NSColor)
        switch display.tone {
        case .ok:
            fillCol  = NSColor(calibratedRed: 0.30, green: 0.78, blue: 0.50, alpha: 1.0)
            hiCol    = NSColor(calibratedRed: 0.54, green: 0.90, blue: 0.68, alpha: 1.0)
            textTint = NSColor(calibratedWhite: 0.78, alpha: 1.0)
        case .info:
            fillCol  = NSColor(calibratedWhite: 0.76, alpha: 1.0)
            hiCol    = NSColor(calibratedWhite: 0.94, alpha: 1.0)
            textTint = NSColor(calibratedWhite: 0.80, alpha: 1.0)
        case .accent:
            // Calm monochrome silver-white blocks for AGY daily count (never clashes with black notch!)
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

        // Left compact label ("5h" / "CTX" / "今日") directly on #000000
        let labelFont = PixelFont.ofSize(11)
        let leftStr = NSAttributedString(string: display.badgeText, attributes: [
            .font: labelFont,
            .foregroundColor: DarkPixelTheme.textMuted
        ])
        let leftSize = leftStr.size()
        leftStr.draw(at: NSPoint(x: 0, y: floor((h - leftSize.height) / 2.0) - 0.5))

        // Right value label ("84%" / "1轮 27s") flush right
        let rightStr = NSAttributedString(string: display.valueText, attributes: [
            .font: labelFont,
            .foregroundColor: textTint
        ])
        let rightSize = rightStr.size()
        let rightX = floor(w - rightSize.width)
        rightStr.draw(at: NSPoint(x: rightX, y: floor((h - rightSize.height) / 2.0) - 0.5))

        // Sleek frameless pixel block track in the center
        let barLeft = ceil(leftSize.width + 6)
        let barRight = floor(rightX - 6)
        let availW = barRight - barLeft
        guard availW >= 24 else { return }

        let count = max(4, display.blockCount)
        let gap: CGFloat = 2
        let blockW = max(2, floor((availW - CGFloat(count - 1) * gap) / CGFloat(count)))
        let totalBarW = CGFloat(count) * blockW + CGFloat(count - 1) * gap
        let startX = barLeft + floor((availW - totalBarW) / 2.0)
        let blockH: CGFloat = 6
        let blockY = floor((h - blockH) / 2.0)
        let filled = Int((max(0, min(1, display.fillRatio)) * Double(count)).rounded())

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        for i in 0..<count {
            let bx = startX + CGFloat(i) * (blockW + gap)
            let rect = CGRect(x: bx, y: blockY, width: blockW, height: blockH)
            if i < filled {
                ctx.setFillColor(fillCol.cgColor)
                ctx.fill(rect)
                ctx.setFillColor(hiCol.cgColor)
                ctx.fill(CGRect(x: bx, y: blockY + blockH - 1, width: blockW, height: 1))
            } else {
                ctx.setFillColor(NSColor(calibratedWhite: 0.14, alpha: 1.0).cgColor)
                ctx.fill(rect)
            }
        }
        ctx.restoreGState()
    }
}

import AppKit

enum AgentSource: String, CaseIterable, Equatable {
    case antigravity
    case codex

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex:       return "ChatGPT / Codex"
        }
    }

    var shortLabel: String {
        switch self {
        case .antigravity: return "AGY"
        case .codex:       return "Codex"
        }
    }

    var openButtonTitle: String {
        switch self {
        case .antigravity: return "打开 Antigravity"
        case .codex:       return "打开 ChatGPT"
        }
    }

    var appBundleId: String {
        switch self {
        case .antigravity: return "com.google.antigravity"
        case .codex:       return "com.openai.codex"
        }
    }

    func resolveAppURL() -> URL? {
        // Prefer the bundle URL of the currently running app so we bring the active session forward
        // when both ChatGPT.app and Codex.app share bundle ID com.openai.codex.
        if let running = NSWorkspace.shared.runningApplications.first(where: { !$0.isTerminated && $0.bundleIdentifier == appBundleId }),
           let url = running.bundleURL {
            return url
        }
        if let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleId) {
            return resolved
        }
        if self == .codex {
            for path in ["/Applications/ChatGPT.app", "/Applications/Codex.app"] where FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static func isRunningOnSystem(_ source: AgentSource) -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard !app.isTerminated else { return false }
            return app.bundleIdentifier == source.appBundleId
        }
    }
}

enum AgentSelectionMode: Equatable {
    case auto
    case manual(AgentSource)

    static let defaultsKey = "NotchCatAgentSelectionMode"

    var rawStorageValue: String {
        switch self {
        case .auto:              return "auto"
        case .manual(let src):   return src.rawValue
        }
    }

    static func from(rawValue: String?) -> AgentSelectionMode {
        switch rawValue {
        case "antigravity": return .manual(.antigravity)
        case "codex", "chatgpt": return .manual(.codex)
        default: return .auto
        }
    }

    static var saved: AgentSelectionMode {
        get { from(rawValue: UserDefaults.standard.string(forKey: defaultsKey)) }
        set { UserDefaults.standard.set(newValue.rawStorageValue, forKey: defaultsKey) }
    }
}

enum CatSessionState: Equatable {
    case idle
    case thinking
    case working
    case done
    case error

    var label: String {
        switch self {
        case .idle: return "休息中"
        case .thinking: return "思考中"
        case .working: return "干活中"
        case .done: return "完成"
        case .error: return "出错"
        }
    }

    var isBusy: Bool {
        self == .thinking || self == .working
    }

    var isTerminal: Bool {
        self == .done || self == .error
    }
}

struct SessionSnapshot: Equatable {
    let activeSource: AgentSource
    let selectionMode: AgentSelectionMode
    let state: CatSessionState
    let lastTool: String?
    let turnStartedAt: Date?
    let lastTurnDuration: TimeInterval?

    init(
        activeSource: AgentSource = .antigravity,
        selectionMode: AgentSelectionMode = .auto,
        state: CatSessionState,
        lastTool: String?,
        turnStartedAt: Date?,
        lastTurnDuration: TimeInterval?
    ) {
        self.activeSource = activeSource
        self.selectionMode = selectionMode
        self.state = state
        self.lastTool = lastTool
        self.turnStartedAt = turnStartedAt
        self.lastTurnDuration = lastTurnDuration
    }
}

final class SessionStateStore {
    private static let terminalHoldSeconds: TimeInterval = 5.0
    private static let staleTimeoutSeconds: TimeInterval = 600.0

    private final class AgentChannel {
        let source: AgentSource
        var state: CatSessionState = .idle
        var activeConversationId: String?
        var lastTool: String?
        var turnStartedAt: Date?
        var lastTurnDuration: TimeInterval?
        var lastEventAt: Date?
        var generation: Int = 0
        var terminalResetWork: DispatchWorkItem?
        var staleWork: DispatchWorkItem?

        init(source: AgentSource) {
            self.source = source
        }

        func bumpAndCancelTimers() {
            generation &+= 1
            terminalResetWork?.cancel()
            terminalResetWork = nil
            staleWork?.cancel()
            staleWork = nil
        }

        func reset() {
            bumpAndCancelTimers()
            state = .idle
            activeConversationId = nil
            lastTool = nil
            turnStartedAt = nil
            lastTurnDuration = nil
            lastEventAt = nil
        }

        func shouldIgnoreSecondaryConversation(_ convId: String?) -> Bool {
            guard state.isBusy else { return false }
            guard let convId, let active = activeConversationId else { return false }
            return convId != active
        }
    }

    var onChange: ((SessionSnapshot) -> Void)?
    var isAgentRunning: (AgentSource) -> Bool

    private let persistSelection: Bool
    private var channels: [AgentSource: AgentChannel] = [
        .antigravity: AgentChannel(source: .antigravity),
        .codex: AgentChannel(source: .codex),
    ]
    private(set) var selectionMode: AgentSelectionMode
    /// Tracks recent authoritative hook timestamps per (source, session) so delayed rollout watcher polls
    /// cannot overwrite or duplicate live hook transitions.
    private var hookSessionLastSeen: [String: Date] = [:]
    private var lastHookEventAt: [AgentSource: Date] = [:]
    private static let hookAuthorityWindowSeconds: TimeInterval = 120.0
    private var wakeObserver: NSObjectProtocol?

    init(
        selectionMode: AgentSelectionMode? = nil,
        persistSelection: Bool = true,
        isAgentRunning: @escaping (AgentSource) -> Bool = AgentSource.isRunningOnSystem
    ) {
        self.persistSelection = persistSelection
        self.selectionMode = selectionMode ?? AgentSelectionMode.saved
        self.isAgentRunning = isAgentRunning
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.checkStaleAfterWake()
        }
    }

    var activeSource: AgentSource {
        resolveActiveSource()
    }

    var state: CatSessionState {
        channel(for: resolveActiveSource()).state
    }

    var lastTool: String? {
        channel(for: resolveActiveSource()).lastTool
    }

    var turnStartedAt: Date? {
        channel(for: resolveActiveSource()).turnStartedAt
    }

    var lastTurnDuration: TimeInterval? {
        channel(for: resolveActiveSource()).lastTurnDuration
    }

    var snapshot: SessionSnapshot {
        let src = resolveActiveSource()
        let ch = channel(for: src)
        return SessionSnapshot(
            activeSource: src,
            selectionMode: selectionMode,
            state: ch.state,
            lastTool: ch.lastTool,
            turnStartedAt: ch.turnStartedAt,
            lastTurnDuration: ch.lastTurnDuration
        )
    }

    func channelState(for source: AgentSource) -> CatSessionState {
        channel(for: source).state
    }

    func setSelectionMode(_ mode: AgentSelectionMode) {
        guard selectionMode != mode else { return }
        selectionMode = mode
        if persistSelection {
            AgentSelectionMode.saved = mode
        }
        emitChange()
    }

    func handlePayload(_ data: Data, now: Date = Date()) {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawEvent = Self.extractEventName(from: json) else {
            return
        }

        let canonical = Self.normalizeEventName(rawEvent)
        let source = Self.detectSource(from: json)
        let isRollout = (json["notchcat_transport"] as? String) == "rollout"
        let convId = Self.extractConversationId(from: json)

        // Reconcile Codex hook events with rollout watcher events:
        // authoritative hooks always take precedence over delayed rollout polling.
        if source == .codex {
            if isRollout {
                if let convId, let seen = hookSessionLastSeen[convId],
                   now.timeIntervalSince(seen) < Self.hookAuthorityWindowSeconds {
                    return
                }
                if let lastHook = lastHookEventAt[.codex],
                   now.timeIntervalSince(lastHook) < 10.0 {
                    return
                }
            } else {
                lastHookEventAt[.codex] = now
                if let convId {
                    hookSessionLastSeen[convId] = now
                    if hookSessionLastSeen.count > 64 {
                        hookSessionLastSeen = hookSessionLastSeen.filter {
                            now.timeIntervalSince($0.value) < Self.hookAuthorityWindowSeconds * 2
                        }
                    }
                }
            }
        }

        let ch = channel(for: source)

        switch canonical {
        case "SessionStart":
            if ch.state == .idle, let convId {
                ch.activeConversationId = convId
            }
            return

        case "PreInvocation", "UserPromptSubmit", "PreModelRequest":
            let isNewTurn = (ch.state == .idle || ch.state.isTerminal)
                || (convId != nil && convId != ch.activeConversationId)
            if isNewTurn {
                ch.turnStartedAt = now
                ch.lastTool = nil
                ch.lastTurnDuration = nil
            }
            if let convId {
                ch.activeConversationId = convId
            }
            ch.state = .thinking
            ch.lastEventAt = now
            ch.bumpAndCancelTimers()
            scheduleStaleReset(for: ch)
            emitChange()

        case "PermissionRequest":
            if ch.shouldIgnoreSecondaryConversation(convId) { return }
            if let convId, ch.activeConversationId == nil {
                ch.activeConversationId = convId
            }
            ch.lastTool = Self.extractToolName(from: json) ?? "等待授权"
            if ch.turnStartedAt == nil {
                ch.turnStartedAt = now
            }
            ch.state = .working
            ch.lastEventAt = now
            ch.bumpAndCancelTimers()
            scheduleStaleReset(for: ch)
            emitChange()

        case "PreToolUse", "PostToolUse", "PostToolUseFailure", "PostInvocation", "PostModelRequest", "SubagentStart", "SubagentStop":
            if ch.shouldIgnoreSecondaryConversation(convId) { return }
            if let convId, ch.activeConversationId == nil {
                ch.activeConversationId = convId
            }
            if let name = Self.extractToolName(from: json) {
                let isHousekeeping = (name == "update_focus" || name == "update_steps")
                if !isHousekeeping || ch.lastTool == nil {
                    ch.lastTool = name
                }
            }
            if ch.turnStartedAt == nil {
                ch.turnStartedAt = now
            }
            ch.state = .working
            ch.lastEventAt = now
            ch.bumpAndCancelTimers()
            scheduleStaleReset(for: ch)
            emitChange()

        case "Stop":
            if ch.shouldIgnoreSecondaryConversation(convId) { return }
            let isError = Self.detectError(in: json)
            if let started = ch.turnStartedAt {
                ch.lastTurnDuration = max(0, now.timeIntervalSince(started))
            }
            ch.turnStartedAt = nil
            ch.state = isError ? .error : .done
            ch.lastEventAt = now
            ch.bumpAndCancelTimers()
            scheduleTerminalReset(for: ch)
            emitChange()

        case "StopFailure":
            if ch.shouldIgnoreSecondaryConversation(convId) { return }
            if let started = ch.turnStartedAt {
                ch.lastTurnDuration = max(0, now.timeIntervalSince(started))
            }
            ch.turnStartedAt = nil
            ch.state = .error
            ch.lastEventAt = now
            ch.bumpAndCancelTimers()
            scheduleTerminalReset(for: ch)
            emitChange()

        case "Interrupt":
            // Match Coucou HookServer.swift: user stopped the turn -> return to idle cleanly (not error).
            if ch.shouldIgnoreSecondaryConversation(convId) { return }
            if ch.state != .idle {
                ch.reset()
                emitChange()
            }

        case "SessionEnd":
            if ch.shouldIgnoreSecondaryConversation(convId) { return }
            if ch.state != .idle {
                ch.reset()
                emitChange()
            }

        default:
            return
        }
    }

    func resetToIdle() {
        switch selectionMode {
        case .manual(let src):
            channel(for: src).reset()
        case .auto:
            for ch in channels.values {
                ch.reset()
            }
        }
        emitChange()
    }

    func shutdown() {
        for ch in channels.values {
            ch.bumpAndCancelTimers()
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    private func channel(for source: AgentSource) -> AgentChannel {
        if let existing = channels[source] { return existing }
        let created = AgentChannel(source: source)
        channels[source] = created
        return created
    }

    private func resolveActiveSource() -> AgentSource {
        if case .manual(let preferred) = selectionMode {
            return preferred
        }

        let agy = channel(for: .antigravity)
        let cdx = channel(for: .codex)

        // 1. Prioritize whichever agent is currently working / thinking.
        if agy.state.isBusy != cdx.state.isBusy {
            return agy.state.isBusy ? .antigravity : .codex
        }
        if agy.state.isBusy && cdx.state.isBusy {
            return mostRecentSource(agy, cdx)
        }

        // 2. Next, prefer whichever agent is holding a recent done/error badge.
        if agy.state.isTerminal != cdx.state.isTerminal {
            return agy.state.isTerminal ? .antigravity : .codex
        }
        if agy.state.isTerminal && cdx.state.isTerminal {
            return mostRecentSource(agy, cdx)
        }

        // 3. When both are idle, prefer whichever app is open; if tied, most recent event.
        let agyRunning = isAgentRunning(.antigravity)
        let cdxRunning = isAgentRunning(.codex)
        if agyRunning != cdxRunning {
            return agyRunning ? .antigravity : .codex
        }
        return mostRecentSource(agy, cdx)
    }

    private func mostRecentSource(_ a: AgentChannel, _ b: AgentChannel) -> AgentSource {
        let ta = a.lastEventAt ?? .distantPast
        let tb = b.lastEventAt ?? .distantPast
        if tb > ta { return b.source }
        return a.source
    }

    private func scheduleTerminalReset(for ch: AgentChannel) {
        let gen = ch.generation
        let work = DispatchWorkItem { [weak self, weak ch] in
            guard let self, let ch, ch.generation == gen else { return }
            ch.state = .idle
            ch.activeConversationId = nil
            ch.lastTool = nil
            ch.terminalResetWork = nil
            self.emitChange()
        }
        ch.terminalResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.terminalHoldSeconds, execute: work)
    }

    private func scheduleStaleReset(for ch: AgentChannel) {
        let gen = ch.generation
        let work = DispatchWorkItem { [weak self, weak ch] in
            guard let self, let ch, ch.generation == gen else { return }
            ch.reset()
            self.emitChange()
        }
        ch.staleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.staleTimeoutSeconds, execute: work)
    }

    private func checkStaleAfterWake() {
        var changed = false
        let now = Date()
        for ch in channels.values {
            if ch.state.isBusy,
               let last = ch.lastEventAt,
               now.timeIntervalSince(last) >= Self.staleTimeoutSeconds {
                ch.reset()
                changed = true
            }
        }
        if changed { emitChange() }
    }

    private func emitChange() {
        onChange?(snapshot)
    }

    // MARK: - Coucou-compatible Payload Normalization

    private static func detectSource(from json: [String: Any]) -> AgentSource {
        if let rawAgent = (json["notchcat_agent"] as? String) ?? (json["coucou_agent"] as? String) {
            let lower = rawAgent.lowercased()
            if lower == "codex" || lower == "chatgpt" { return .codex }
            if lower == "antigravity" || lower == "agy" { return .antigravity }
        }
        if json["hook_event_name"] != nil && json["hookEventName"] == nil {
            return .codex
        }
        return .antigravity
    }

    private static func extractEventName(from json: [String: Any]) -> String? {
        for key in ["hookEventName", "hook_event_name", "notchcat_event"] {
            if let s = json[key] as? String, !s.isEmpty {
                return s
            }
        }
        return nil
    }

    private static func normalizeEventName(_ raw: String) -> String {
        switch raw {
        case "user_prompt_submit", "userPromptSubmitted", "BeforeAgent":
            return "UserPromptSubmit"
        case "pre_tool_use", "preToolUse", "BeforeTool", "BeforeToolSelection":
            return "PreToolUse"
        case "post_tool_use", "postToolUse", "AfterTool", "AfterModel":
            return "PostToolUse"
        case "stop", "agentStop", "AfterAgent":
            return "Stop"
        case "session_start", "sessionStart", "startup":
            return "SessionStart"
        case "session_end", "sessionEnd", "exit":
            return "SessionEnd"
        case "permissionRequest":
            return "PermissionRequest"
        case "interrupt":
            return "Interrupt"
        default:
            return raw
        }
    }

    private static func extractConversationId(from json: [String: Any]) -> String? {
        for key in ["conversationId", "conversation_id", "session_id", "sessionId", "turn_id"] {
            if let s = json[key] as? String, !s.isEmpty {
                return s
            }
        }
        return nil
    }

    private static func extractToolName(from json: [String: Any]) -> String? {
        if let toolCall = json["toolCall"] as? [String: Any],
           let name = toolCall["name"] as? String, !name.isEmpty {
            return name
        }
        for key in ["toolName", "tool_name", "tool"] {
            if let name = json[key] as? String, !name.isEmpty {
                return name
            }
        }
        return nil
    }

    private static func detectError(in json: [String: Any]) -> Bool {
        if let err = json["error"] {
            if let b = err as? Bool, b { return true }
            if let s = err as? String, !s.isEmpty { return true }
            if let d = err as? [String: Any], !d.isEmpty { return true }
        }
        if let toolResult = json["toolResult"] as? [String: Any],
           let err = toolResult["error"] {
            if let b = err as? Bool, b { return true }
            if let s = err as? String, !s.isEmpty { return true }
            if let d = err as? [String: Any], !d.isEmpty { return true }
        }
        if let canceled = json["canceled"] as? Bool, canceled { return true }
        if let cancelled = json["cancelled"] as? Bool, cancelled { return true }
        if let status = json["status"] as? String {
            let lower = status.lowercased()
            if lower.contains("error") || lower.contains("fail") || lower.contains("cancel") {
                return true
            }
        }
        if let reason = json["terminationReason"] as? String {
            let upper = reason.uppercased()
            let errorTokens = ["ERROR", "CANCEL", "FAIL", "MAX_", "TERMINAL_CUSTOM_HOOK"]
            if errorTokens.contains(where: { upper.contains($0) }) {
                return true
            }
        }
        if let exitCode = json["exitCode"] as? Int, exitCode != 0 { return true }
        if let exitStatus = json["exitStatus"] as? Int, exitStatus != 0 { return true }
        return false
    }
}

import AppKit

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
}

struct SessionSnapshot: Equatable {
    let state: CatSessionState
    let lastTool: String?
    let turnStartedAt: Date?
    let lastTurnDuration: TimeInterval?
}

final class SessionStateStore {
    private static let terminalHoldSeconds: TimeInterval = 5.0
    private static let staleTimeoutSeconds: TimeInterval = 600.0

    var onChange: ((SessionSnapshot) -> Void)?

    private(set) var state: CatSessionState = .idle
    private(set) var activeConversationId: String?
    private(set) var lastTool: String?
    private(set) var turnStartedAt: Date?
    private(set) var lastTurnDuration: TimeInterval?
    private(set) var lastEventAt: Date?

    private var generation: Int = 0
    private var terminalResetWork: DispatchWorkItem?
    private var staleWork: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?

    init() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.checkStaleAfterWake()
        }
    }

    var snapshot: SessionSnapshot {
        SessionSnapshot(
            state: state,
            lastTool: lastTool,
            turnStartedAt: turnStartedAt,
            lastTurnDuration: lastTurnDuration
        )
    }

    func handlePayload(_ data: Data) {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = json["hookEventName"] as? String else {
            return
        }

        let rawConv = json["conversationId"] as? String
        let convId = (rawConv?.isEmpty == false) ? rawConv : nil
        let now = Date()

        switch eventName {
        case "PreInvocation":
            let isNewTurn = (state == .idle || state == .done || state == .error)
                || (convId != nil && convId != activeConversationId)
            if isNewTurn {
                turnStartedAt = now
                lastTool = nil
                lastTurnDuration = nil
            }
            if let convId {
                activeConversationId = convId
            }
            state = .thinking
            lastEventAt = now
            bumpGenerationAndCancelTimers()
            scheduleStaleReset()
            emitChange()

        case "PostToolUse":
            if shouldIgnoreSecondaryConversation(convId) { return }
            if let convId, activeConversationId == nil {
                activeConversationId = convId
            }
            if let name = Self.extractToolName(from: json) {
                // Avoid letting internal housekeeping tools overwrite a meaningful active tool
                let isHousekeeping = (name == "update_focus" || name == "update_steps")
                if !isHousekeeping || lastTool == nil {
                    lastTool = name
                }
            }
            if turnStartedAt == nil {
                turnStartedAt = now
            }
            state = .working
            lastEventAt = now
            bumpGenerationAndCancelTimers()
            scheduleStaleReset()
            emitChange()

        case "PostInvocation":
            if shouldIgnoreSecondaryConversation(convId) { return }
            if let convId, activeConversationId == nil {
                activeConversationId = convId
            }
            if turnStartedAt == nil {
                turnStartedAt = now
            }
            state = .working
            lastEventAt = now
            bumpGenerationAndCancelTimers()
            scheduleStaleReset()
            emitChange()

        case "Stop":
            if shouldIgnoreSecondaryConversation(convId) { return }
            let isError = Self.detectError(in: json)
            if let started = turnStartedAt {
                lastTurnDuration = max(0, now.timeIntervalSince(started))
            }
            turnStartedAt = nil
            state = isError ? .error : .done
            lastEventAt = now
            bumpGenerationAndCancelTimers()
            scheduleTerminalReset()
            emitChange()

        default:
            return
        }
    }

    func resetToIdle() {
        bumpGenerationAndCancelTimers()
        state = .idle
        activeConversationId = nil
        lastTool = nil
        turnStartedAt = nil
        lastTurnDuration = nil
        lastEventAt = nil
        emitChange()
    }

    func shutdown() {
        bumpGenerationAndCancelTimers()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    private func shouldIgnoreSecondaryConversation(_ convId: String?) -> Bool {
        guard state != .idle, state != .done, state != .error else { return false }
        guard let convId, let active = activeConversationId else { return false }
        return convId != active
    }

    private func bumpGenerationAndCancelTimers() {
        generation &+= 1
        terminalResetWork?.cancel()
        terminalResetWork = nil
        staleWork?.cancel()
        staleWork = nil
    }

    private func scheduleTerminalReset() {
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen else { return }
            self.state = .idle
            self.activeConversationId = nil
            self.lastTool = nil
            self.terminalResetWork = nil
            self.emitChange()
        }
        terminalResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.terminalHoldSeconds, execute: work)
    }

    private func scheduleStaleReset() {
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen else { return }
            self.resetToIdle()
        }
        staleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.staleTimeoutSeconds, execute: work)
    }

    private func checkStaleAfterWake() {
        guard (state == .thinking || state == .working),
              let last = lastEventAt,
              Date().timeIntervalSince(last) >= Self.staleTimeoutSeconds else {
            return
        }
        resetToIdle()
    }

    private func emitChange() {
        onChange?(snapshot)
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

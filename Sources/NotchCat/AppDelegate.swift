import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStateStore()
    private let quotaTracker = AgentQuotaTracker()
    private var socketServer: SocketServer?
    private var codexWatcher: CodexRolloutWatcher?
    private var updateManager: UpdateManager?
    private var panelController: NotchCatPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let server = SocketServer { [weak self] data in
            self?.store.handlePayload(data)
        }
        guard server.start() else {
            NSApp.terminate(nil)
            return
        }
        self.socketServer = server

        // Zero-config live Codex / ChatGPT tracking via ~/.codex/sessions rollout JSONL.
        // Also feeds live token_count / rate_limits telemetry into `quotaTracker`.
        let watcher = CodexRolloutWatcher(
            onUsage: { [weak self] sample in
                self?.quotaTracker.updateCodexUsage(sample)
            },
            onEvent: { [weak self] data, eventDate in
                self?.store.handlePayload(data, now: eventDate)
            }
        )
        watcher.start()
        self.codexWatcher = watcher

        let updater = UpdateManager()
        self.updateManager = updater
        quotaTracker.networkAllowed = { [weak updater] in
            updater?.isAutoCheckEnabled ?? false
        }
        self.panelController = NotchCatPanelController(store: store, updateManager: updater, quotaTracker: quotaTracker)

        DispatchQueue.main.async { [weak self] in
            self?.panelController?.playStartupEntrance()
            self?.updateManager?.notifyMainRunLoopReady()
            self?.updateManager?.start()
            self?.quotaTracker.refreshAntigravityQuotaIfNeeded()
            self?.quotaTracker.refreshCodexPlanQuotaIfNeeded()
        }

        // Safety re-assertions after macOS reboot/login settles WindowServer & network routes
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.panelController?.ensureVisibleOnNotch()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
            self?.quotaTracker.refreshAntigravityQuotaIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        codexWatcher?.stop()
        socketServer?.stop()
        panelController?.shutdown()
        updateManager?.prepareForTermination()
        store.shutdown()
    }
}

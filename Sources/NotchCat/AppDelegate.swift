import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStateStore()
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
        // Works immediately without /hooks approval or restarting ChatGPT / Codex.
        let watcher = CodexRolloutWatcher { [weak self] data, eventDate in
            self?.store.handlePayload(data, now: eventDate)
        }
        watcher.start()
        self.codexWatcher = watcher

        let updater = UpdateManager()
        self.updateManager = updater
        self.panelController = NotchCatPanelController(store: store, updateManager: updater)

        DispatchQueue.main.async { [weak self] in
            self?.updateManager?.notifyMainRunLoopReady()
            self?.updateManager?.start()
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

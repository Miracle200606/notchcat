import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStateStore()
    private var socketServer: SocketServer?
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

        let updater = UpdateManager()
        self.updateManager = updater
        self.panelController = NotchCatPanelController(store: store, updateManager: updater)

        DispatchQueue.main.async { [weak self] in
            self?.updateManager?.notifyMainRunLoopReady()
            self?.updateManager?.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        socketServer?.stop()
        panelController?.shutdown()
        updateManager?.prepareForTermination()
        store.shutdown()
    }
}

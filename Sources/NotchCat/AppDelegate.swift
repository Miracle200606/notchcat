import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStateStore()
    private var socketServer: SocketServer?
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
        self.panelController = NotchCatPanelController(store: store)
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController?.shutdown()
        store.shutdown()
        socketServer?.stop()
    }
}

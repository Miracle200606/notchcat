import Darwin
import Foundation

final class SocketServer {
    private static let maxPayloadBytes = 256 * 1024
    private static let maxConcurrentConnections = 16
    private static let readTimeoutMs = 500
    private static let backlog: Int32 = 16

    private let onMessage: (Data) -> Void
    private let baseDirOverride: String?
    private let queue = DispatchQueue(label: "local.miracle200606.NotchCat.socket", qos: .utility)

    private var lockFd: Int32 = -1
    private var listenFd: Int32 = -1
    private var boundSocketDev: dev_t = 0
    private var boundSocketInode: ino_t = 0
    private var socketPath: String = ""
    private var acceptSource: DispatchSourceRead?
    private var activeConnections: Int = 0
    private var stopped = false

    #if NOTCHCAT_UNIT_TEST
    var debugFileDescriptors: (lockFd: Int32, listenFd: Int32) {
        (lockFd, listenFd)
    }
    #endif

    init(baseDir: String? = nil, onMessage: @escaping (Data) -> Void) {
        self.baseDirOverride = baseDir
        self.onMessage = onMessage
    }

    func start() -> Bool {
        let dir = baseDirOverride ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/NotchCat")
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = chmod(dir, 0o700)
        } catch {
            return false
        }

        var dirStat = stat()
        guard lstat(dir, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == getuid() else {
            return false
        }

        let lockPath = (dir as NSString).appendingPathComponent("notchcat.lock")
        let lfd = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lfd >= 0 else { return false }
        if flock(lfd, LOCK_EX | LOCK_NB) != 0 {
            close(lfd)
            return false
        }
        lockFd = lfd

        let sockPath = (dir as NSString).appendingPathComponent("notchcat.sock")
        var addr = sockaddr_un()
        let maxSunPath = MemoryLayout.size(ofValue: addr.sun_path)
        let utf8 = Array(sockPath.utf8)
        guard utf8.count < maxSunPath else {
            cleanupLock()
            return false
        }

        // Safe to unlink stale socket now that we exclusively hold notchcat.lock.
        unlink(sockPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            cleanupLock()
            return false
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxSunPath) { dst in
                for i in 0..<utf8.count { dst[i] = utf8[i] }
                dst[utf8.count] = 0
            }
        }

        let oldUmask = umask(0o177)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(oldUmask)

        guard bindResult == 0, listen(fd, Self.backlog) == 0 else {
            close(fd)
            unlink(sockPath)
            cleanupLock()
            return false
        }

        var st = stat()
        if lstat(sockPath, &st) == 0 {
            boundSocketDev = st.st_dev
            boundSocketInode = st.st_ino
        }
        socketPath = sockPath
        listenFd = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainAccepts()
        }
        source.setCancelHandler {
            close(fd)
        }
        acceptSource = source
        source.resume()
        return true
    }

    func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            if let source = acceptSource {
                acceptSource = nil
                source.cancel()
            } else if listenFd >= 0 {
                close(listenFd)
            }
            listenFd = -1
            if !socketPath.isEmpty {
                var st = stat()
                if lstat(socketPath, &st) == 0,
                   boundSocketInode == 0 || (st.st_ino == boundSocketInode && st.st_dev == boundSocketDev) {
                    unlink(socketPath)
                }
            }
            cleanupLock()
        }
    }

    private func cleanupLock() {
        if lockFd >= 0 {
            flock(lockFd, LOCK_UN)
            close(lockFd)
            lockFd = -1
        }
    }

    private func drainAccepts() {
        guard !stopped, listenFd >= 0 else { return }
        while true {
            let clientFd = accept(listenFd, nil, nil)
            if clientFd < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                if errno == EINTR { continue }
                break
            }
            _ = fcntl(clientFd, F_SETFD, FD_CLOEXEC)
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFd, &peerUID, &peerGID) == 0, peerUID == getuid() else {
                close(clientFd)
                continue
            }
            var one: Int32 = 1
            setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

            guard activeConnections < Self.maxConcurrentConnections else {
                close(clientFd)
                continue
            }
            activeConnections += 1
            let flags = fcntl(clientFd, F_GETFL, 0)
            if flags >= 0 {
                _ = fcntl(clientFd, F_SETFL, flags | O_NONBLOCK)
            }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.readClient(clientFd)
            }
        }
    }

    private func readClient(_ fd: Int32) {
        defer {
            close(fd)
            queue.async { [weak self] in
                if let self, self.activeConnections > 0 {
                    self.activeConnections -= 1
                }
            }
        }

        let deadlineMs = Self.monotonicMs() + Int64(Self.readTimeoutMs)
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        var overflow = false
        var gotEOF = false

        while true {
            let remaining = deadlineMs - Self.monotonicMs()
            if remaining <= 0 { break }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = poll(&pfd, 1, Int32(min(remaining, Int64(Int32.max))))
            if pr < 0 {
                if errno == EINTR { continue }
                break
            }
            if pr == 0 { break }

            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                if buffer.count + n > Self.maxPayloadBytes {
                    overflow = true
                    break
                }
                buffer.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                // EOF — one connection equals one complete JSON payload.
                gotEOF = true
                break
            } else {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                break
            }
        }

        guard gotEOF, !overflow, !buffer.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onMessage(buffer)
        }
    }

    private static func monotonicMs() -> Int64 {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Int64(ts.tv_sec) * 1000 + Int64(ts.tv_nsec / 1_000_000)
    }
}

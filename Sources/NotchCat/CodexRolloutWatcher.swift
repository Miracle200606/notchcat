import AppKit
import Foundation

/// Zero-configuration, read-only live watcher for OpenAI Codex / ChatGPT desktop rollout logs
/// under `~/.codex/sessions/**/rollout-*.jsonl`.
///
/// Works immediately without requiring `/hooks` trust approval or restarting ChatGPT / Codex.
/// Inspects only structural fields (`timestamp`, `type`, `payload.type`, `payload.name`) —
/// never stores or logs prompt text.
final class CodexRolloutWatcher {
    private static let pollInterval: TimeInterval = 0.50
    private static let directoryScanInterval: TimeInterval = 2.00
    private static let maxChunkBytes: Int = 256 * 1024

    private let sessionsRoot: URL
    private let onEvent: (Data, Date) -> Void
    private let onUsage: ((CodexUsageSample) -> Void)?
    private let isCodexRunning: () -> Bool

    private var timer: Timer?
    private var startupDate: Date = Date()
    private var fileOffsets: [String: UInt64] = [:]
    private var partialBuffers: [String: Data] = [:]
    private var trackedFiles: [URL] = []
    private var lastDirScan: Date = .distantPast
    private var screenAsleep = false
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var seededInitialState = false

    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoFormatterBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init(
        sessionsRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions"),
        isCodexRunning: @escaping () -> Bool = { AgentSource.isRunningOnSystem(.codex) },
        onUsage: ((CodexUsageSample) -> Void)? = nil,
        onEvent: @escaping (Data, Date) -> Void
    ) {
        self.sessionsRoot = sessionsRoot
        self.isCodexRunning = isCodexRunning
        self.onUsage = onUsage
        self.onEvent = onEvent
    }

    convenience init(
        sessionsRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions"),
        isCodexRunning: @escaping () -> Bool = { AgentSource.isRunningOnSystem(.codex) },
        onEvent: @escaping (Data) -> Void
    ) {
        self.init(sessionsRoot: sessionsRoot, isCodexRunning: isCodexRunning, onUsage: nil) { data, _ in
            onEvent(data)
        }
    }

    func start() {
        guard timer == nil else { return }
        startupDate = Date()
        seedAllExistingFiles()

        let wsnc = NSWorkspace.shared.notificationCenter
        sleepObserver = wsnc.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.screenAsleep = true
        }
        wakeObserver = wsnc.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.screenAsleep = false
            self.lastDirScan = .distantPast
        }

        let t = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = 0.12
        RunLoop.main.add(t, forMode: .common)
        self.timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let wsnc = NSWorkspace.shared.notificationCenter
        if let sleepObserver { wsnc.removeObserver(sleepObserver); self.sleepObserver = nil }
        if let wakeObserver { wsnc.removeObserver(wakeObserver); self.wakeObserver = nil }
    }

    /// Exposed for unit tests.
    func pollNow() {
        tick(forceScan: true)
    }

    private func seedAllExistingFiles() {
        let allFiles = discoverAllRolloutFiles()
        for entry in allFiles {
            if let size = fileSize(of: entry.url) {
                fileOffsets[entry.url.path] = size
            }
        }
        trackedFiles = Array(allFiles.prefix(8).map(\.url))
        seededInitialState = true
        lastDirScan = Date()

        // Seed the most recent token_count sample so Codex CTX/quota shows immediately on launch.
        if let onUsage {
            for entry in allFiles.prefix(4) {
                if let sample = readLatestUsageSample(from: entry.url) {
                    onUsage(sample)
                    break
                }
            }
        }
    }

    private func readLatestUsageSample(from url: URL) -> CodexUsageSample? {
        guard let size = fileSize(of: url), size > 0,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let readLen = min(size, 64 * 1024)
        do {
            try handle.seek(toOffset: size - readLen)
            let tail = try handle.read(upToCount: Int(readLen)) ?? Data()
            for lineData in tail.split(separator: 0x0A).reversed() {
                guard !lineData.isEmpty,
                      let obj = try? JSONSerialization.jsonObject(with: Data(lineData)) as? [String: Any],
                      obj["type"] as? String == "event_msg",
                      let payload = obj["payload"] as? [String: Any],
                      payload["type"] as? String == "token_count",
                      let sample = AgentQuotaTracker.parseTokenCountPayload(payload, timestamp: Self.parseTimestamp(from: obj) ?? Date()) else {
                    continue
                }
                return sample
            }
        } catch {
            return nil
        }
        return nil
    }

    private func tick(forceScan: Bool = false) {
        guard !screenAsleep else { return }
        guard isCodexRunning() else { return }

        if !seededInitialState {
            startupDate = Date()
            seedAllExistingFiles()
            return
        }

        let now = Date()
        let targets: [URL]
        if forceScan || trackedFiles.isEmpty || now.timeIntervalSince(lastDirScan) >= Self.directoryScanInterval {
            lastDirScan = now
            // Discover across ALL date directories so resumed multi-day-old threads are tracked immediately.
            let discovered = discoverAllRolloutFiles()
            for entry in discovered {
                let path = entry.url.path
                if fileOffsets[path] == nil {
                    // Only read from byte 0 for files genuinely created after startup;
                    // pre-existing unseeded files start at EOF so historical turns are never replayed.
                    let createdAfterStart = (entry.createdAt ?? .distantPast) >= startupDate.addingTimeInterval(-2.0)
                    fileOffsets[path] = createdAfterStart ? 0 : (fileSize(of: entry.url) ?? 0)
                }
            }
            trackedFiles = Array(discovered.prefix(8).map(\.url))
            targets = trackedFiles
        } else {
            targets = trackedFiles
        }

        // Collect all new records across active files and emit strictly in chronological order.
        var pending: [(timestamp: Date, seq: Int, data: Data)] = []
        var seq = 0
        for url in targets {
            let records = drainFile(url)
            for rec in records {
                pending.append((timestamp: rec.timestamp, seq: seq, data: rec.data))
                seq += 1
            }
        }
        guard !pending.isEmpty else { return }
        pending.sort { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
            return lhs.seq < rhs.seq
        }
        for item in pending {
            onEvent(item.data, item.timestamp)
        }
    }

    private struct RolloutFileInfo {
        let url: URL
        let mtime: Date
        let createdAt: Date?
    }

    private func discoverAllRolloutFiles() -> [RolloutFileInfo] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsRoot.path) else { return [] }
        guard let enumerator = fm.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var found: [RolloutFileInfo] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl",
                  url.lastPathComponent.hasPrefix("rollout-") else {
                continue
            }
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .creationDateKey]),
                  vals.isRegularFile == true else {
                continue
            }
            let mtime = vals.contentModificationDate ?? .distantPast
            found.append(RolloutFileInfo(url: url, mtime: mtime, createdAt: vals.creationDate))
        }
        found.sort { $0.mtime > $1.mtime }
        return found
    }

    private func fileSize(of url: URL) -> UInt64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return nil
        }
        return size.uint64Value
    }

    private func drainFile(_ url: URL) -> [(timestamp: Date, data: Data)] {
        let path = url.path
        guard let size = fileSize(of: url) else { return [] }
        var offset = fileOffsets[path] ?? 0
        if size < offset {
            offset = 0
            partialBuffers[path] = nil
        }
        guard size > offset else { return [] }

        let unread = size - offset
        if unread > UInt64(Self.maxChunkBytes) {
            offset = size - UInt64(Self.maxChunkBytes)
            partialBuffers[path] = nil
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            let chunk = try handle.read(upToCount: Self.maxChunkBytes) ?? Data()
            guard !chunk.isEmpty else { return [] }
            fileOffsets[path] = offset + UInt64(chunk.count)
            let fallbackTime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            return processChunk(chunk, for: url, fallbackTimestamp: fallbackTime)
        } catch {
            return []
        }
    }

    private func processChunk(_ chunk: Data, for url: URL, fallbackTimestamp: Date) -> [(timestamp: Date, data: Data)] {
        let path = url.path
        var combined = partialBuffers[path] ?? Data()
        combined.append(chunk)

        guard let lastNewline = combined.lastIndex(of: 0x0A) else {
            if combined.count < 64 * 1024 {
                partialBuffers[path] = combined
            } else {
                partialBuffers[path] = nil
            }
            return []
        }

        let completeSlice = combined[combined.startIndex..<lastNewline]
        let remainderStart = combined.index(after: lastNewline)
        if remainderStart < combined.endIndex {
            partialBuffers[path] = Data(combined[remainderStart...])
        } else {
            partialBuffers[path] = nil
        }

        let sessionId = Self.extractSessionId(from: url.lastPathComponent)
        var results: [(timestamp: Date, data: Data)] = []
        for lineData in completeSlice.split(separator: 0x0A) {
            guard !lineData.isEmpty else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: Data(lineData)) as? [String: Any] else {
                continue
            }
            let ts = Self.parseTimestamp(from: json) ?? fallbackTimestamp
            if let onUsage,
               json["type"] as? String == "event_msg",
               let payload = json["payload"] as? [String: Any],
               payload["type"] as? String == "token_count",
               let sample = AgentQuotaTracker.parseTokenCountPayload(payload, timestamp: ts) {
                onUsage(sample)
            }
            if let eventPayload = Self.translateRolloutRecord(json, sessionId: sessionId),
               let encoded = try? JSONSerialization.data(withJSONObject: eventPayload) {
                results.append((timestamp: ts, data: encoded))
            }
        }
        return results
    }

    private static func parseTimestamp(from obj: [String: Any]) -> Date? {
        guard let raw = obj["timestamp"] as? String, !raw.isEmpty else { return nil }
        return isoFormatterWithFractional.date(from: raw) ?? isoFormatterBasic.date(from: raw)
    }

    private static func extractSessionId(from filename: String) -> String {
        let stem = filename.replacingOccurrences(of: ".jsonl", with: "")
        if stem.count >= 36 {
            return String(stem.suffix(36))
        }
        return stem
    }

    private static func translateRolloutRecord(_ obj: [String: Any], sessionId: String) -> [String: Any]? {
        guard let topType = obj["type"] as? String else { return nil }
        let payload = obj["payload"] as? [String: Any]
        let pType = payload?["type"] as? String ?? ""

        var out: [String: Any] = [
            "notchcat_agent": "codex",
            "notchcat_transport": "rollout",
            "session_id": sessionId,
        ]

        switch topType {
        case "event_msg":
            switch pType {
            case "task_started":
                out["hook_event_name"] = "UserPromptSubmit"
                return out
            case "task_complete":
                out["hook_event_name"] = "Stop"
                return out
            case "turn_aborted", "interrupted":
                out["hook_event_name"] = "Interrupt"
                return out
            case "error", "turn_error", "task_error":
                out["hook_event_name"] = "StopFailure"
                return out
            default:
                return nil
            }

        case "response_item":
            switch pType {
            case "function_call", "custom_tool_call", "local_shell_call":
                out["hook_event_name"] = "PreToolUse"
                if let name = payload?["name"] as? String, !name.isEmpty {
                    out["tool_name"] = name
                }
                return out
            case "reasoning":
                out["hook_event_name"] = "PreModelRequest"
                return out
            default:
                return nil
            }

        default:
            return nil
        }
    }
}

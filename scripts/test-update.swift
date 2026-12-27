import CryptoKit
import Foundation

// Standalone unit test runner for UpdateManager (compiled with -D NOTCHCAT_UNIT_TEST, bypassing main.swift).

private var totalTests = 0
private var failedTests = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    totalTests += 1
    if !condition() {
        failedTests += 1
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
    }
}

private func runTest(_ name: String, _ body: () throws -> Void) {
    let before = failedTests
    do {
        try body()
    } catch {
        failedTests += 1
        fputs("ERROR [\(name)]: \(error)\n", stderr)
    }
    if failedTests == before {
        print("PASS: \(name)")
    } else {
        print("FAIL: \(name)")
    }
}

private final class MockURLProtocol: URLProtocol {
    static var requestCount = 0
    static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?
    static var redirectChainCount = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (resp, data) = handler(request)
        if (300...399).contains(resp.statusCode),
           let loc = resp.value(forHTTPHeaderField: "Location"),
           let nextURL = URL(string: loc) {
            var nextReq = URLRequest(url: nextURL)
            nextReq.httpMethod = request.httpMethod
            client?.urlProtocol(self, wasRedirectedTo: nextReq, redirectResponse: resp)
            return
        }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func makeSignedManifest(
    tag: String,
    asset: String? = nil,
    payload: Data,
    privateKey: Curve25519.Signing.PrivateKey,
    format: Int = 1,
    sha256Override: String? = nil,
    sizeOverride: Int64? = nil
) throws -> (ReleaseManifest, Data) {
    let assetName = asset ?? "NotchCat-\(tag)-arm64.zip"
    let sha = sha256Override ?? SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    let sz = sizeOverride ?? Int64(payload.count)
    let canonical = "notchcat-update-v1\n\(tag)\n\(assetName)\n\(sha)\n\(sz)\n"
    let sig = try privateKey.signature(for: Data(canonical.utf8)).base64EncodedString()
    let manifest = ReleaseManifest(format: format, tag: tag, asset: assetName, sha256: sha, size: sz, signature: sig)
    let data = try JSONEncoder().encode(manifest)
    return (manifest, data)
}

private func makeMockSessionConfig() -> URLSessionConfiguration {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [MockURLProtocol.self]
    return cfg
}

private func makeIsolatedDefaults() -> (UserDefaults, String) {
    let suite = "local.miracle200606.NotchCat.test.\(UUID().uuidString)"
    let ud = UserDefaults(suiteName: suite)!
    return (ud, suite)
}

private func waitUntil(timeout: TimeInterval = 2.0, _ predicate: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if predicate() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    return predicate()
}

// MARK: - Task 1 Unit Tests

@main
enum UpdateTestMain {
    static func main() {
runTest("testSemVerComparison") {
    expect(UpdateVersion.parse("v1.0.01") == [1, 0, 1], "v1.0.01 -> [1,0,1]")
    expect(UpdateVersion.isEqual("1.0.01", "1.0.1"), "1.0.01 == 1.0.1")
    expect(UpdateVersion.isNewer("v1.2.0", than: "1.1.1"), "v1.2.0 > 1.1.1")
    expect(UpdateVersion.isNewer("1.10.0", than: "1.2.0"), "1.10.0 > 1.2.0")
    expect(!UpdateVersion.isNewer("v1.1.1", than: "1.1.1"), "equal not newer")
    expect(!UpdateVersion.isNewer("v1.2.0-beta.1", than: "1.1.1"), "prerelease ignored")
    expect(UpdateVersion.parse("") == nil, "empty invalid")
    expect(UpdateVersion.parse("v1.2") == nil, "2-part invalid")
    expect(UpdateVersion.parse("abc") == nil, "non-numeric invalid")
    expect(UpdateVersion.parse("1.2.3.4") == nil, "4-part invalid")
    expect(UpdateVersion.parse("v1.2.3-rc.1") == nil, "prerelease returns nil")
}

runTest("testManifestSignatureAndMultiKey") {
    let k1 = Curve25519.Signing.PrivateKey()
    let k2 = Curve25519.Signing.PrivateKey()
    let k3 = Curve25519.Signing.PrivateKey()
    let pub1 = k1.publicKey.rawRepresentation.base64EncodedString()
    let pub2 = k2.publicKey.rawRepresentation.base64EncodedString()
    let payload = Data("zip-bytes-hello".utf8)

    let (m1, d1) = try makeSignedManifest(tag: "v1.2.0", payload: payload, privateKey: k1)
    expect(UpdateManager.verifyManifest(d1, publicKeyBase64List: [pub1]) == .success(m1), "k1 valid with [pub1]")

    let (m2, d2) = try makeSignedManifest(tag: "v1.3.0", payload: payload, privateKey: k2)
    expect(UpdateManager.verifyManifest(d2, publicKeyBase64List: [pub1, pub2]) == .success(m2), "k2 valid with [pub1, pub2]")

    let (_, d3) = try makeSignedManifest(tag: "v1.3.0", payload: payload, privateKey: k3)
    if case .failure = UpdateManager.verifyManifest(d3, publicKeyBase64List: [pub1, pub2]) {
        expect(true, "untrusted key rejected")
    } else {
        expect(false, "untrusted key must fail")
    }

    // Empty / invalid public key list must fail-closed (.noTrustedKeys) without crashing
    if case .failure(.noTrustedKeys) = UpdateManager.verifyManifest(d1, publicKeyBase64List: []) {
        expect(true, "empty keys fail-closed")
    } else {
        expect(false, "empty keys must return .noTrustedKeys")
    }
    if case .failure(.noTrustedKeys) = UpdateManager.verifyManifest(d1, publicKeyBase64List: ["!!!not-base64!!!"]) {
        expect(true, "invalid base64 keys fail-closed")
    } else {
        expect(false, "invalid base64 keys must return .noTrustedKeys")
    }

    // Tampered tag / asset / size / uppercase V / uppercase sha256 / oversized manifest
    let (_, badUpperV) = try makeSignedManifest(tag: "V1.2.0", payload: payload, privateKey: k1)
    if case .failure = UpdateManager.verifyManifest(badUpperV, publicKeyBase64List: [pub1]) {
        expect(true, "uppercase V tag rejected")
    } else {
        expect(false, "uppercase V tag must fail")
    }

    let (_, badAsset) = try makeSignedManifest(tag: "v1.2.0", asset: "Other.zip", payload: payload, privateKey: k1)
    if case .failure = UpdateManager.verifyManifest(badAsset, publicKeyBase64List: [pub1]) {
        expect(true, "mismatched asset rejected")
    } else {
        expect(false, "mismatched asset must fail")
    }

    let (_, badUpperSha) = try makeSignedManifest(tag: "v1.2.0", payload: payload, privateKey: k1, sha256Override: String(repeating: "A", count: 64))
    if case .failure = UpdateManager.verifyManifest(badUpperSha, publicKeyBase64List: [pub1]) {
        expect(true, "uppercase sha256 rejected")
    } else {
        expect(false, "uppercase sha256 must fail")
    }

    let (_, badSize) = try makeSignedManifest(tag: "v1.2.0", payload: payload, privateKey: k1, sizeOverride: 0)
    if case .failure = UpdateManager.verifyManifest(badSize, publicKeyBase64List: [pub1]) {
        expect(true, "size <= 0 rejected")
    } else {
        expect(false, "size <= 0 must fail")
    }

    let (_, badFmt) = try makeSignedManifest(tag: "v1.2.0", payload: payload, privateKey: k1, format: 2)
    if case .failure = UpdateManager.verifyManifest(badFmt, publicKeyBase64List: [pub1]) {
        expect(true, "format != 1 rejected")
    } else {
        expect(false, "format != 1 must fail")
    }

    let hugeData = Data(repeating: 0x20, count: 4097)
    if case .failure = UpdateManager.verifyManifest(hugeData, publicKeyBase64List: [pub1]) {
        expect(true, "> 4096 B manifest rejected")
    } else {
        expect(false, "> 4096 B manifest must fail")
    }

    // Tampered zip byte fails SHA-256 verification
    let tmpZip = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-sha-\(UUID().uuidString).zip")
    defer { try? FileManager.default.removeItem(at: tmpZip) }
    try Data("zip-bytes-TAMPERED".utf8).write(to: tmpZip)
    expect(!UpdateManager.verifyDownloadedFile(at: tmpZip, expectedSize: m1.size, expectedSHA256: m1.sha256), "tampered zip rejected")
    try payload.write(to: tmpZip)
    expect(UpdateManager.verifyDownloadedFile(at: tmpZip, expectedSize: m1.size, expectedSHA256: m1.sha256), "valid zip accepted")
}

runTest("testURLAllowlistAndRedirectLimit") {
    expect(UpdateManager.isAllowedRemoteURL(URL(string: "https://github.com/Miracle200606/notchcat/releases/latest/download/update-v1.json")!), "github.com allowed")
    expect(UpdateManager.isAllowedRemoteURL(URL(string: "https://objects.githubusercontent.com/abc")!), "objects.githubusercontent.com allowed")
    expect(UpdateManager.isAllowedRemoteURL(URL(string: "https://release-assets.githubusercontent.com/abc")!), "release-assets.githubusercontent.com allowed")
    expect(!UpdateManager.isAllowedRemoteURL(URL(string: "http://github.com/Miracle200606/notchcat")!), "http rejected")
    expect(!UpdateManager.isAllowedRemoteURL(URL(string: "https://github.com:8443/Miracle200606/notchcat")!), "non-443 port rejected")
    expect(!UpdateManager.isAllowedRemoteURL(URL(string: "https://evil.example.com/update-v1.json")!), "unknown host rejected")

    // Redirect > 5 hops rejected
    let (ud, suite) = makeIsolatedDefaults()
    defer { ud.removePersistentDomain(forName: suite) }
    let k1 = Curve25519.Signing.PrivateKey()
    let pub1 = k1.publicKey.rawRepresentation.base64EncodedString()
    MockURLProtocol.requestCount = 0
    MockURLProtocol.handler = { req in
        let resp = HTTPURLResponse(
            url: req.url!,
            statusCode: 302,
            httpVersion: nil,
            headerFields: ["Location": "https://objects.githubusercontent.com/hop-\(MockURLProtocol.requestCount)"]
        )!
        return (resp, Data())
    }
    let mgr = UpdateManager(
        currentVersionOverride: "1.1.1",
        publicKeysOverride: [pub1],
        defaults: ud,
        sessionConfiguration: makeMockSessionConfig()
    )
    mgr.checkForUpdates(manual: true)
    let done = waitUntil {
        if case .failed = mgr.state { return true }
        return false
    }
    expect(done, "redirect loop fails cleanly")
    expect(MockURLProtocol.requestCount <= 6, "redirect hops capped <= 5 (got \(MockURLProtocol.requestCount))")
}

runTest("testPreflightValidation") {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-preflight-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }

    func buildFakeApp(at dir: URL, bundleID: String, version: String, includeHook: Bool, escapeSymlink: Bool) throws -> URL {
        let app = dir.appendingPathComponent("NotchCat.app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        let res = app.appendingPathComponent("Contents/Resources")
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        try fm.createDirectory(at: res, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleExecutable": "NotchCat",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1200",
            "LSMinimumSystemVersion": "15.0"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: app.appendingPathComponent("Contents/Info.plist"))
        let exec = macos.appendingPathComponent("NotchCat")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: exec)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exec.path)
        if includeHook {
            let hook = macos.appendingPathComponent("notchcat-hook")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: hook)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        }
        if escapeSymlink {
            try fm.createSymbolicLink(atPath: res.appendingPathComponent("escape").path, withDestinationPath: "/etc/hosts")
        }
        return app
    }

    // 1. Escaping symlink rejected
    let d1 = root.appendingPathComponent("case1")
    _ = try buildFakeApp(at: d1, bundleID: "local.miracle200606.NotchCat", version: "1.2.0", includeHook: true, escapeSymlink: true)
    expect(UpdateManager.validateExtractedBundle(extractDir: d1, expectedTag: "v1.2.0", verifyCodesign: false) != nil, "escaping symlink rejected")

    // 2. Wrong bundle ID rejected
    let d2 = root.appendingPathComponent("case2")
    _ = try buildFakeApp(at: d2, bundleID: "com.evil.NotchCat", version: "1.2.0", includeHook: true, escapeSymlink: false)
    expect(UpdateManager.validateExtractedBundle(extractDir: d2, expectedTag: "v1.2.0", verifyCodesign: false) != nil, "wrong bundle ID rejected")

    // 3. Version != manifest.tag rejected (prevents infinite upgrade loop)
    let d3 = root.appendingPathComponent("case3")
    _ = try buildFakeApp(at: d3, bundleID: "local.miracle200606.NotchCat", version: "1.2.0", includeHook: true, escapeSymlink: false)
    expect(UpdateManager.validateExtractedBundle(extractDir: d3, expectedTag: "v1.3.0", verifyCodesign: false) != nil, "version != tag rejected")

    // 4. Missing notchcat-hook rejected
    let d4 = root.appendingPathComponent("case4")
    _ = try buildFakeApp(at: d4, bundleID: "local.miracle200606.NotchCat", version: "1.2.0", includeHook: false, escapeSymlink: false)
    expect(UpdateManager.validateExtractedBundle(extractDir: d4, expectedTag: "v1.2.0", verifyCodesign: false) != nil, "missing hook rejected")

    // 5. Valid bundle passes
    let d5 = root.appendingPathComponent("case5")
    _ = try buildFakeApp(at: d5, bundleID: "local.miracle200606.NotchCat", version: "1.2.0", includeHook: true, escapeSymlink: false)
    expect(UpdateManager.validateExtractedBundle(extractDir: d5, expectedTag: "v1.2.0", verifyCodesign: false) == nil, "valid extracted bundle passes")
}

runTest("testZeroNetworkGateAndFirstRunGrace") {
    let k1 = Curve25519.Signing.PrivateKey()
    let pub1 = k1.publicKey.rawRepresentation.base64EncodedString()
    let payload = Data("zip".utf8)
    let (m130, d130) = try makeSignedManifest(tag: "v1.3.0", payload: payload, privateKey: k1)

    // Case A: Auto-update disabled -> 0 requests, no timer
    do {
        let (ud, suite) = makeIsolatedDefaults()
        defer { ud.removePersistentDomain(forName: suite) }
        ud.set(false, forKey: UpdateManager.autoUpdateEnabledKey)
        ud.set(0.0, forKey: UpdateManager.lastCheckAtKey)
        MockURLProtocol.requestCount = 0
        MockURLProtocol.handler = { req in
            (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, d130)
        }
        let mgr = UpdateManager(
            currentVersionOverride: "1.1.1",
            publicKeysOverride: [pub1],
            defaults: ud,
            sessionConfiguration: makeMockSessionConfig(),
            startupDelayOverride: 0.02
        )
        mgr.start()
        _ = waitUntil(timeout: 0.15) { MockURLProtocol.requestCount > 0 }
        expect(MockURLProtocol.requestCount == 0, "disabled gate fires 0 requests")
        expect(!mgr.hasScheduledBackgroundTimer, "disabled gate creates no background timer")
    }

    // Case B: First run (no lastCheckAt) -> initializes to now, fires 0 requests
    do {
        let (ud, suite) = makeIsolatedDefaults()
        defer { ud.removePersistentDomain(forName: suite) }
        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        MockURLProtocol.requestCount = 0
        let mgr = UpdateManager(
            currentVersionOverride: "1.1.1",
            publicKeysOverride: [pub1],
            defaults: ud,
            sessionConfiguration: makeMockSessionConfig(),
            nowProvider: { fixedNow },
            startupDelayOverride: 0.02
        )
        mgr.start()
        _ = waitUntil(timeout: 0.15) { MockURLProtocol.requestCount > 0 }
        expect(MockURLProtocol.requestCount == 0, "first run grace fires 0 requests")
        expect(ud.double(forKey: UpdateManager.lastCheckAtKey) == fixedNow.timeIntervalSince1970, "first run sets lastCheckAt = now")
        mgr.prepareForTermination()
    }

    // Case C: Clock rollback (lastCheckAt > now) resets to now and fires 0 requests
    do {
        let (ud, suite) = makeIsolatedDefaults()
        defer { ud.removePersistentDomain(forName: suite) }
        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        ud.set(fixedNow.timeIntervalSince1970 + 7200, forKey: UpdateManager.lastCheckAtKey)
        MockURLProtocol.requestCount = 0
        let mgr = UpdateManager(
            currentVersionOverride: "1.1.1",
            publicKeysOverride: [pub1],
            defaults: ud,
            sessionConfiguration: makeMockSessionConfig(),
            nowProvider: { fixedNow },
            startupDelayOverride: 0.02
        )
        mgr.start()
        _ = waitUntil(timeout: 0.15) { MockURLProtocol.requestCount > 0 }
        expect(MockURLProtocol.requestCount == 0, "clock rollback does not spam")
        expect(ud.double(forKey: UpdateManager.lastCheckAtKey) == fixedNow.timeIntervalSince1970, "clock rollback resets lastCheckAt = now")
        mgr.prepareForTermination()
    }

    // Case D: skippedVersion filters background check but manual check overrides it
    do {
        let (ud, suite) = makeIsolatedDefaults()
        defer { ud.removePersistentDomain(forName: suite) }
        ud.set("1.3.0", forKey: UpdateManager.skippedVersionKey)
        ud.set(1.0, forKey: UpdateManager.lastCheckAtKey)
        MockURLProtocol.requestCount = 0
        MockURLProtocol.handler = { req in
            (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, d130)
        }
        let mgr = UpdateManager(
            currentVersionOverride: "1.1.1",
            publicKeysOverride: [pub1],
            defaults: ud,
            sessionConfiguration: makeMockSessionConfig()
        )
        mgr.checkForUpdates(manual: false)
        _ = waitUntil(timeout: 1.0) { MockURLProtocol.requestCount == 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        expect(mgr.state == .idle, "background check respects skippedVersion")

        mgr.checkForUpdates(manual: true)
        let shown = waitUntil(timeout: 1.0) {
            mgr.state == .available(m130, bannerDismissed: false)
        }
        expect(shown, "manual check ignores skippedVersion and shows v1.3.0")
    }
}

runTest("testInstallTargetAndOrphanSweep") {
    let apps = URL(fileURLWithPath: "/Applications/NotchCat.app")
    expect(
        UpdateManager.resolveInstallTarget(
            runningURL: apps,
            isReadOnlyVolume: false,
            isWritableDirectory: { _ in true }
        ) == .inPlace(apps),
        "normal writable app -> inPlace"
    )

    let transloc = URL(fileURLWithPath: "/private/var/folders/xx/yy/T/AppTranslocation/1234/d/NotchCat.app")
    expect(
        UpdateManager.resolveInstallTarget(
            runningURL: transloc,
            isReadOnlyVolume: false,
            isWritableDirectory: { $0.path == "/Applications" }
        ) == .relocateToApplications(apps),
        "AppTranslocation with writable /Applications -> relocate"
    )

    if case .manualRequired = UpdateManager.resolveInstallTarget(
        runningURL: apps,
        isReadOnlyVolume: true,
        isWritableDirectory: { _ in false }
    ) {
        expect(true, "read-only + unwritable /Applications -> manualRequired")
    } else {
        expect(false, "read-only + unwritable must return manualRequired")
    }

    // Orphan staging sweep: deletes > 1h old dir, preserves recent dir
    let fm = FileManager.default
    let stagingBase = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-orphan-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: stagingBase) }
    let oldDir = stagingBase.appendingPathComponent("old-uuid")
    let freshDir = stagingBase.appendingPathComponent("fresh-uuid")
    try fm.createDirectory(at: oldDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: freshDir, withIntermediateDirectories: true)
    let twoHoursAgo = Date().addingTimeInterval(-7200)
    try fm.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: oldDir.path)

    UpdateManager.sweepOrphanStaging(in: stagingBase, now: Date(), maxAge: 3600)
    expect(!fm.fileExists(atPath: oldDir.path), "orphan > 1h removed")
    expect(fm.fileExists(atPath: freshDir.path), "recent staging preserved")

    // .installing state cannot be reverted by toggling auto-update OFF
    let (ud, suite) = makeIsolatedDefaults()
    defer { ud.removePersistentDomain(forName: suite) }
    let k1 = Curve25519.Signing.PrivateKey()
    let (m1, _) = try makeSignedManifest(tag: "v1.2.0", payload: Data("abc".utf8), privateKey: k1)
    let mgr = UpdateManager(currentVersionOverride: "1.1.1", publicKeysOverride: [], defaults: ud)
    mgr.forceStateForTesting(.installing(m1), activeStagingDir: freshDir)
    mgr.isAutoCheckEnabled = false
    expect(mgr.state == .installing(m1), "toggling OFF during .installing does not revert state")
    mgr.prepareForTermination()
    expect(fm.fileExists(atPath: freshDir.path), "prepareForTermination preserves staging when .installing")
}

// MARK: - Task 2 Unit Tests (UpdateApplier & SocketServer O_CLOEXEC)

runTest("testApplierSwapSuccess") {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-apply-ok-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let targetApp = root.appendingPathComponent("NotchCat.app", isDirectory: true)
    let stagedApp = root.appendingPathComponent(".NotchCat.app.new.test", isDirectory: true)
    let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
    try fm.createDirectory(at: targetApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try fm.createDirectory(at: stagedApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    try Data("old-v1".utf8).write(to: targetApp.appendingPathComponent("Contents/marker.txt"))
    try Data("new-v2".utf8).write(to: stagedApp.appendingPathComponent("Contents/marker.txt"))

    let readyURL = stagingDir.appendingPathComponent("ready.json")
    let pendingURL = stagingDir.appendingPathComponent("pending.json")
    let rollbackURL = root.appendingPathComponent("update-rollback.json")
    let nonce = "test-nonce-1234"
    try JSONEncoder().encode(PendingUpdateHandshake(nonce: nonce, expectedVersion: "v1.3.0", readyPath: readyURL.path)).write(to: pendingURL)

    let cfg = UpdateApplier.Config(
        oldPid: 0,
        targetURL: targetApp,
        stagedURL: stagedApp,
        runningURL: targetApp,
        stagingDir: stagingDir,
        pendingURL: pendingURL,
        rollbackURL: rollbackURL,
        targetVersion: "v1.3.0",
        readyTimeoutSeconds: 2.0,
        confirmDelaySeconds: 0.05,
        oldExitTimeoutSeconds: 1.0,
        launcher: { _ in
            let ready = ReadyUpdateHandshake(pid: getpid(), version: "1.3.0", nonce: nonce)
            if let d = try? JSONEncoder().encode(ready) {
                try? d.write(to: readyURL, options: .atomic)
            }
            return 0
        }
    )
    let ok = UpdateApplier.execute(config: cfg)
    expect(ok, "UpdateApplier swap succeeds")
    let marker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
    expect(marker == "new-v2", "targetApp now holds new version")
    expect(!fm.fileExists(atPath: stagedApp.path), "backup/staged dir removed after success")
    expect(!fm.fileExists(atPath: stagingDir.path), "staging dir removed after success")
    expect(!fm.fileExists(atPath: rollbackURL.path), "no rollback file on success")
}

runTest("testApplierSwapTimeoutRollback") {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-apply-rb-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let targetApp = root.appendingPathComponent("NotchCat.app", isDirectory: true)
    let stagedApp = root.appendingPathComponent(".NotchCat.app.new.test", isDirectory: true)
    let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
    try fm.createDirectory(at: targetApp.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try fm.createDirectory(at: stagedApp.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    try Data("old-v1".utf8).write(to: targetApp.appendingPathComponent("Contents/marker.txt"))
    try Data("bad-v2".utf8).write(to: stagedApp.appendingPathComponent("Contents/marker.txt"))

    // Copy /bin/sleep as fake hanging NotchCat binary inside stagedApp so proc_pidpath matches exact path!
    let fakeExec = stagedApp.appendingPathComponent("Contents/MacOS/NotchCat")
    try fm.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: fakeExec)

    let readyURL = stagingDir.appendingPathComponent("ready.json")
    let pendingURL = stagingDir.appendingPathComponent("pending.json")
    let rollbackURL = root.appendingPathComponent("update-rollback.json")
    try JSONEncoder().encode(PendingUpdateHandshake(nonce: "n2", expectedVersion: "v1.3.0", readyPath: readyURL.path)).write(to: pendingURL)

    var launchedCount = 0
    var hangingProc: Process?
    let cfg = UpdateApplier.Config(
        oldPid: 0,
        targetURL: targetApp,
        stagedURL: stagedApp,
        runningURL: targetApp,
        stagingDir: stagingDir,
        pendingURL: pendingURL,
        rollbackURL: rollbackURL,
        targetVersion: "v1.3.0",
        readyTimeoutSeconds: 0.4,
        confirmDelaySeconds: 0.05,
        oldExitTimeoutSeconds: 1.0,
        launcher: { url in
            launchedCount += 1
            if launchedCount == 1 {
                // Launch the fake hanging binary (does not write ready.json, stays alive)
                let p = Process()
                p.executableURL = url.appendingPathComponent("Contents/MacOS/NotchCat")
                p.arguments = ["30"]
                try? p.run()
                hangingProc = p
            }
            return 0
        }
    )
    let ok = UpdateApplier.execute(config: cfg)
    expect(!ok, "timeout triggers rollback")
    if let p = hangingProc {
        p.waitUntilExit()
        expect(!p.isRunning, "lingering hanging process terminated before rollback")
    }
    expect(launchedCount == 2, "old version relaunched after rollback (count=\(launchedCount))")
    let marker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
    expect(marker == "old-v1", "targetApp atomically restored to old version")
    expect(fm.fileExists(atPath: rollbackURL.path), "rollback notice written")
    if let data = try? Data(contentsOf: rollbackURL),
       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        expect(Set(json.keys) == Set(["targetVersion", "reason"]), "rollback notice contains ONLY targetVersion and reason")
        expect((json["targetVersion"] as? String) == "v1.3.0", "rollback targetVersion matches")
    } else {
        expect(false, "rollback notice must be valid JSON")
    }
    expect(!fm.fileExists(atPath: stagedApp.path), "broken bundle removed after rollback")
    expect(!fm.fileExists(atPath: stagingDir.path), "staging dir removed after rollback")
}

runTest("testApplierFirstInstallNoBackupRollback") {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-apply-first-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    // targetApp does NOT exist initially (App Translocation first install into /Applications)
    let targetApp = root.appendingPathComponent("NotchCat.app", isDirectory: true)
    let runningApp = root.appendingPathComponent("Translocated/NotchCat.app", isDirectory: true)
    let stagedApp = root.appendingPathComponent(".NotchCat.app.new.first", isDirectory: true)
    let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
    try fm.createDirectory(at: runningApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try fm.createDirectory(at: stagedApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

    let readyURL = stagingDir.appendingPathComponent("ready.json")
    let pendingURL = stagingDir.appendingPathComponent("pending.json")
    let rollbackURL = root.appendingPathComponent("update-rollback.json")
    try JSONEncoder().encode(PendingUpdateHandshake(nonce: "n3", expectedVersion: "v1.3.0", readyPath: readyURL.path)).write(to: pendingURL)

    var relaunchedURL: URL?
    let cfg = UpdateApplier.Config(
        oldPid: 0,
        targetURL: targetApp,
        stagedURL: stagedApp,
        runningURL: runningApp,
        stagingDir: stagingDir,
        pendingURL: pendingURL,
        rollbackURL: rollbackURL,
        targetVersion: "v1.3.0",
        readyTimeoutSeconds: 0.3,
        confirmDelaySeconds: 0.05,
        oldExitTimeoutSeconds: 1.0,
        launcher: { url in
            relaunchedURL = url
            return 0
        }
    )
    let ok = UpdateApplier.execute(config: cfg)
    expect(!ok, "first-install failure returns false")
    expect(!fm.fileExists(atPath: targetApp.path), "broken first-install targetApp cleaned up")
    expect(relaunchedURL == runningApp, "relaunch falls back to original runningURL when no backup existed")
    expect(fm.fileExists(atPath: rollbackURL.path), "rollback notice written on first-install failure")
}

runTest("testSocketServerCloexecFlags") {
    let fm = FileManager.default
    let tmpDir = URL(fileURLWithPath: "/tmp/nc-s-\(UUID().uuidString.prefix(8))")
    defer { try? fm.removeItem(at: tmpDir) }
    let server = SocketServer(baseDir: tmpDir.path) { _ in }
    expect(server.start(), "SocketServer starts in isolated dir")
    defer { server.stop() }
    let fds = server.debugFileDescriptors
    expect(fds.lockFd >= 0 && (fcntl(fds.lockFd, F_GETFD) & FD_CLOEXEC) != 0, "lockFd has FD_CLOEXEC")
    expect(fds.listenFd >= 0 && (fcntl(fds.listenFd, F_GETFD) & FD_CLOEXEC) != 0, "listenFd has FD_CLOEXEC")
}

// MARK: - Final Review Fix Tests (RED -> GREEN)

runTest("testFinalReviewImportantFixes") {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-fix-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }

    // Fix #4: trailing whitespace / newline in tag & combining unicode char in sha256 rejected
    expect(!UpdateManager.isValidReleaseTag("v1.2.0 "), "trailing space tag rejected")
    expect(!UpdateManager.isValidReleaseTag("v1.2.0\n"), "trailing newline tag rejected")
    expect(UpdateVersion.parse("1.2.0 ") == nil, "UpdateVersion rejects trailing space")

    let k1 = Curve25519.Signing.PrivateKey()
    let pub1 = k1.publicKey.rawRepresentation.base64EncodedString()
    let combiningSha = String(repeating: "a", count: 63) + "a\u{0301}"
    let (_, badCombining) = try makeSignedManifest(tag: "v1.2.0", payload: Data("x".utf8), privateKey: k1, sha256Override: combiningSha)
    if case .failure(.invalidHash) = UpdateManager.verifyManifest(badCombining, publicKeyBase64List: [pub1]) {
        expect(true, "combining unicode char in sha256 rejected")
    } else {
        expect(false, "combining unicode char in sha256 must fail with .invalidHash")
    }

    // Fix #3: dangling symlink escape AND symlink to parent extractDir rejected
    func makeBundle(name: String, symlinkDest: String) throws -> URL {
        let dir = root.appendingPathComponent(name)
        let app = dir.appendingPathComponent("NotchCat.app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        let res = app.appendingPathComponent("Contents/Resources")
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        try fm.createDirectory(at: res, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "local.miracle200606.NotchCat",
            "CFBundleExecutable": "NotchCat",
            "CFBundleShortVersionString": "1.2.0",
            "CFBundleVersion": "1200",
            "LSMinimumSystemVersion": "15.0"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        for bin in ["NotchCat", "notchcat-hook"] {
            let p = macos.appendingPathComponent(bin)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: p)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.path)
        }
        try fm.createSymbolicLink(atPath: res.appendingPathComponent("badlink").path, withDestinationPath: symlinkDest)
        return dir
    }

    let danglingDir = try makeBundle(name: "dangling", symlinkDest: "/tmp/definitely-nonexistent-notchcat-escape-target")
    expect(UpdateManager.validateExtractedBundle(extractDir: danglingDir, expectedTag: "v1.2.0", verifyCodesign: false) != nil, "dangling external symlink rejected")

    let parentEscapeDir = try makeBundle(name: "parent-escape", symlinkDest: "../../..")
    expect(UpdateManager.validateExtractedBundle(extractDir: parentEscapeDir, expectedTag: "v1.2.0", verifyCodesign: false) != nil, "symlink pointing to extractDir outside NotchCat.app rejected")

    // Fix #2: orphan pending.json > 1h IS swept, recent pending.json preserved; stale swap dirs swept
    let stagingBase = root.appendingPathComponent("staging")
    try fm.createDirectory(at: stagingBase, withIntermediateDirectories: true)
    let pendingFile = stagingBase.appendingPathComponent("pending.json")
    try Data("{}".utf8).write(to: pendingFile)
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: pendingFile.path)
    UpdateManager.sweepOrphanStaging(in: stagingBase, now: Date(), maxAge: 3600)
    expect(!fm.fileExists(atPath: pendingFile.path), "stale orphan pending.json (> 1h) swept")

    let swapParent = root.appendingPathComponent("apps")
    try fm.createDirectory(at: swapParent, withIntermediateDirectories: true)
    let oldSwap = swapParent.appendingPathComponent(".NotchCat.app.new.old")
    let freshSwap = swapParent.appendingPathComponent(".NotchCat.app.new.fresh")
    try fm.createDirectory(at: oldSwap, withIntermediateDirectories: true)
    try fm.createDirectory(at: freshSwap, withIntermediateDirectories: true)
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: oldSwap.path)
    UpdateManager.sweepStaleSwapDirectories(in: swapParent, now: Date(), maxAge: 3600)
    expect(!fm.fileExists(atPath: oldSwap.path), "stale .NotchCat.app.new.* (> 1h) swept")
    expect(fm.fileExists(atPath: freshSwap.path), "recent .NotchCat.app.new.* preserved")
}

runTest("testSecurityHardeningAuditFixes") {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nc-sec-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let stagingBase = root.appendingPathComponent("UpdateStaging", isDirectory: true)
    let opDir = stagingBase.appendingPathComponent("uuid-1", isDirectory: true)
    try fm.createDirectory(at: opDir, withIntermediateDirectories: true)

    // H1: validatedReadyPath allows stagingBase/uuid-1/ready.json and blocks escapes/symlinks
    let validReady = opDir.appendingPathComponent("ready.json").path
    expect(UpdateManager.validatedReadyPath(validReady, within: stagingBase) != nil, "valid readyPath inside stagingBase allowed")
    expect(UpdateManager.validatedReadyPath("/tmp/evil-ready.json", within: stagingBase) == nil, "readyPath outside stagingBase rejected")
    expect(UpdateManager.validatedReadyPath(opDir.appendingPathComponent("other.json").path, within: stagingBase) == nil, "non-ready.json filename rejected")
    let symDir = stagingBase.appendingPathComponent("sym-op", isDirectory: true)
    try fm.createSymbolicLink(atPath: symDir.path, withDestinationPath: "/tmp")
    expect(UpdateManager.validatedReadyPath(symDir.appendingPathComponent("ready.json").path, within: stagingBase) == nil, "symlinked parent dir rejected")

    // H4: removePendingFile only deletes when nonce matches
    let pURL = stagingBase.appendingPathComponent("pending.json")
    let pData = try JSONEncoder().encode(PendingUpdateHandshake(nonce: "nonce-NEW", expectedVersion: "v1.2.1", readyPath: validReady))
    try pData.write(to: pURL)
    UpdateManager.removePendingFile(at: pURL, ifMatchingNonce: "nonce-OLD")
    expect(fm.fileExists(atPath: pURL.path), "mismatched nonce does NOT delete pending.json")
    UpdateManager.removePendingFile(at: pURL, ifMatchingNonce: "nonce-NEW")
    expect(!fm.fileExists(atPath: pURL.path), "matching nonce deletes pending.json")

    // M2: validateCLIPaths rejects arbitrary directories
    let appSup = UpdateManager.appSupportDir
    let sBase = UpdateManager.stagingBaseDir
    expect(
        UpdateApplier.validateCLIPaths(
            targetURL: URL(fileURLWithPath: "/Applications/NotchCat.app"),
            stagedURL: URL(fileURLWithPath: "/Applications/.NotchCat.app.new.abc"),
            stagingDir: sBase.appendingPathComponent("abc"),
            pendingURL: sBase.appendingPathComponent("pending.json"),
            rollbackURL: appSup.appendingPathComponent("update-rollback.json")
        ),
        "valid CLI paths accepted"
    )
    expect(
        !UpdateApplier.validateCLIPaths(
            targetURL: URL(fileURLWithPath: "/Applications/Safari.app"),
            stagedURL: URL(fileURLWithPath: "/Applications/.NotchCat.app.new.abc"),
            stagingDir: sBase.appendingPathComponent("abc"),
            pendingURL: sBase.appendingPathComponent("pending.json"),
            rollbackURL: appSup.appendingPathComponent("update-rollback.json")
        ),
        "arbitrary target bundle rejected"
    )
    expect(
        !UpdateApplier.validateCLIPaths(
            targetURL: URL(fileURLWithPath: "/Applications/NotchCat.app"),
            stagedURL: URL(fileURLWithPath: "/Applications/.NotchCat.app.new.abc"),
            stagingDir: URL(fileURLWithPath: "/tmp/arbitrary"),
            pendingURL: sBase.appendingPathComponent("pending.json"),
            rollbackURL: appSup.appendingPathComponent("update-rollback.json")
        ),
        "arbitrary stagingDir rejected"
    )

    // Low: user:pass@ URL rejected
    expect(!UpdateManager.isAllowedRemoteURL(URL(string: "https://user:pass@github.com/Miracle200606/notchcat")!), "credentialed URL rejected")

    // M4: setuid bit on NotchCat binary rejected
    let suidDir = root.appendingPathComponent("suid-case")
    let suidApp = suidDir.appendingPathComponent("NotchCat.app")
    let suidMacOS = suidApp.appendingPathComponent("Contents/MacOS")
    try fm.createDirectory(at: suidMacOS, withIntermediateDirectories: true)
    let plist: [String: Any] = [
        "CFBundleIdentifier": "local.miracle200606.NotchCat",
        "CFBundleExecutable": "NotchCat",
        "CFBundleShortVersionString": "1.2.1",
        "CFBundleVersion": "1103",
        "LSMinimumSystemVersion": "15.0"
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: suidApp.appendingPathComponent("Contents/Info.plist"))
    for bin in ["NotchCat", "notchcat-hook"] {
        let p = suidMacOS.appendingPathComponent(bin)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: p)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.path)
    }
    _ = chmod(suidMacOS.appendingPathComponent("NotchCat").path, 0o4755)
    expect(UpdateManager.validateExtractedBundle(extractDir: suidDir, expectedTag: "v1.2.1", verifyCodesign: false) != nil, "setuid executable rejected")

    // M9: manual check stays alive when auto-update toggle is turned OFF
    let (ud, suite) = makeIsolatedDefaults()
    defer { ud.removePersistentDomain(forName: suite) }
    let k1 = Curve25519.Signing.PrivateKey()
    let pub1 = k1.publicKey.rawRepresentation.base64EncodedString()
    let (_, d130) = try makeSignedManifest(tag: "v1.3.0", payload: Data("z".utf8), privateKey: k1)
    MockURLProtocol.handler = { req in
        (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, d130)
    }
    let mgr = UpdateManager(
        currentVersionOverride: "1.2.0",
        publicKeysOverride: [pub1],
        defaults: ud,
        sessionConfiguration: makeMockSessionConfig()
    )
    mgr.checkForUpdates(manual: true)
    mgr.isAutoCheckEnabled = false
    let arrived = waitUntil(timeout: 1.5) {
        if case .available = mgr.state { return true }
        return false
    }
    expect(arrived, "manual check is not killed by disabling background auto-check")

    // M1: non-2xx archive download cancels cleanly without hanging/failing badly
    do {
        let (ud2, suite2) = makeIsolatedDefaults()
        defer { ud2.removePersistentDomain(forName: suite2) }
        ud2.set(0.0, forKey: UpdateManager.lastCheckAtKey)
        let (m130, d130m) = try makeSignedManifest(tag: "v1.3.0", payload: Data("zip-bytes".utf8), privateKey: k1)
        MockURLProtocol.handler = { req in
            if req.url!.lastPathComponent == "update-v1.json" {
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, d130m)
            }
            return (HTTPURLResponse(url: req.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!, Data(repeating: 0x41, count: 65536))
        }
        let mgr2 = UpdateManager(
            currentVersionOverride: "1.2.0",
            publicKeysOverride: [pub1],
            defaults: ud2,
            sessionConfiguration: makeMockSessionConfig()
        )
        mgr2.forceStateForTesting(.available(m130, bannerDismissed: false))
        mgr2.startInstall()
        let failed = waitUntil(timeout: 2.0) {
            if case .failed(let msg, _) = mgr2.state {
                return msg.contains("502")
            }
            return false
        }
        expect(failed, "non-2xx download surfaces HTTP 502 immediately without buffering full body")
    }

    // M7: SoundManager NaN volume guard & 7 pre-prepared effects
    let sm = SoundManager()
    let origVol = UserDefaults.standard.object(forKey: "NotchCatSoundVolume")
    defer {
        if let origVol {
            UserDefaults.standard.set(origVol, forKey: "NotchCatSoundVolume")
        } else {
            UserDefaults.standard.removeObject(forKey: "NotchCatSoundVolume")
        }
    }
    UserDefaults.standard.set(Float.nan, forKey: "NotchCatSoundVolume")
    expect(sm.volume.isFinite && abs(sm.volume - 0.70) < 0.001, "SoundManager guards against NaN volume (does not jump to 1.0)")
    expect(SoundManager.Effect.allCases.count == 7, "all 7 sound effects present")
    sm.shutdown()
}

print("Total assertions: \(totalTests), Failed: \(failedTests)")
exit(failedTests == 0 ? 0 : 1)
    }
}

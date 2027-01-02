import AppKit
import QuartzCore

/// Dedicated non-activating panel subclass for MacBook notch overlays.
/// - `constrainFrameRect` returns the exact requested rect so macOS NEVER shoves the notch panel
///   down below the menu bar during Fullscreen / Space transitions.
/// - `canBecomeKey` / `canBecomeMain` stay `false` so interacting with NotchCat inside a Fullscreen
///   Space never yanks macOS back to a Desktop Space.
private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Pure #000000 Dynamic-Island extension fused seamlessly into the LEFT edge of the MacBook notch.
/// - Resting: flat seam on both top AND bottom directly into the hardware notch (ZERO right-side dent!).
/// - Expanding: slides horizontally out from the notch first, then drops straight down with a gentle spring.
/// - Collapsing: waits 0.9s, retracts straight UP flush with the notch bottom first, then slides horizontally back into the resting wing (click outside / Esc collapses immediately).
final class NotchCatPanelController: NSObject, NSGestureRecognizerDelegate {
    struct RestingSilhouetteGeometry: Equatable {
        let visualRect: NSRect
        let triggerRect: NSRect
        let rightShoulder: CGFloat
        let rightBottomRadius: CGFloat
        let cameraCenterX: CGFloat
    }

    private static let virtualNotchDefaultsKey = "NotchCatVirtualNotchEnabledV1"
    private static let wingWidth: CGFloat = 62
    private static let restingShoulder: CGFloat = 9
    private static let expandedShoulder: CGFloat = 14
    private static let pillBottomRadius: CGFloat = 11
    private static let cardBottomRadius: CGFloat = 22
    private static let cardTotalWidth: CGFloat = 312
    private static let baseCardDropBelowBar: CGFloat = 190
    private static let expandedUpdateCardDropBelowBar: CGFloat = 228
    private static let panelWidth: CGFloat = 372
    private static let panelHeight: CGFloat = 282
    private static let hoverLeaveDelay: TimeInterval = 0.90 // grace delay before folding back
    private static let doneAutoHoldDelay: TimeInterval = 4.80 // hold auto-expanded done card for quick click

    private static let catCanonicalWidth: CGFloat = 96.0
    private static let catCanonicalHeight: CGFloat = 84.0
    private static let catRestingScale: CGFloat = 0.375 // 1.5 / 4.0 -> exact 3×3 Retina px per art pixel!

    private let store: SessionStateStore
    private let updateManager: UpdateManager
    private let quotaTracker: AgentQuotaTracker
    private let sounds = SoundManager()
    private let music = AppleMusicController()
    private let panel: NotchPanel
    private let container = NSView()
    private let islandShapeLayer = CAShapeLayer()
    private let contentMaskLayer = CAShapeLayer()
    private let islandView = NSView()

    private let heroCat = CatView()
    private let pillDot = PixelLedDotView()
    private let cameraLensView = NotchCameraLensView()
    private var isVirtualNotchEnabled: Bool = NotchCatPanelController.loadVirtualNotchEnabled()

    private let cardContent = NSView()
    private let trafficLightBadge = PixelTrafficLightView()
    private let activityRow = PixelActivityRowView()
    private let elapsedLabel = NSTextField(labelWithString: "")
    private let quotaBar = PixelQuotaBarView()
    private let musicBar = DarkPixelBoxView()
    private let musicArtworkView = AnimatedArtworkView()
    private let musicTitleLabel = NSTextField(labelWithString: "Apple Music")
    private let musicArtistLabel = NSTextField(labelWithString: "未在播放 · 点 ▶ 启动")
    private let musicPrevButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let musicPlayPauseButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let musicNextButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let updateBannerView = UpdateBannerView()
    private let openButton = AnimatedPillButton(title: "打开 Antigravity", target: nil, action: nil)
    private var lastMusicPlayingState: Bool?
    private var isUpdateBannerVisible = false
    private var updateAutoCloseWork: DispatchWorkItem?
    private var volumePreviewWork: DispatchWorkItem?
    private var suppressNextMenuCloseCollapse = false

    private let pixelMenu = PixelContextMenu()
    private let quotaTooltip = PixelQuotaTooltipPanel()
    private var lastAppliedState: CatSessionState?
    private var lastAppliedSource: AgentSource?
    private var musicPhase: Double = 0
    private var musicSwayIntensity: CGFloat = 0

    // Tactile GPU squash-and-stretch + joyful wiggle when clicking/petting the cat
    private var petAnimActive = false
    private var petAnimElapsed: TimeInterval = 0
    private var petAnimDir: CGFloat = 1.0
    private static let petAnimDuration: TimeInterval = 0.58

    // Playful drop-from-top-of-notch entrance animation on app launch / reboot
    private var entranceAnimActive = false
    private var entranceAnimElapsed: TimeInterval = 0
    private static let entranceAnimDuration: TimeInterval = 0.72

    // Finite-duration Apple-curve two-stage orthogonal choreography (zero asymptotic 1-px tail crawl,
    // zero mechanical corner stall, 120 Hz ProMotion while animating -> 30 Hz when settled):
    // - Expand:   width 0->1 (0.18s) with gentle handoff into drop 0->1 (starts at 0.13s, 0.26s subtle cushion)
    // - Collapse: drop 1->0 (0.21s straight up) with fluid handoff into width 1->0 (starts at 0.18s, 0.21s)
    private var isExpanded = false
    private var widthVal: CGFloat = 0
    private var dropVal: CGFloat = 0
    private var animActive = false
    private var animExpanding = false
    private var animElapsed: TimeInterval = 0
    private var widthStartVal: CGFloat = 0
    private var widthDelay: TimeInterval = 0
    private var widthDuration: TimeInterval = 0.20
    private var dropStartVal: CGFloat = 0
    private var dropDelay: TimeInterval = 0
    private var dropDuration: TimeInterval = 0.24
    private enum RefreshMode: Equatable {
        case high   // 120 Hz during expand/collapse & pet spring choreography
        case normal // 30 Hz when awake & tracking cursor/music/agent work
        case nap    // 1 Hz low-power safety tick while resting mini-cat sleeps with eyes closed
    }

    private static let restNapDelay: TimeInterval = 6.0

    private var refreshMode: RefreshMode = .normal
    private var currentCatVisualRect = NSRect.zero
    private var lastMouseLocation: NSPoint = NSEvent.mouseLocation
    private var lastMouseMoveAt: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var napWakeMonitor: Any?
    private var localNapWakeMonitor: Any?

    private var pointerInside = false
    private var isMenuOpen = false
    private var screenAsleep = false

    private var hoverOpenWork: DispatchWorkItem?
    private var hoverCloseWork: DispatchWorkItem?
    private var autoCloseWork: DispatchWorkItem?
    private var frameTimer: Timer?
    private var elapsedTimer: Timer?
    private var lastTickTime: TimeInterval = ProcessInfo.processInfo.systemUptime

    private var outsideClickMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var screenChangeObserver: NSObjectProtocol?
    private var spaceChangeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private var barHeight: CGFloat = 37.5
    private var notchWidth: CGFloat = 208
    private var islandRightEdgeLocalX: CGFloat = 0
    private var notchLeftLocalX: CGFloat = 0

    init(store: SessionStateStore, updateManager: UpdateManager, quotaTracker: AgentQuotaTracker = AgentQuotaTracker()) {
        self.store = store
        self.updateManager = updateManager
        self.quotaTracker = quotaTracker
        self.panel = NotchPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        setupPanel()
        setupViews()
        setupMenu()
        repositionPanel()
        setupNotifications()
        apply(snapshot: store.snapshot)
        apply(musicInfo: music.info)
        apply(updateState: updateManager.state, previousState: nil)
        refreshQuotaBar()

        store.onChange = { [weak self] snap in
            self?.apply(snapshot: snap)
        }
        quotaTracker.onChange = { [weak self] in
            self?.refreshQuotaBar()
        }
        music.onChange = { [weak self] info in
            self?.apply(musicInfo: info)
        }
        var lastUpdateState: UpdateState = updateManager.state
        updateManager.onStateChange = { [weak self] newState in
            let prev = lastUpdateState
            lastUpdateState = newState
            self?.apply(updateState: newState, previousState: prev)
        }
        updateManager.onBeforeTerminate = { [weak self] in
            self?.pixelMenu.dismiss(animated: false)
        }
        startFrameTimer()
    }

    func shutdown() {
        quotaTooltip.hide()
        pixelMenu.dismiss(animated: false)
        stopTimers()
        removeExpandedMonitors()
        sounds.shutdown()
        music.shutdown()
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
        let wsnc = NSWorkspace.shared.notificationCenter
        if let spaceChangeObserver { wsnc.removeObserver(spaceChangeObserver); self.spaceChangeObserver = nil }
        if let sleepObserver { wsnc.removeObserver(sleepObserver); self.sleepObserver = nil }
        if let wakeObserver { wsnc.removeObserver(wakeObserver); self.wakeObserver = nil }
        panel.orderOut(nil)
    }

    private func setupPanel() {
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        // Avoid combining `.stationary` with `.fullScreenAuxiliary` — on macOS 15 that combo
        // causes panels to detach, freeze, or vanish during Fullscreen Space swipes.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.contentView = container
        container.wantsLayer = true
    }

    private func setupViews() {
        islandShapeLayer.fillColor = NSColor.black.cgColor
        islandShapeLayer.strokeColor = nil
        container.layer?.addSublayer(islandShapeLayer)

        islandView.wantsLayer = true
        contentMaskLayer.fillColor = NSColor.black.cgColor
        contentMaskLayer.strokeColor = nil
        islandView.layer?.mask = contentMaskLayer
        container.addSubview(islandView)

        heroCat.bodyReveal = 0
        heroCat.frame = NSRect(x: 0, y: 0, width: Self.catCanonicalWidth, height: Self.catCanonicalHeight)
        heroCat.wantsLayer = true
        heroCat.layer?.magnificationFilter = .nearest
        heroCat.layer?.minificationFilter = .nearest
        pillDot.wantsLayer = true
        cameraLensView.wantsLayer = true

        cardContent.wantsLayer = true
        cardContent.alphaValue = 0
        cardContent.isHidden = true

        trafficLightBadge.wantsLayer = true
        activityRow.wantsLayer = true

        PixelFont.registerIfNeeded()

        elapsedLabel.font = PixelFont.ofSize(11)
        elapsedLabel.textColor = DarkPixelTheme.textMuted
        elapsedLabel.alignment = .right
        elapsedLabel.maximumNumberOfLines = 1
        elapsedLabel.usesSingleLineMode = true

        quotaBar.wantsLayer = true
        quotaBar.onClick = { [weak self] in
            self?.handleQuotaBarClick()
        }

        // Seamless pure-monochrome carbon-black Apple Music bar (echoes outer notch unity!)
        musicBar.wantsLayer = true
        musicBar.pixelRadius = 6
        musicBar.showRivets = false

        // Unified pixel-tile album artwork button (border + art + ♪ scale together as one crisp keycap!)
        musicArtworkView.pixelRadius = 3

        musicTitleLabel.font = PixelFont.ofSize(12)
        musicTitleLabel.textColor = DarkPixelTheme.textPrimary
        musicTitleLabel.lineBreakMode = .byTruncatingTail
        musicTitleLabel.maximumNumberOfLines = 1
        musicTitleLabel.usesSingleLineMode = true
        musicTitleLabel.cell?.truncatesLastVisibleLine = true

        musicArtistLabel.font = PixelFont.ofSize(12)
        musicArtistLabel.textColor = DarkPixelTheme.textMuted
        musicArtistLabel.lineBreakMode = .byTruncatingTail
        musicArtistLabel.maximumNumberOfLines = 1
        musicArtistLabel.usesSingleLineMode = true
        musicArtistLabel.cell?.truncatesLastVisibleLine = true

        styleMusicControlButton(musicPrevButton, icon: .prev, emphasized: false)
        musicPrevButton.target = self
        musicPrevButton.action = #selector(musicPrevious)

        styleMusicControlButton(musicPlayPauseButton, icon: .play, emphasized: true)
        musicPlayPauseButton.target = self
        musicPlayPauseButton.action = #selector(musicTogglePlayPause)

        styleMusicControlButton(musicNextButton, icon: .next, emphasized: false)
        musicNextButton.target = self
        musicNextButton.action = #selector(musicNext)

        musicArtworkView.onClick = { [weak self] in
            self?.openAppleMusic()
        }

        styleButton(openButton, title: "打开 Antigravity", primary: true, icon: .antigravity, pixelRadius: 10)
        openButton.target = self
        openButton.action = #selector(openAntigravity)
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") == nil {
            openButton.isEnabled = false
        }

        islandView.addSubview(cardContent)
        islandView.addSubview(cameraLensView)
        islandView.addSubview(pillDot)
        islandView.addSubview(heroCat)

        cardContent.addSubview(trafficLightBadge)
        cardContent.addSubview(elapsedLabel)
        cardContent.addSubview(activityRow)
        cardContent.addSubview(quotaBar)
        cardContent.addSubview(musicBar)
        musicBar.addSubview(musicArtworkView)
        musicBar.addSubview(musicTitleLabel)
        musicBar.addSubview(musicArtistLabel)
        musicBar.addSubview(musicPrevButton)
        musicBar.addSubview(musicPlayPauseButton)
        musicBar.addSubview(musicNextButton)

        updateBannerView.isHidden = true
        updateBannerView.onPrimaryAction = { [weak self] in
            self?.handleUpdateBannerPrimary()
        }
        updateBannerView.onSecondaryAction = { [weak self] in
            self?.updateManager.openReleasePage()
        }
        updateBannerView.onDismiss = { [weak self] in
            self?.updateManager.dismissBannerForSession()
        }
        cardContent.addSubview(updateBannerView)

        cardContent.addSubview(openButton)

        let islandClick = NSClickGestureRecognizer(target: self, action: #selector(handleIslandClick(_:)))
        islandClick.buttonMask = 0x1
        islandClick.delegate = self
        islandView.addGestureRecognizer(islandClick)

        let rightClick = NSClickGestureRecognizer(target: self, action: #selector(handleRightClick(_:)))
        rightClick.buttonMask = 0x2
        islandView.addGestureRecognizer(rightClick)

        panel.orderFrontRegardless()
    }

    private func styleButton(_ button: AnimatedPillButton, title: String, primary: Bool, icon: StardewTheme.PixelIcon?, pixelRadius: Int = 2) {
        button.title = title
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.font = PixelFont.ofSize(12)
        button.pixelStyle = primary ? .primary : .secondary
        button.pixelRadius = pixelRadius
        button.pixelIcon = icon
        button.pixelIconSize = 1.0
        button.hoverScale = 1.022
        button.pressScale = 0.968
        button.hoverLiftY = 1.0
        button.pressDropY = -1.2
    }

    private func styleMusicControlButton(_ button: AnimatedPillButton, icon: StardewTheme.PixelIcon, emphasized: Bool) {
        button.title = ""
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.pixelStyle = emphasized ? .mediaEmphasized : .ghost
        button.pixelRadius = emphasized ? 4 : 3
        button.pixelIcon = icon
        button.pixelIconSize = 1.5
        button.hoverScale = emphasized ? 1.09 : 1.10
        button.pressScale = 0.88
        button.hoverLiftY = 1.0
        button.pressDropY = -1.0
    }

    private func setupMenu() {
        pixelMenu.onWillOpen = { [weak self] in
            guard let self else { return }
            self.quotaTooltip.hide()
            self.isMenuOpen = true
            self.hoverCloseWork?.cancel(); self.hoverCloseWork = nil
            self.autoCloseWork?.cancel(); self.autoCloseWork = nil
            self.updateAutoCloseWork?.cancel(); self.updateAutoCloseWork = nil
            self.refreshMenuState()
        }
        pixelMenu.onDidClose = { [weak self] in
            guard let self else { return }
            self.isMenuOpen = false
            let suppress = self.suppressNextMenuCloseCollapse
            self.suppressNextMenuCloseCollapse = false
            guard !suppress else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isExpanded, !self.isMenuOpen else { return }
                let mouse = NSEvent.mouseLocation
                let active = self.screenRect(for: self.currentExpandedRect()).insetBy(dx: -4, dy: -4)
                let trigger = self.screenRect(for: self.currentRestingTriggerRect()).insetBy(dx: -4, dy: -4)
                let inside = active.contains(mouse) || trigger.contains(mouse)
                self.pointerInside = inside
                if !inside {
                    self.handleHoverChange(inside: false)
                }
            }
        }
        pixelMenu.submenuEntriesProvider = { [weak self] in
            guard let self else { return [] }
            return CatBreed.allCases.map { breed in
                .breedOption(breed: breed, selected: breed == self.heroCat.breed) { [weak self] in
                    self?.applySelectedBreed(breed)
                }
            }
        }
        refreshMenuState()
    }

    private func buildPixelMenuEntries() -> [PixelMenuEntry] {
        let snap = store.snapshot
        let ver = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        let m = music.info
        let musicTitle: String
        if !m.title.isEmpty {
            let shortTitle = m.title.count > 16 ? String(m.title.prefix(15)) + "…" : m.title
            musicTitle = m.isPlaying ? "正在播放 · \(shortTitle)" : "已暂停 · \(shortTitle)"
        } else {
            musicTitle = "Apple Music"
        }

        let effectiveVol = sounds.isEnabled ? Int((sounds.volume * 100.0).rounded()) : 0
        let isMuted = !sounds.isEnabled || sounds.volume <= 0.005

        let sourceStatus: (AgentSource) -> String = { [weak self] src in
            guard let self else { return "" }
            let st = self.store.channelState(for: src)
            if st != .idle { return " · \(st.label)" }
            return AgentSource.isRunningOnSystem(src) ? " · 运行中" : ""
        }

        var entries: [PixelMenuEntry] = [
            .header(text: "NotchCat v\(ver)", leftIcon: nil, rightIcon: nil),
            .divider,
            .action(
                id: "open",
                title: snap.activeSource.openButtonTitle,
                icon: snap.activeSource == .codex ? .chatgpt : .antigravity,
                enabled: snap.activeSource.resolveAppURL() != nil
            ) { [weak self] in
                self?.openAntigravity()
            },
            .action(id: "reset", title: "重置为空闲", icon: .reset) { [weak self] in
                self?.resetIdle()
            },
            .divider,
            .section(title: "助手来源", icon: .star),
            .action(
                id: "src_auto",
                title: "自动切换（优先工作中）",
                icon: .star,
                checked: snap.selectionMode == .auto
            ) { [weak self] in
                self?.store.setSelectionMode(.auto)
                self?.refreshMenuState()
            },
            .action(
                id: "src_agy",
                title: "Antigravity\(sourceStatus(.antigravity))",
                icon: .antigravity,
                checked: snap.selectionMode == .manual(.antigravity)
            ) { [weak self] in
                self?.store.setSelectionMode(.manual(.antigravity))
                self?.refreshMenuState()
            },
            .action(
                id: "src_codex",
                title: "ChatGPT / Codex\(sourceStatus(.codex))",
                icon: .chatgpt,
                checked: snap.selectionMode == .manual(.codex)
            ) { [weak self] in
                self?.store.setSelectionMode(.manual(.codex))
                self?.refreshMenuState()
            },
            .divider,
            .section(title: "额度周期", icon: .star),
            .action(
                id: "quota_5h",
                title: quotaWindowMenuTitle(for: .fiveHour, source: snap.activeSource),
                icon: .star,
                checked: quotaTracker.preferredWindow == .fiveHour
            ) { [weak self] in
                self?.setQuotaWindow(.fiveHour)
            },
            .action(
                id: "quota_7d",
                title: quotaWindowMenuTitle(for: .sevenDay, source: snap.activeSource),
                icon: .star,
                checked: quotaTracker.preferredWindow == .sevenDay
            ) { [weak self] in
                self?.setQuotaWindow(.sevenDay)
            },
            .divider,
            .action(
                id: "breed",
                title: "小猫品种（\(heroCat.breed.displayName)）",
                icon: .cat,
                hasSubmenu: true
            ),
            .action(
                id: "virtualNotch",
                title: "虚拟刘海与摄像头",
                icon: .star,
                checked: isVirtualNotchEnabled
            ) { [weak self] in
                self?.toggleVirtualNotch()
            },
            .divider,
            .section(title: musicTitle, icon: .note),
            .action(id: "play", title: m.isPlaying ? "暂停播放" : "播放音乐", icon: m.isPlaying ? .pause : .play) { [weak self] in
                self?.musicTogglePlayPause()
            },
            .action(id: "prev", title: "上一首", icon: .prev, enabled: m.isRunning) { [weak self] in
                self?.musicPrevious()
            },
            .action(id: "next", title: "下一首", icon: .next, enabled: m.isRunning) { [weak self] in
                self?.musicNext()
            },
            .action(id: "openMusic", title: "打开 Apple Music", icon: .note) { [weak self] in
                self?.openAppleMusic()
            },
            .divider,
            .section(title: "音效与音量", icon: isMuted ? .mute : .speaker),
            .action(id: "toggleSound", title: "开启音效", icon: .speaker, checked: !isMuted) { [weak self] in
                self?.toggleSound()
            },
            .volumeBar(
                percent: effectiveVol,
                isMuted: isMuted,
                onToggleMute: { [weak self] in self?.toggleSound() },
                onChange: { [weak self] pct in self?.applyVolumePercent(pct) }
            ),
            .divider,
            .section(title: "更新", icon: .star)
        ]

        // Update section items matching all 9 states
        switch updateManager.state {
        case .idle:
            entries.append(.action(id: "upd", title: "检查更新…", icon: .download) { [weak self] in
                self?.handleUpdateMenuPrimary()
            })
        case .checking:
            entries.append(.action(id: "upd", title: "正在检查更新…", icon: .star, enabled: false))
        case .upToDate(let v):
            entries.append(.action(id: "upd", title: "已是最新 (v\(v))", icon: .check, enabled: false))
        case .available(let manifest, _):
            entries.append(.action(id: "upd", title: "一键更新至 \(manifest.tag)", icon: .download) { [weak self] in
                self?.handleUpdateMenuPrimary()
            })
            entries.append(.action(id: "skip", title: "跳过 \(manifest.tag)", icon: .skip) { [weak self] in
                self?.skipUpdateVersion()
            })
            entries.append(.action(id: "notes", title: "查看更新说明", icon: .globe) { [weak self] in
                self?.openUpdateReleaseNotes()
            })
        case .downloading(let manifest, let progress):
            let pct = Int((progress * 100.0).rounded())
            entries.append(.action(id: "upd", title: "下载 \(manifest.tag) \(pct)% · 取消", icon: .close) { [weak self] in
                self?.handleUpdateMenuPrimary()
            })
        case .verifying(let manifest):
            entries.append(.action(id: "upd", title: "校验 \(manifest.tag) · 取消", icon: .close) { [weak self] in
                self?.handleUpdateMenuPrimary()
            })
        case .installing(let manifest):
            entries.append(.action(id: "upd", title: "准备重启至 \(manifest.tag)…", icon: .check, enabled: false))
        case .manualRequired:
            entries.append(.action(id: "upd", title: "前往 GitHub 手动下载…", icon: .globe) { [weak self] in
                self?.handleUpdateMenuPrimary()
            })
        case .failed(_, let manifest):
            entries.append(.action(id: "upd", title: "更新失败 · 重试检查", icon: .warning) { [weak self] in
                self?.handleUpdateMenuPrimary()
            })
            if manifest != nil {
                entries.append(.action(id: "notes", title: "查看更新说明", icon: .globe) { [weak self] in
                    self?.openUpdateReleaseNotes()
                })
            }
        }

        let isInstalling: Bool
        if case .installing = updateManager.state { isInstalling = true } else { isInstalling = false }
        entries.append(.action(
            id: "autoUpd",
            title: "自动检测更新",
            icon: .star,
            enabled: !isInstalling,
            checked: updateManager.isAutoCheckEnabled
        ) { [weak self] in
            self?.toggleAutoUpdate()
        })

        entries.append(.divider)
        entries.append(.action(id: "quit", title: "退出 NotchCat", icon: .exit) { [weak self] in
            self?.quitApp()
        })

        return entries
    }

    private func refreshMenuState() {
        let src = store.snapshot.activeSource
        openButton.title = src.openButtonTitle
        openButton.isEnabled = (src.resolveAppURL() != nil)
        if pixelMenu.isOpen {
            pixelMenu.updateEntries(buildPixelMenuEntries())
        }
    }

    private func refreshUpdateMenuState() {
        if pixelMenu.isOpen {
            pixelMenu.updateEntries(buildPixelMenuEntries())
        }
    }

    private func applySelectedBreed(_ breed: CatBreed) {
        CatBreed.saved = breed
        heroCat.breed = breed
        refreshMenuState()
        triggerPetBounce()
        heroCat.triggerBreedGreeting()
        if !screenAsleep {
            sounds.play(.open, ignoreCooldown: true)
        }
    }

    private func applyVolumePercent(_ pct: Int) {
        let clamped = max(0, min(100, pct))
        sounds.volume = Float(clamped) / 100.0
        sounds.isEnabled = clamped > 0
        volumePreviewWork?.cancel()
        volumePreviewWork = nil
        if clamped > 0 {
            let work = DispatchWorkItem { [weak self] in
                self?.sounds.play(.open)
            }
            volumePreviewWork = work
            RunLoop.main.add(Timer(fire: Date().addingTimeInterval(0.16), interval: 0, repeats: false) { _ in
                work.perform()
            }, forMode: .common)
        }
    }

    private func setupNotifications() {
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.repositionPanel()
        }
        let wsnc = NSWorkspace.shared.notificationCenter
        spaceChangeObserver = wsnc.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.handleActiveSpaceDidChange()
        }
        sleepObserver = wsnc.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.screenAsleep = true
            self?.sounds.setScreenAsleep(true)
            self?.stopTimers()
        }
        wakeObserver = wsnc.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.screenAsleep = false
            self?.sounds.setScreenAsleep(false)
            self?.repositionPanel()
            self?.panel.orderFrontRegardless()
            self?.wakeFromNap()
            self?.startFrameTimer()
            self?.quotaTracker.refreshAntigravityQuotaIfNeeded()
            self?.quotaTracker.refreshCodexPlanQuotaIfNeeded()
        }
    }

    /// Plays the cute drop-from-above entrance animation once the main run loop & WindowServer are ready,
    /// guaranteeing the cat appears cleanly on launch/reboot without requiring the user to hover the notch.
    func playStartupEntrance() {
        guard !screenAsleep else { return }
        repositionPanel()
        panel.orderFrontRegardless()
        guard !isExpanded else { return }
        entranceAnimActive = true
        entranceAnimElapsed = 0
        wakeFromNap()
        setRefreshMode(.high)
        updateGeometry(widthRaw: widthVal, dropRaw: dropVal)
        heroCat.needsDisplay = true
    }

    /// Safety visibility re-assertion after macOS login/reboot settles WindowServer floating levels.
    func ensureVisibleOnNotch() {
        guard !screenAsleep else { return }
        repositionPanel()
        panel.orderFrontRegardless()
        heroCat.needsDisplay = true
    }

    private func handleActiveSpaceDidChange() {
        suppressNextMenuCloseCollapse = false
        if isMenuOpen {
            pixelMenu.dismiss(animated: false)
            isMenuOpen = false
        }
        if isExpanded {
            setExpanded(false, silent: true)
        }
        repositionPanel()
        panel.orderFrontRegardless()
        // Re-assert frame & z-order once macOS finishes the Fullscreen Space transition animation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.screenAsleep else { return }
            self.repositionPanel()
            self.panel.orderFrontRegardless()
        }
    }

    private func repositionPanel() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let sf = screen.frame
        if screen.safeAreaInsets.top > 0 {
            barHeight = screen.safeAreaInsets.top
        } else if barHeight <= 0 {
            barHeight = 24.0
        }

        let notchLeftScreenX: CGFloat
        let notchRightScreenX: CGFloat
        if let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea,
           leftArea.width > 0, rightArea.width > 0 {
            notchLeftScreenX = leftArea.maxX
            notchRightScreenX = rightArea.minX
            notchWidth = notchRightScreenX - notchLeftScreenX
        } else {
            notchWidth = 180
            notchLeftScreenX = sf.midX - notchWidth / 2
            notchRightScreenX = sf.midX + notchWidth / 2
        }

        let panelRightX = notchRightScreenX + Self.expandedShoulder + 6.0
        let panelX = panelRightX - Self.panelWidth
        let panelY = sf.maxY - Self.panelHeight
        panel.setFrame(NSRect(x: panelX, y: panelY, width: Self.panelWidth, height: Self.panelHeight), display: true)
        panel.orderFrontRegardless()

        islandRightEdgeLocalX = notchRightScreenX - panelX
        notchLeftLocalX = notchLeftScreenX - panelX
        islandView.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight)

        updateGeometry(widthRaw: widthVal, dropRaw: dropVal)
    }

    /// Smooth cubic-Bézier notch silhouette (Apple continuous-corner feel):
    /// - Uses soft superellipse-like cubic Bézier curves for BOTH the top concave ears (k = 0.62)
    ///   and the bottom convex corners (k = 0.58) so the left edge flows like liquid black glass.
    /// - When `rightBottomRadius == 0` (resting or flush horizontal glide), bottom AND top edges run
    ///   FLAT directly into the physical notch black block — ZERO dent or seam notch on the right side!
    private func makeNotchPath(
        left: CGFloat,
        right: CGFloat,
        bottom: CGFloat,
        top: CGFloat,
        leftShoulder: CGFloat,
        rightShoulder: CGFloat,
        leftBottomRadius: CGFloat,
        rightBottomRadius: CGFloat
    ) -> CGPath {
        let p = CGMutablePath()
        let maxR = max(0, min((right - left) * 0.45, (top - bottom) * 0.65))
        let lsr = max(0, min(leftShoulder, (top - bottom) * 0.45))
        let rsr = max(0, min(rightShoulder, (top - bottom) * 0.45))
        let lbr = max(0, min(leftBottomRadius, maxR))
        let rbr = max(0, min(rightBottomRadius, maxR))
        let earK: CGFloat = 0.62
        let cornerK: CGFloat = 0.58

        p.move(to: CGPoint(x: left - lsr, y: top))
        // Top-left smooth concave cubic Bézier ear
        if lsr > 0.2 {
            p.addCurve(
                to: CGPoint(x: left, y: top - lsr),
                control1: CGPoint(x: left - lsr * (1.0 - earK), y: top),
                control2: CGPoint(x: left, y: top - lsr * (1.0 - earK))
            )
        } else {
            p.addLine(to: CGPoint(x: left, y: top))
        }
        // Left vertical edge -> bottom-left smooth continuous convex corner
        p.addLine(to: CGPoint(x: left, y: bottom + lbr))
        if lbr > 0.2 {
            p.addCurve(
                to: CGPoint(x: left + lbr, y: bottom),
                control1: CGPoint(x: left, y: bottom + lbr * (1.0 - cornerK)),
                control2: CGPoint(x: left + lbr * (1.0 - cornerK), y: bottom)
            )
        } else {
            p.addLine(to: CGPoint(x: left, y: bottom))
        }
        // Bottom edge straight across
        p.addLine(to: CGPoint(x: right - rbr, y: bottom))
        if rbr > 0.2 {
            p.addCurve(
                to: CGPoint(x: right, y: bottom + rbr),
                control1: CGPoint(x: right - rbr * (1.0 - cornerK), y: bottom),
                control2: CGPoint(x: right, y: bottom + rbr * (1.0 - cornerK))
            )
        } else {
            // Flat straight into the dead hardware notch — ZERO dent!
            p.addLine(to: CGPoint(x: right, y: bottom))
        }
        // Right vertical edge -> top-right concave cubic Bézier ear (only when dropped below notch)
        if rsr > 0.2 {
            p.addLine(to: CGPoint(x: right, y: top - rsr))
            p.addCurve(
                to: CGPoint(x: right + rsr, y: top),
                control1: CGPoint(x: right, y: top - rsr * (1.0 - earK)),
                control2: CGPoint(x: right + rsr * (1.0 - earK), y: top)
            )
        } else {
            p.addLine(to: CGPoint(x: right, y: top))
        }
        p.closeSubpath()
        return p
    }

    static func loadVirtualNotchEnabled(from defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: virtualNotchDefaultsKey) != nil else {
            return true
        }
        return defaults.bool(forKey: virtualNotchDefaultsKey)
    }

    static func saveVirtualNotchEnabled(_ enabled: Bool, to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: virtualNotchDefaultsKey)
    }

    static func restingSilhouetteGeometry(
        notchLeftLocalX: CGFloat,
        islandRightEdgeLocalX: CGFloat,
        barHeight: CGFloat,
        virtualNotchEnabled: Bool,
        widthProgress: CGFloat,
        dropProgress: CGFloat
    ) -> RestingSilhouetteGeometry {
        _ = widthProgress
        let dt = max(0, min(1, dropProgress))
        let left = notchLeftLocalX - Self.wingWidth
        let bottom = Self.panelHeight - barHeight
        let triggerRight = notchLeftLocalX + 16.0
        let triggerRect = NSRect(x: left, y: bottom, width: triggerRight - left, height: barHeight)

        let visualRight: CGFloat
        let rightShoulder: CGFloat
        let rightBottomRadius: CGFloat
        if virtualNotchEnabled {
            visualRight = max(notchLeftLocalX + 24.0, islandRightEdgeLocalX)
            rightShoulder = Self.restingShoulder + (Self.expandedShoulder - Self.restingShoulder) * dt
            rightBottomRadius = Self.pillBottomRadius + (Self.cardBottomRadius - Self.pillBottomRadius) * dt
        } else {
            visualRight = notchLeftLocalX + 24.0
            rightShoulder = Self.expandedShoulder * max(0, min(1, dt / 0.18))
            rightBottomRadius = Self.cardBottomRadius * max(0, min(1, dt / 0.24))
        }

        let visualRect = NSRect(x: left, y: bottom, width: visualRight - left, height: barHeight)
        let cameraCenterX = floor((notchLeftLocalX + islandRightEdgeLocalX) / 2.0)
        return RestingSilhouetteGeometry(
            visualRect: visualRect,
            triggerRect: triggerRect,
            rightShoulder: rightShoulder,
            rightBottomRadius: rightBottomRadius,
            cameraCenterX: cameraCenterX
        )
    }

    private func currentRestingTriggerRect() -> NSRect {
        Self.restingSilhouetteGeometry(
            notchLeftLocalX: notchLeftLocalX,
            islandRightEdgeLocalX: islandRightEdgeLocalX,
            barHeight: barHeight,
            virtualNotchEnabled: isVirtualNotchEnabled,
            widthProgress: widthVal,
            dropProgress: dropVal
        ).triggerRect
    }

    private var currentCardDropBelowBar: CGFloat {
        isUpdateBannerVisible ? Self.expandedUpdateCardDropBelowBar : Self.baseCardDropBelowBar
    }

    private func currentExpandedRect() -> NSRect {
        let right = islandRightEdgeLocalX
        let left = right - Self.cardTotalWidth
        let drop = currentCardDropBelowBar
        let bottom = Self.panelHeight - barHeight - drop
        return NSRect(x: left, y: bottom, width: right - left, height: barHeight + drop)
    }

    private func updateGeometry(widthRaw: CGFloat, dropRaw: CGFloat) {
        let wt = max(0, min(1, widthRaw))
        let dtShape = max(0, min(1.04, dropRaw))
        let dt = max(0, min(1, dropRaw))

        let restGeo = Self.restingSilhouetteGeometry(
            notchLeftLocalX: notchLeftLocalX,
            islandRightEdgeLocalX: islandRightEdgeLocalX,
            barHeight: barHeight,
            virtualNotchEnabled: isVirtualNotchEnabled,
            widthProgress: wt,
            dropProgress: dt
        )
        let r0 = restGeo.visualRect
        let r1 = currentExpandedRect()

        let left = r0.minX + (r1.minX - r0.minX) * wt
        let right = r0.maxX + (r1.maxX - r0.maxX) * wt
        let baseBottom = r0.minY + (r1.minY - r0.minY) * dtShape
        let top = Self.panelHeight

        // Startup drop-in animation: resting black wing slides down from top screen edge while mini-cat drops & bounces in!
        var entranceWingReveal: CGFloat = 1.0
        var entranceCatDropY: CGFloat = 0.0
        var entranceSX: CGFloat = 1.0
        var entranceSY: CGFloat = 1.0
        if entranceAnimActive && !isExpanded && wt < 0.01 && dt < 0.01 {
            let t = CGFloat(min(1.0, max(0.0, entranceAnimElapsed / Self.entranceAnimDuration)))
            let wingT = min(1.0, t / 0.34)
            entranceWingReveal = cubicBezier(wingT, 0.16, 1.0, 0.30, 1.0)

            let impactT: CGFloat = 0.38
            if t < impactT {
                // Free-fall from above the top edge of the MacBook notch under crisp gravity
                let u = t / impactT
                let fall = u * u
                entranceCatDropY = (barHeight + 22.0) * (1.0 - fall)
                // Slight vertical stretch while falling fast
                entranceSX = 1.0 - 0.08 * u
                entranceSY = 1.0 + 0.10 * u
            } else {
                // Playful springy squash-and-stretch landing bounce inside the notch!
                let u = (t - impactT) / (1.0 - impactT)
                let decay = CGFloat(exp(-Double(u) * 6.4))
                let osc = CGFloat(cos(Double(u) * .pi * 2.5))
                entranceSX = 1.0 + 0.22 * decay * osc
                entranceSY = 1.0 - 0.20 * decay * osc
                // Initial dip on impact followed by a joyful little rebound hop
                let hop = CGFloat(sin(min(1.0, Double(u) / 0.45) * .pi)) * CGFloat(exp(-Double(u) * 3.0))
                entranceCatDropY = -2.8 * decay * max(0, osc) + 4.5 * hop
            }
        }
        let bottom = top - (top - baseBottom) * entranceWingReveal

        // Left ear breathes smoothly from 9pt (hardware notch match) -> 10.5pt (horizontal) -> 14pt (expanded card)
        let leftShoulder = Self.restingShoulder + 1.5 * wt + (Self.expandedShoulder - Self.restingShoulder - 1.5) * dt
        // Bottom-left radius breathes gracefully 11pt -> 13.5pt during horizontal slide, then 13.5pt -> 22pt during drop
        let lbr = Self.pillBottomRadius + 2.5 * wt + (Self.cardBottomRadius - Self.pillBottomRadius - 2.5) * dt
        let rbr = restGeo.rightBottomRadius
        let rightShoulder = restGeo.rightShoulder

        let path = makeNotchPath(
            left: left, right: right, bottom: bottom, top: top,
            leftShoulder: leftShoulder,
            rightShoulder: rightShoulder,
            leftBottomRadius: lbr,
            rightBottomRadius: rbr
        )

        // Single continuous hero cat rendered at canonical 96×84 (px = 4.0) and scaled on the GPU
        // via CATransform3D inside the EXACT SAME CATransaction as the island silhouette!
        // Both endpoints land on exact physical Retina pixel boundaries -> ZERO 1-px shimmer/jitter!
        let restingHeadX = ((r0.minX + Self.wingWidth * 0.44) * 2.0).rounded() / 2.0
        let barCenterY = Self.panelHeight - barHeight / 2.0

        let contentH = currentCardDropBelowBar
        let expandedHeadX = r1.minX + 14.0 + 44.0
        let expandedHeadY = r1.minY + contentH - 40.0

        let headX = restingHeadX + (expandedHeadX - restingHeadX) * wt
        let headY = barCenterY + (expandedHeadY - barCenterY) * dtShape
        let s = Self.catRestingScale + (1.0 - Self.catRestingScale) * dtShape

        let catOriginX = headX - 44.0 * s
        let catOriginY = headY - 50.0 * s
        let swayAngle = CGFloat(sin(musicPhase * 5.8)) * 0.125 * musicSwayIntensity
        let beatBounce = CGFloat(abs(sin(musicPhase * 5.8))) * 1.4 * s * musicSwayIntensity

        // Tactile GPU squash-and-stretch + joyful wiggle when petted (100% C0 continuous!)
        var petSX: CGFloat = 1.0
        var petSY: CGFloat = 1.0
        var petLiftY: CGFloat = 0.0
        var petWiggle: CGFloat = 0.0
        if petAnimActive {
            let t = petAnimElapsed
            if t < 0.08 {
                let e = CGFloat(sin((t / 0.08) * .pi * 0.5))
                petSX = 1.0 + 0.14 * e
                petSY = 1.0 - 0.13 * e
                petLiftY = -1.5 * e * s
                petWiggle = 0.05 * e * petAnimDir
            } else {
                let tr = t - 0.08
                let decay = CGFloat(exp(-tr * 7.2))
                let osc = CGFloat(cos(tr * 18.0))
                petSX = 1.0 + 0.14 * decay * osc
                petSY = 1.0 - 0.13 * decay * osc
                let hopArc = CGFloat(sin(min(1.0, tr / 0.24) * .pi) * exp(-tr * 2.5))
                petLiftY = (-1.5 * decay * CGFloat(cos(tr * 14.0)) + 5.5 * hopArc) * s
                petWiggle = petAnimDir * (0.05 * decay * osc + 0.12 * CGFloat(sin(tr * 16.0) * exp(-tr * 5.2)))
            }
        }

        let totalAngle = swayAngle + petWiggle
        let combinedSX = petSX * entranceSX
        let combinedSY = petSY * entranceSY

        var catTransform = CATransform3DMakeTranslation(catOriginX, catOriginY + beatBounce + petLiftY + entranceCatDropY, 0)
        catTransform = CATransform3DScale(catTransform, s, s, 1.0)
        if abs(combinedSX - 1.0) > 0.0005 || abs(combinedSY - 1.0) > 0.0005 {
            // Squash-and-stretch pivoted cleanly at paws bottom center (48, 4) in canonical 96×84 space
            catTransform = CATransform3DTranslate(catTransform, 48.0, 4.0, 0)
            catTransform = CATransform3DScale(catTransform, combinedSX, combinedSY, 1.0)
            catTransform = CATransform3DTranslate(catTransform, -48.0, -4.0, 0)
        }
        if abs(totalAngle) > 0.0005 {
            // Smooth tilt around chin/neck pivot (44, 26)
            catTransform = CATransform3DTranslate(catTransform, 44.0, 26.0, 0)
            catTransform = CATransform3DRotate(catTransform, totalAngle, 0, 0, 1)
            catTransform = CATransform3DTranslate(catTransform, -44.0, -26.0, 0)
        }

        currentCatVisualRect = NSRect(
            x: catOriginX,
            y: catOriginY,
            width: Self.catCanonicalWidth * s,
            height: Self.catCanonicalHeight * s
        )

        let settledEndpoint = !animActive && !petAnimActive && !entranceAnimActive && musicSwayIntensity < 0.005
            && (s <= Self.catRestingScale + 0.001 || s >= 0.999)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        islandShapeLayer.path = path
        contentMaskLayer.path = path
        heroCat.layer?.minificationFilter = settledEndpoint ? .nearest : .linear
        heroCat.layer?.transform = catTransform
        CATransaction.commit()

        heroCat.bodyReveal = max(0, min(1, (dt - 0.10) / 0.65))
        heroCat.alphaValue = 1.0
        heroCat.isHidden = false

        // Resting pixel LED gem fades cleanly out as the card expands (trafficLightBadge takes over inside card).
        let dotAlpha: CGFloat = (dt > 0.04 ? 0 : max(0, min(1, 1.0 - wt * 1.8))) * entranceWingReveal
        pillDot.frame = NSRect(x: floor(notchLeftLocalX - 10), y: floor(barCenterY - 3), width: 6, height: 6)
        pillDot.alphaValue = dotAlpha
        pillDot.isHidden = dotAlpha < 0.02

        // Realistic dark optical camera lens centered in the virtual notch (visible in both collapsed & expanded screenshots!)
        cameraLensView.barHeight = barHeight
        cameraLensView.isHidden = !isVirtualNotchEnabled
        if isVirtualNotchEnabled {
            let camW: CGFloat = 44.0
            let camH: CGFloat = 22.0
            setFrameIfNeeded(cameraLensView, NSRect(
                x: restGeo.cameraCenterX - camW * 0.5,
                y: floor(barCenterY - camH * 0.5),
                width: camW,
                height: camH
            ))
            cameraLensView.alphaValue = entranceWingReveal
        }

        // Expanded card content (status + Apple Music mini-player + optional update banner + action buttons) clipped cleanly to island mask.
        let cardW = r1.width
        let contentPhase = max(0, min(1, (dt - 0.12) / 0.88))
        let eased = 1.0 - pow(1.0 - contentPhase, 3.0)
        let slideY = (1.0 - eased) * 20.0
        let contentAlpha = max(0, min(1, (dt - 0.16) / 0.60))

        cardContent.frame = NSRect(x: r1.minX, y: r1.minY + slideY, width: cardW, height: contentH)
        cardContent.alphaValue = contentAlpha
        cardContent.isHidden = contentAlpha < 0.02

        // Top section (clean monochrome HUD directly on #000000, strict x = 126pt left grid across all 3 rows):
        // Row 1: ● ● ● 状态                 00:42  (animated 3-lamp pixel traffic light; elapsed hidden on idle)
        // Row 2: ▸ 当前活动 / 助手待命             (zero-padding custom pixel chevron flush at x = 126pt)
        // Row 3: 5h   ■■■■■□□□□□   82%             (locked-slot frameless pixel quota bar, 0px shift on refresh)
        let sideMargin: CGFloat = 14
        let rightEdge = cardW - sideMargin
        let hudX: CGFloat = 126
        let hudW = rightEdge - hudX
        setFrameIfNeeded(trafficLightBadge, NSRect(x: hudX - 3, y: floor(contentH - 36), width: 122, height: 22))
        setFrameIfNeeded(elapsedLabel, NSRect(x: hudX + 118, y: floor(contentH - 32.5), width: hudW - 118, height: 15))

        setFrameIfNeeded(activityRow, NSRect(x: hudX, y: floor(contentH - 60), width: hudW, height: 18))
        setFrameIfNeeded(quotaBar, NSRect(x: hudX, y: floor(contentH - 84), width: hudW, height: 16))

        // Middle section: unified dark-pixel Apple Music mini-player bar (46pt with balanced 6pt margins & 34pt artwork)
        let barW = cardW - sideMargin * 2
        let musicPhaseIn = max(0, min(1, (dt - 0.22) / 0.72))
        let musicEase = 1.0 - pow(1.0 - musicPhaseIn, 3.0)
        let musicShiftY = (1.0 - musicEase) * 8.0
        let musicBarY: CGFloat = isUpdateBannerVisible ? 88 : 50
        setFrameIfNeeded(musicBar, NSRect(x: sideMargin, y: floor(musicBarY + musicShiftY), width: barW, height: 46))
        musicBar.alphaValue = musicEase
        setFrameIfNeeded(musicArtworkView, NSRect(x: 6, y: 6, width: 34, height: 34))
        setFrameIfNeeded(musicTitleLabel, NSRect(x: 47, y: 23, width: barW - 144, height: 16))
        setFrameIfNeeded(musicArtistLabel, NSRect(x: 47, y: 7, width: barW - 144, height: 15))
        setFrameIfNeeded(musicPrevButton, NSRect(x: barW - 92, y: 10, width: 26, height: 26))
        setFrameIfNeeded(musicPlayPauseButton, NSRect(x: barW - 63, y: 9, width: 28, height: 28))
        setFrameIfNeeded(musicNextButton, NSRect(x: barW - 32, y: 10, width: 26, height: 26))

        // Optional update banner tucked cleanly between music bar and action button
        updateBannerView.isHidden = !isUpdateBannerVisible
        if isUpdateBannerVisible {
            setFrameIfNeeded(updateBannerView, NSRect(x: sideMargin, y: floor(50 + musicShiftY), width: barW, height: 30))
            updateBannerView.alphaValue = musicEase
        }

        // Bottom section: full-width single-row primary button with concentric stepped pixel corners ("退出" lives in context menu)
        let btnPhaseIn = max(0, min(1, (dt - 0.30) / 0.68))
        let btnEase = 1.0 - pow(1.0 - btnPhaseIn, 3.0)
        let btnShiftY = (1.0 - btnEase) * 10.0
        setFrameIfNeeded(openButton, NSRect(x: sideMargin, y: floor(12 + btnShiftY), width: barW, height: 30))
        openButton.alphaValue = btnEase
    }

    private func setFrameIfNeeded(_ view: NSView, _ rect: NSRect) {
        if view.frame != rect {
            view.frame = rect
        }
    }

    private func setExpanded(_ expand: Bool, silent: Bool = false) {
        guard expand != isExpanded else { return }
        if expand && entranceAnimActive {
            entranceAnimActive = false
            entranceAnimElapsed = 0
        }
        isExpanded = expand
        hoverOpenWork?.cancel(); hoverOpenWork = nil
        hoverCloseWork?.cancel(); hoverCloseWork = nil
        autoCloseWork?.cancel(); autoCloseWork = nil
        updateAutoCloseWork?.cancel(); updateAutoCloseWork = nil
        if !screenAsleep && !silent {
            sounds.play(expand ? .open : .close)
        }

        // Launch finite-duration Apple-curve two-stage transition from current live values
        // (smooth on mid-flight reversal, zero dead stall, zero endless 1-px tail crawl!).
        animActive = true
        animExpanding = expand
        animElapsed = 0
        widthStartVal = widthVal
        dropStartVal = max(0, min(1, dropVal))

        if expand {
            let wRemain = Double(max(0, 1.0 - widthStartVal))
            let dRemain = Double(max(0, 1.0 - dropStartVal))
            widthDelay = 0
            widthDuration = max(0.001, 0.18 * wRemain)
            dropDelay = wRemain > 0.05 ? widthDuration * 0.72 : 0
            dropDuration = max(0.001, 0.26 * max(0.25, dRemain))
        } else {
            let dRemain = Double(max(0, dropStartVal))
            let wRemain = Double(max(0, widthStartVal))
            dropDelay = 0
            dropDuration = max(0.001, 0.21 * dRemain)
            widthDelay = dRemain > 0.05 ? dropDuration * 0.86 : 0
            widthDuration = max(0.001, 0.21 * max(0.25, wRemain))
        }
        setFrameRate(high: true)

        if expand {
            wakeFromNap()
            installExpandedMonitors()
            startElapsedTimer()
            updateElapsedText()
            refreshQuotaBar()
            quotaTracker.refreshAntigravityQuotaIfNeeded()
            quotaTracker.refreshCodexPlanQuotaIfNeeded()
        } else {
            quotaTooltip.hide()
            removeExpandedMonitors()
            stopElapsedTimer()
            openButton.resetVisualState()
            musicPrevButton.resetVisualState()
            musicPlayPauseButton.resetVisualState()
            musicNextButton.resetVisualState()
            musicArtworkView.resetVisualState()
            updateBannerView.resetVisualState()
        }
    }

    private func cubicBezier(_ t: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> CGFloat {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        var lo: CGFloat = 0
        var hi: CGFloat = 1
        for _ in 0..<14 {
            let u = 0.5 * (lo + hi)
            let inv = 1.0 - u
            let x = 3 * inv * inv * u * x1 + 3 * inv * u * u * x2 + u * u * u
            if x < t { lo = u } else { hi = u }
        }
        let u = 0.5 * (lo + hi)
        let inv = 1.0 - u
        return 3 * inv * inv * u * y1 + 3 * inv * u * u * y2 + u * u * u
    }

    private func installExpandedMonitors() {
        removeExpandedMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.isExpanded, !self.isMenuOpen else { return }
            let pt = NSEvent.mouseLocation
            let active = self.screenRect(for: self.currentExpandedRect()).insetBy(dx: -8, dy: -6)
            if !active.contains(pt) {
                DispatchQueue.main.async {
                    guard !self.isMenuOpen else { return }
                    self.setExpanded(false)
                }
            }
        }
        escapeKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isExpanded, !self.isMenuOpen, event.keyCode == 53 else { return }
            DispatchQueue.main.async { self.setExpanded(false) }
        }
    }

    private func removeExpandedMonitors() {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        if let m = escapeKeyMonitor { NSEvent.removeMonitor(m); escapeKeyMonitor = nil }
    }

    private func screenRect(for localRect: NSRect) -> NSRect {
        NSRect(
            x: panel.frame.origin.x + localRect.origin.x,
            y: panel.frame.origin.y + localRect.origin.y,
            width: localRect.width,
            height: localRect.height
        )
    }

    private func startFrameTimer() {
        setRefreshMode((animActive || petAnimActive || entranceAnimActive) ? .high : .normal)
    }

    private func setFrameRate(high: Bool) {
        setRefreshMode(high ? .high : .normal)
    }

    private func setRefreshMode(_ mode: RefreshMode) {
        if frameTimer != nil && refreshMode == mode { return }
        frameTimer?.invalidate()
        refreshMode = mode
        lastTickTime = ProcessInfo.processInfo.systemUptime

        let interval: TimeInterval
        let tolerance: TimeInterval
        switch mode {
        case .high:
            interval = 1.0 / 120.0
            tolerance = 0.0
            removeNapWakeMonitors()
        case .normal:
            interval = 1.0 / 30.0
            tolerance = 0.005
            removeNapWakeMonitors()
        case .nap:
            // Ultra-low-power resting nap: 1 Hz fallback safety tick + passive mouse wake monitor.
            interval = 1.0
            tolerance = 0.25
            installNapWakeMonitors()
        }

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func installNapWakeMonitors() {
        guard napWakeMonitor == nil && localNapWakeMonitor == nil else { return }
        let handleWakeEvent: () -> Void = { [weak self] in
            guard let self, self.refreshMode == .nap || self.heroCat.isSleeping else { return }
            let pt = NSEvent.mouseLocation
            if hypot(pt.x - self.lastMouseLocation.x, pt.y - self.lastMouseLocation.y) > 2.0 {
                DispatchQueue.main.async { [weak self] in
                    self?.wakeFromNap()
                }
            }
        }
        napWakeMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { _ in
            handleWakeEvent()
        }
        localNapWakeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { event in
            handleWakeEvent()
            return event
        }
    }

    private func removeNapWakeMonitors() {
        if let m = napWakeMonitor { NSEvent.removeMonitor(m); napWakeMonitor = nil }
        if let m = localNapWakeMonitor { NSEvent.removeMonitor(m); localNapWakeMonitor = nil }
    }

    private func wakeFromNap(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        removeNapWakeMonitors()
        lastMouseLocation = NSEvent.mouseLocation
        lastMouseMoveAt = now
        if heroCat.isSleeping {
            heroCat.isSleeping = false
        }
        if refreshMode == .nap && !screenAsleep {
            setRefreshMode((animActive || petAnimActive || entranceAnimActive) ? .high : .normal)
        }
    }

    private func stopTimers() {
        frameTimer?.invalidate(); frameTimer = nil
        removeNapWakeMonitors()
        stopElapsedTimer()
        hoverOpenWork?.cancel(); hoverOpenWork = nil
        hoverCloseWork?.cancel(); hoverCloseWork = nil
        autoCloseWork?.cancel(); autoCloseWork = nil
        updateAutoCloseWork?.cancel(); updateAutoCloseWork = nil
    }

    private func tick() {
        guard !screenAsleep else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(max(now - lastTickTime, 0.001), 0.05)
        lastTickTime = now

        var needsGeometryRefresh = false
        if animActive {
            animElapsed += dt
            let widthTarget: CGFloat = animExpanding ? 1.0 : 0.0
            let dropTarget: CGFloat = animExpanding ? 1.0 : 0.0

            let wtLin = CGFloat(max(0, min(1, (animElapsed - widthDelay) / widthDuration)))
            let dtLin = CGFloat(max(0, min(1, (animElapsed - dropDelay) / dropDuration)))

            let wEased = cubicBezier(wtLin, 0.42, 0.0, 0.18, 1.0)
            let dEased = animExpanding
                ? cubicBezier(dtLin, 0.22, 1.08, 0.36, 1.0)
                : cubicBezier(dtLin, 0.42, 0.0, 0.18, 1.0)

            widthVal = widthStartVal + (widthTarget - widthStartVal) * wEased
            dropVal = dropStartVal + (dropTarget - dropStartVal) * dEased

            let totalEnd = max(widthDelay + widthDuration, dropDelay + dropDuration)
            if animElapsed >= totalEnd {
                widthVal = widthTarget
                dropVal = dropTarget
                animActive = false
                if !petAnimActive && !entranceAnimActive { setFrameRate(high: false) }
            }
            needsGeometryRefresh = true
        }

        if entranceAnimActive {
            entranceAnimElapsed += dt
            if entranceAnimElapsed >= Self.entranceAnimDuration {
                entranceAnimActive = false
                entranceAnimElapsed = 0
                panel.orderFrontRegardless()
                if !animActive && !petAnimActive { setFrameRate(high: false) }
            }
            needsGeometryRefresh = true
        }

        if petAnimActive {
            petAnimElapsed += dt
            if petAnimElapsed >= Self.petAnimDuration {
                petAnimActive = false
                petAnimElapsed = 0
                if !animActive && !entranceAnimActive { setFrameRate(high: false) }
            }
            needsGeometryRefresh = true
        }

        // Smooth musical head-sway ramp when Apple Music is playing (gracefully levels back to 0° when paused!)
        let shouldGroove = music.info.isPlaying && store.snapshot.state != .error
        let targetIntensity: CGFloat = shouldGroove ? 1.0 : 0.0
        if shouldGroove || musicSwayIntensity > 0.001 {
            musicPhase += dt
            let ramp = CGFloat(1.0 - exp(-8.0 * dt))
            musicSwayIntensity += (targetIntensity - musicSwayIntensity) * ramp
            if !shouldGroove && musicSwayIntensity < 0.004 {
                musicSwayIntensity = 0
                musicPhase = 0
            }
            needsGeometryRefresh = true
        }

        if needsGeometryRefresh {
            updateGeometry(widthRaw: widthVal, dropRaw: dropVal)
        }

        // Hover hit testing & mouse-stillness nap tracking
        let mouse = NSEvent.mouseLocation
        if hypot(mouse.x - lastMouseLocation.x, mouse.y - lastMouseLocation.y) > 1.5 {
            lastMouseLocation = mouse
            lastMouseMoveAt = now
            if heroCat.isSleeping || refreshMode == .nap {
                wakeFromNap(now: now)
            }
        }

        let triggerRect = screenRect(for: currentRestingTriggerRect()).insetBy(dx: -4, dy: -4)
        let expandedHitRect = screenRect(for: currentExpandedRect()).insetBy(dx: -4, dy: -4)
        let hit = isExpanded ? (expandedHitRect.contains(mouse) || triggerRect.contains(mouse)) : triggerRect.contains(mouse)
        panel.ignoresMouseEvents = !hit

        if hit != pointerInside {
            pointerInside = hit
            if hit { wakeFromNap(now: now) }
            handleHoverChange(inside: hit)
        }

        if isExpanded && dropVal > 0.15 && !cardContent.isHidden {
            trafficLightBadge.step(dt: dt)
            if activityRow.isAnimating {
                activityRow.step(dt: dt)
            }
            if quotaBar.isAnimating {
                quotaBar.stepAnim(dt: dt)
            }
        }

        let canNap = (store.snapshot.state == .idle)
            && !isExpanded && !animActive && !petAnimActive && !entranceAnimActive
            && !isMenuOpen && !music.info.isPlaying && !pointerInside

        if canNap && (now - lastMouseMoveAt) >= Self.restNapDelay {
            if !heroCat.isSleeping {
                heroCat.isSleeping = true
            }
            // Step eyelid curtain until fully shut, then drop to 1 Hz low-power nap (ZERO redraws!).
            let stillAnimating = heroCat.step(dt: dt, now: now)
            if !stillAnimating && heroCat.isFullyAsleep && musicSwayIntensity == 0 {
                setRefreshMode(.nap)
            }
            return
        } else if heroCat.isSleeping {
            heroCat.isSleeping = false
        }

        // Reliable cursor-driven hover states for every expanded button & artwork
        // (100% immune to macOS dropping NSTrackingArea events on non-activating LSUIElement panels!)
        updateControlHoverStates(mouseScreen: mouse)

        // Smooth continuous eye gaze on the single hero cat throughout rest, morph, and expanded states
        let catScreen = screenRect(for: currentCatVisualRect)
        let dx = mouse.x - catScreen.midX
        let dy = mouse.y - catScreen.midY
        let dist = hypot(dx, dy)
        let scale: CGFloat = 280.0 - 170.0 * max(0, min(1, dropVal))
        let mag = min(1.0, dist / scale)
        let ux = dist > 0.5 ? (dx / dist) * mag : 0
        let uy = dist > 0.5 ? (dy / dist) * mag : 0

        heroCat.targetGazeX = ux
        heroCat.targetGazeY = uy
        heroCat.step(dt: dt, now: now)
    }

    private func handleHoverChange(inside: Bool) {
        hoverOpenWork?.cancel(); hoverOpenWork = nil
        hoverCloseWork?.cancel(); hoverCloseWork = nil
        if inside {
            // User moved onto the card (including auto-expanded card): cancel any auto-close timers
            autoCloseWork?.cancel(); autoCloseWork = nil
            updateAutoCloseWork?.cancel(); updateAutoCloseWork = nil
            guard !isExpanded else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.pointerInside, !self.isExpanded else { return }
                self.setExpanded(true)
            }
            hoverOpenWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        } else {
            guard isExpanded, !isMenuOpen else { return }
            autoCloseWork?.cancel(); autoCloseWork = nil
            // 0.9s grace period before smoothly collapsing back!
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.pointerInside, !self.isMenuOpen, self.isExpanded else { return }
                self.setExpanded(false)
            }
            hoverCloseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverLeaveDelay, execute: work)
        }
    }

    private func apply(snapshot: SessionSnapshot) {
        let prevState = lastAppliedState
        let prevSource = lastAppliedSource
        lastAppliedState = snapshot.state
        lastAppliedSource = snapshot.activeSource
        let wasExpanded = isExpanded

        if snapshot.activeSource == .antigravity,
           prevSource == .antigravity,
           let prevState, prevState.isBusy, snapshot.state.isTerminal {
            quotaTracker.recordAntigravityTurn(duration: snapshot.lastTurnDuration)
            quotaTracker.refreshAntigravityQuotaIfNeeded(afterTurn: true)
        }

        if snapshot.state != .idle {
            wakeFromNap()
        }
        heroCat.state = snapshot.state
        heroCat.activeSource = snapshot.activeSource
        trafficLightBadge.state = snapshot.state
        openButton.title = snapshot.activeSource.openButtonTitle
        openButton.pixelIcon = (snapshot.activeSource == .codex) ? .chatgpt : .antigravity
        openButton.isEnabled = (snapshot.activeSource.resolveAppURL() != nil)
        updateToolLabel(for: snapshot)
        updateElapsedText()
        refreshQuotaBar()
        refreshPillDotColor()
        if pixelMenu.isOpen {
            pixelMenu.updateEntries(buildPixelMenuEntries())
        }

        if let prevState, prevState != snapshot.state, !screenAsleep {
            if snapshot.state == .done {
                // Gentle completion chime with enough presence even at low master volume.
                sounds.play(.finish, volumeScale: 0.65)
            } else if wasExpanded {
                // Other state sounds play ONLY when the user already has the card expanded
                switch snapshot.state {
                case .thinking: sounds.play(.think)
                case .working:  sounds.play(.work)
                case .error:    sounds.play(.error)
                case .idle, .done: break
                }
            }
        }

        // Auto-expand silently (no open.wav) when Antigravity finishes so the user can click "打开 Antigravity"
        if let prevState, prevState != .done, snapshot.state == .done, !screenAsleep {
            if !isExpanded {
                setExpanded(true, silent: true)
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !self.pointerInside, !self.isMenuOpen, self.isExpanded else { return }
                    self.setExpanded(false, silent: true)
                }
                autoCloseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.doneAutoHoldDelay, execute: work)
            }
        } else if snapshot.state == .thinking || snapshot.state == .working {
            autoCloseWork?.cancel()
            autoCloseWork = nil
        }
    }

    private func apply(musicInfo: MusicTrackInfo) {
        if musicInfo.isPlaying {
            wakeFromNap()
        }
        heroCat.isMusicPlaying = musicInfo.isPlaying
        refreshPillDotColor()

        let hasTrack = !musicInfo.title.isEmpty
        musicTitleLabel.stringValue = hasTrack ? musicInfo.title : "Apple Music"
        if musicInfo.isPlaying {
            musicArtistLabel.stringValue = musicInfo.artist.isEmpty ? "正在播放" : musicInfo.artist
        } else if hasTrack {
            musicArtistLabel.stringValue = musicInfo.artist.isEmpty ? "已暂停" : "\(musicInfo.artist) · 已暂停"
        } else {
            musicArtistLabel.stringValue = "未在播放 · 点 ▶ 启动"
        }

        musicArtworkView.artworkImage = musicInfo.artwork

        musicPlayPauseButton.pixelIcon = musicInfo.isPlaying ? .pause : .play
        if let prevPlaying = lastMusicPlayingState, prevPlaying != musicInfo.isPlaying, isExpanded {
            musicPlayPauseButton.playPop()
        }
        lastMusicPlayingState = musicInfo.isPlaying
        musicBar.fillColor = musicInfo.isPlaying ? DarkPixelTheme.surfaceHover : DarkPixelTheme.surface
        musicBar.borderColor = musicInfo.isPlaying ? DarkPixelTheme.borderActive : DarkPixelTheme.border
        musicBar.rivetColor = musicInfo.isPlaying ? DarkPixelTheme.rivetActive : DarkPixelTheme.rivet
        if pixelMenu.isOpen {
            pixelMenu.updateEntries(buildPixelMenuEntries())
        }
    }

    private func refreshPillDotColor() {
        if store.snapshot.state == .idle && music.info.isPlaying {
            pillDot.ledColor = .white
        } else {
            pillDot.ledColor = dotNSColor(for: store.snapshot.state)
        }
    }

    private func refreshQuotaBar() {
        let src = store.snapshot.activeSource
        let canAnimate = isExpanded && dropVal > 0.72 && !cardContent.isHidden
        quotaBar.applyDisplay(quotaTracker.display(for: src), animated: canAnimate)
        quotaBar.isRefreshing = quotaTracker.isRefreshing(for: src)
        if pixelMenu.isOpen {
            pixelMenu.updateEntries(buildPixelMenuEntries())
        }
    }

    private func handleQuotaBarClick() {
        let src = store.snapshot.activeSource
        if !screenAsleep {
            sounds.play(.open, volumeScale: 0.45)
        }
        quotaTracker.refreshNow(for: src)
        refreshQuotaBar()
    }

    private func quotaWindowMenuTitle(for window: QuotaWindowPreference, source: AgentSource) -> String {
        if let pct = quotaTracker.remainingPercent(for: source, window: window) {
            return "\(window.menuTitle) · \(pct)%"
        }
        return window.menuTitle
    }

    private func setQuotaWindow(_ window: QuotaWindowPreference) {
        quotaTracker.preferredWindow = window
        refreshQuotaBar()
    }

    static func activityRowCopy(for snapshot: SessionSnapshot) -> (text: String, chevronColor: NSColor, textColor: NSColor) {
        let friendlyTool = snapshot.lastTool.map { Self.friendlyToolName($0) }
        switch snapshot.state {
        case .idle:
            let srcLabel = snapshot.activeSource == .codex ? "ChatGPT / Codex" : "Antigravity"
            return (
                text: "\(srcLabel) · 待命",
                chevronColor: NSColor(calibratedWhite: 0.34, alpha: 1.0),
                textColor: NSColor(calibratedWhite: 0.52, alpha: 1.0)
            )
        case .thinking:
            let label = friendlyTool.map { "上步 \($0)" } ?? "思考 梳理思路中..."
            return (
                text: label,
                chevronColor: NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.24, alpha: 1.0),
                textColor: NSColor(calibratedRed: 1.00, green: 0.90, blue: 0.56, alpha: 1.0)
            )
        case .working:
            let label = "正在 " + (friendlyTool ?? "执行任务中...")
            return (
                text: label,
                chevronColor: NSColor(calibratedRed: 0.25, green: 0.82, blue: 1.00, alpha: 1.0),
                textColor: DarkPixelTheme.textPrimary
            )
        case .done:
            let label = "完成 " + (friendlyTool ?? "本轮任务已结束")
            return (
                text: label,
                chevronColor: NSColor(calibratedRed: 0.26, green: 0.88, blue: 0.56, alpha: 1.0),
                textColor: NSColor(calibratedRed: 0.68, green: 0.96, blue: 0.80, alpha: 1.0)
            )
        case .error:
            let label = "异常 " + (friendlyTool ?? "执行中断")
            return (
                text: label,
                chevronColor: NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.46, alpha: 1.0),
                textColor: NSColor(calibratedRed: 1.00, green: 0.64, blue: 0.66, alpha: 1.0)
            )
        }
    }

    private func updateToolLabel(for snapshot: SessionSnapshot) {
        let copy = Self.activityRowCopy(for: snapshot)
        let canAnimate = isExpanded && dropVal > 0.72 && !cardContent.isHidden
        activityRow.setContent(
            text: copy.text,
            chevronColor: copy.chevronColor,
            textColor: copy.textColor,
            animated: canAnimate
        )
    }

    private static func friendlyToolName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = name.lastIndex(of: ":") {
            let after = String(name[name.index(after: colon)...])
            if !after.isEmpty { name = after }
        }
        let known: [String: String] = [
            "read_file": "阅读文件",
            "edit_file": "编辑代码",
            "write_file": "写入文件",
            "run_command": "执行命令",
            "search_web": "搜索网页",
            "manage_task": "查看后台任务",
            "invoke_subagent": "调用子代理",
            "define_subagent": "创建子代理",
            "manage_subagents": "管理子代理",
            "ask_question": "等待确认",
            "call_mcp_tool": "调用 MCP",
            "list_resources": "列出资源",
            "read_resource": "读取资源",
            "run_workflow": "运行工作流",
            "update_focus": "更新进度",
            "update_steps": "更新步骤",
            "ctx_search": "检索代码",
            "ctx_execute": "运行分析",
            "Bash": "执行命令",
            "shell": "执行命令",
            "exec_command": "执行命令",
            "terminal": "执行命令",
            "apply_patch": "编辑代码",
            "write_patch": "编辑代码",
            "edit": "编辑代码",
            "read": "阅读文件",
            "view_file": "阅读文件",
            "list_files": "浏览文件",
            "glob": "浏览文件",
            "find": "浏览文件",
            "grep": "检索代码",
            "rg": "检索代码",
            "search": "检索代码",
            "web_search": "搜索网页",
            "exec": "执行命令",
            "request_user_input": "等待输入",
            "request_user_input_async": "等待输入",
            "wait": "等待中",
            "等待授权": "等待授权",
        ]
        if let mapped = known[name] {
            return mapped
        }
        let cleaned = name
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        return cleaned
    }

    private func dotNSColor(for state: CatSessionState) -> NSColor {
        switch state {
        case .idle:     return NSColor(calibratedWhite: 0.56, alpha: 1)
        case .thinking: return NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.24, alpha: 1) // warm golden yellow
        case .working:  return NSColor(calibratedRed: 0.25, green: 0.82, blue: 1.00, alpha: 1)
        case .done:     return NSColor(calibratedRed: 0.26, green: 0.88, blue: 0.56, alpha: 1)
        case .error:    return NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.46, alpha: 1)
        }
    }

    private func startElapsedTimer() {
        stopElapsedTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateElapsedText()
        }
        timer.tolerance = 0.1
        elapsedTimer = timer
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    static func idleElapsedText(for state: CatSessionState, interval: TimeInterval?) -> String {
        if state == .idle {
            return ""
        }
        guard let interval else {
            return "--:--"
        }
        let total = max(0, Int(interval))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }

    private func updateElapsedText() {
        let snap = store.snapshot
        let interval: TimeInterval?
        switch snap.state {
        case .thinking, .working:
            interval = snap.turnStartedAt.map { max(0, Date().timeIntervalSince($0)) }
        case .done, .error:
            interval = snap.lastTurnDuration
        case .idle:
            interval = nil
        }
        let formatted = Self.idleElapsedText(for: snap.state, interval: interval)
        elapsedLabel.stringValue = formatted
        elapsedLabel.isHidden = formatted.isEmpty
    }

    private func updateControlHoverStates(mouseScreen: NSPoint) {
        let active = isExpanded && dropVal > 0.72 && !cardContent.isHidden
        guard active else {
            openButton.setHovered(false)
            musicPrevButton.setHovered(false)
            musicPlayPauseButton.setHovered(false)
            musicNextButton.setHovered(false)
            musicArtworkView.setHovered(false)
            updateBannerView.updateHover(pointInPanel: .zero, active: false)
            quotaBar.setHovered(false)
            quotaTooltip.hide()
            return
        }
        let ptInPanel = NSPoint(x: mouseScreen.x - panel.frame.origin.x, y: mouseScreen.y - panel.frame.origin.y)
        openButton.setHovered(openButton.bounds.contains(openButton.convert(ptInPanel, from: nil)))
        musicPrevButton.setHovered(musicPrevButton.bounds.contains(musicPrevButton.convert(ptInPanel, from: nil)))
        musicPlayPauseButton.setHovered(musicPlayPauseButton.bounds.contains(musicPlayPauseButton.convert(ptInPanel, from: nil)))
        musicNextButton.setHovered(musicNextButton.bounds.contains(musicNextButton.convert(ptInPanel, from: nil)))
        musicArtworkView.setHovered(musicArtworkView.bounds.contains(musicArtworkView.convert(ptInPanel, from: nil)))
        updateBannerView.updateHover(pointInPanel: ptInPanel, active: isUpdateBannerVisible)

        let hoveringQuota = !isMenuOpen && quotaBar.bounds.insetBy(dx: -2, dy: -3).contains(quotaBar.convert(ptInPanel, from: nil))
        quotaBar.setHovered(hoveringQuota)
        if hoveringQuota {
            let barInWin = quotaBar.convert(quotaBar.bounds, to: nil)
            let barOnScreen = panel.convertToScreen(barInWin)
            quotaTooltip.update(
                hovered: true,
                text: quotaBar.display.tooltip,
                activeBadge: quotaBar.display.badgeText,
                anchorScreenRect: barOnScreen
            )
        } else {
            quotaTooltip.hide()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        let pt = event.locationInWindow
        var interactiveViews: [NSView] = [
            openButton,
            musicPrevButton, musicPlayPauseButton, musicNextButton,
            musicArtworkView,
            quotaBar
        ]
        if isUpdateBannerVisible {
            interactiveViews.append(contentsOf: updateBannerView.interactiveButtons)
        }
        for v in interactiveViews where !v.isHidden && !cardContent.isHidden {
            let local = v.convert(pt, from: nil)
            if v.bounds.contains(local) {
                return false
            }
        }
        return true
    }

    @objc private func handleIslandClick(_ sender: NSClickGestureRecognizer) {
        let pt = sender.location(in: islandView)
        if !isExpanded {
            if currentRestingTriggerRect().insetBy(dx: -4, dy: -4).contains(pt) {
                setExpanded(true)
            }
            return
        }
        if currentCatVisualRect.insetBy(dx: -4, dy: -4).contains(pt) {
            triggerPetBounce()
            heroCat.triggerPetReaction()
            sounds.play(.love)
            return
        }
        // Clicking the track title / artist area in the music bar also opens Apple Music
        let ptInCard = cardContent.convert(pt, from: islandView)
        if musicBar.frame.contains(ptInCard) {
            let ptInBar = musicBar.convert(ptInCard, from: cardContent)
            if ptInBar.x < musicPrevButton.frame.minX {
                openAppleMusic()
            }
        }
    }

    private func triggerPetBounce() {
        petAnimDir = -petAnimDir
        petAnimElapsed = 0
        petAnimActive = true
        setFrameRate(high: true)
    }

    private func toggleVirtualNotch() {
        isVirtualNotchEnabled.toggle()
        Self.saveVirtualNotchEnabled(isVirtualNotchEnabled)
        updateGeometry(widthRaw: widthVal, dropRaw: dropVal)
        refreshMenuState()
    }

    @objc private func toggleSound() {
        if !sounds.isEnabled || sounds.volume <= 0.005 {
            sounds.isEnabled = true
            if sounds.volume <= 0.005 {
                sounds.volume = 0.70
            }
            refreshMenuState()
            sounds.play(.open, ignoreCooldown: true)
        } else {
            sounds.isEnabled = false
            refreshMenuState()
        }
    }

    @objc private func musicTogglePlayPause() {
        music.togglePlayPause()
    }

    @objc private func musicPrevious() {
        music.previousTrack()
    }

    @objc private func musicNext() {
        music.nextTrack()
    }

    @objc private func openAppleMusic() {
        music.openMusicApp(andPlay: false)
    }

    @objc private func handleRightClick(_ sender: NSClickGestureRecognizer) {
        wakeFromNap()
        pixelMenu.show(entries: buildPixelMenuEntries(), at: NSEvent.mouseLocation)
    }

    @objc private func openAntigravity() {
        guard let url = store.snapshot.activeSource.resolveAppURL() else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
        setExpanded(false)
    }

    @objc private func resetIdle() {
        store.resetToIdle()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Update UI Integration & Menu Actions

    private func shouldShowUpdateBanner(for state: UpdateState) -> Bool {
        switch state {
        case .idle, .checking(manual: false):
            return false
        case .available(_, let dismissed):
            return !dismissed
        case .checking(manual: true), .upToDate, .downloading, .verifying, .installing, .manualRequired, .failed:
            return true
        }
    }

    private func apply(updateState: UpdateState, previousState: UpdateState?) {
        let showBanner = shouldShowUpdateBanner(for: updateState)
        let visibilityChanged = (showBanner != isUpdateBannerVisible)
        isUpdateBannerVisible = showBanner

        var relocateNote: String? = nil
        if case .available = updateState,
           case .relocateToApplications(let appsURL) = updateManager.currentInstallTargetDecision() {
            relocateNote = FileManager.default.fileExists(atPath: appsURL.path) ? "将覆盖应用程序目录" : "将安装至应用程序目录"
        }
        updateBannerView.apply(state: updateState, relocateNote: relocateNote)
        refreshUpdateMenuState()

        if visibilityChanged && (isExpanded || animActive) {
            updateGeometry(widthRaw: widthVal, dropRaw: dropVal)
        }

        // Only expand gently for user-initiated outcomes, background install failures, or rollback notices.
        // Background discovery (.checking(manual: false) -> .available) NEVER auto-expands!
        switch updateState {
        case .checking(manual: true):
            presentUpdateFeedback(autoCloseAfter: nil)
        case .upToDate:
            presentUpdateFeedback(autoCloseAfter: UpdateManager.upToDateDisplaySeconds)
        case .available(_, let dismissed) where !dismissed:
            if case .checking(manual: true) = previousState {
                presentUpdateFeedback(autoCloseAfter: nil)
            }
        case .manualRequired:
            if case .checking(manual: false) = previousState {
                break
            }
            presentUpdateFeedback(autoCloseAfter: nil)
        case .failed:
            presentUpdateFeedback(autoCloseAfter: nil)
        default:
            break
        }
    }

    private func presentUpdateFeedback(autoCloseAfter: TimeInterval?) {
        guard !screenAsleep else { return }
        hoverCloseWork?.cancel(); hoverCloseWork = nil
        autoCloseWork?.cancel(); autoCloseWork = nil
        updateAutoCloseWork?.cancel(); updateAutoCloseWork = nil
        pointerInside = false
        if !isExpanded {
            setExpanded(true, silent: true)
        } else {
            updateGeometry(widthRaw: widthVal, dropRaw: dropVal)
        }
        if let delay = autoCloseAfter {
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.pointerInside, !self.isMenuOpen, self.isExpanded else { return }
                self.setExpanded(false, silent: true)
            }
            updateAutoCloseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func handleUpdateBannerPrimary() {
        switch updateManager.state {
        case .available:
            updateManager.startInstall()
        case .downloading, .verifying:
            updateManager.cancelActiveOperation()
        case .manualRequired:
            updateManager.openReleasePage()
        case .failed(_, let manifest):
            if manifest != nil {
                updateManager.startInstall()
            } else {
                updateManager.checkForUpdates(manual: true)
            }
        default:
            break
        }
    }

    @objc private func handleUpdateMenuPrimary() {
        switch updateManager.state {
        case .idle:
            suppressNextMenuCloseCollapse = true
            presentUpdateFeedback(autoCloseAfter: nil)
            updateManager.checkForUpdates(manual: true)
        case .available:
            suppressNextMenuCloseCollapse = true
            presentUpdateFeedback(autoCloseAfter: nil)
            updateManager.startInstall()
        case .downloading, .verifying:
            updateManager.cancelActiveOperation()
        case .manualRequired:
            updateManager.openReleasePage()
        case .failed(_, let manifest):
            suppressNextMenuCloseCollapse = true
            if manifest != nil {
                presentUpdateFeedback(autoCloseAfter: nil)
                updateManager.startInstall()
            } else {
                updateManager.checkForUpdates(manual: true)
            }
        default:
            break
        }
    }

    @objc private func skipUpdateVersion() {
        updateManager.skipAvailableVersion()
    }

    @objc private func openUpdateReleaseNotes() {
        updateManager.openReleasePage()
    }

    @objc private func toggleAutoUpdate() {
        updateManager.isAutoCheckEnabled.toggle()
        refreshUpdateMenuState()
        if updateManager.isAutoCheckEnabled {
            quotaTracker.refreshAntigravityQuotaIfNeeded()
            quotaTracker.refreshCodexPlanQuotaIfNeeded()
        }
    }
}

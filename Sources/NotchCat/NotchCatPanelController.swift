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
final class NotchCatPanelController: NSObject, NSMenuDelegate, NSGestureRecognizerDelegate {
    private static let wingWidth: CGFloat = 62
    private static let restingShoulder: CGFloat = 9
    private static let expandedShoulder: CGFloat = 14
    private static let pillBottomRadius: CGFloat = 11
    private static let cardBottomRadius: CGFloat = 22
    private static let cardTotalWidth: CGFloat = 312
    private static let baseCardDropBelowBar: CGFloat = 184
    private static let expandedUpdateCardDropBelowBar: CGFloat = 222
    private static let panelWidth: CGFloat = 372
    private static let panelHeight: CGFloat = 282
    private static let hoverLeaveDelay: TimeInterval = 0.90 // grace delay before folding back
    private static let doneAutoHoldDelay: TimeInterval = 4.80 // hold auto-expanded done card for quick click

    private static let catCanonicalWidth: CGFloat = 96.0
    private static let catCanonicalHeight: CGFloat = 84.0
    private static let catRestingScale: CGFloat = 0.375 // 1.5 / 4.0 -> exact 3×3 Retina px per art pixel!

    private let store: SessionStateStore
    private let updateManager: UpdateManager
    private let sounds = SoundManager()
    private let music = AppleMusicController()
    private let panel: NotchPanel
    private let container = NSView()
    private let islandShapeLayer = CAShapeLayer()
    private let contentMaskLayer = CAShapeLayer()
    private let islandView = NSView()

    private let heroCat = CatView()
    private let pillDot = NSView()

    private let cardContent = NSView()
    private let stateBadge = NSView()
    private let stateBadgeDot = NSView()
    private let stateLabel = NSTextField(labelWithString: "休息中")
    private let toolLabel = NSTextField(labelWithString: "工具：—")
    private let elapsedLabel = NSTextField(labelWithString: "耗时：--:--")
    private let musicBar = NSView()
    private let musicArtworkView = AnimatedArtworkView()
    private let musicArtworkIcon = NSImageView()
    private let musicTitleLabel = NSTextField(labelWithString: "Apple Music")
    private let musicArtistLabel = NSTextField(labelWithString: "未在播放 · 点 ▶ 启动")
    private let musicPrevButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let musicPlayPauseButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let musicNextButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let updateBannerView = UpdateBannerView()
    private let openButton = AnimatedPillButton(title: "打开 Antigravity", target: nil, action: nil)
    private let quitButton = AnimatedPillButton(title: "退出", target: nil, action: nil)
    private var lastMusicPlayingState: Bool?
    private var isUpdateBannerVisible = false
    private var updateAutoCloseWork: DispatchWorkItem?
    private var volumePreviewWork: DispatchWorkItem?
    private var suppressNextMenuCloseCollapse = false

    private let contextMenu = NSMenu()
    private let menuHeaderItem = NSMenuItem.sectionHeader(title: "NotchCat")
    private let menuBreedItem = NSMenuItem(title: "小猫品种", action: nil, keyEquivalent: "")
    private let breedSubmenu = NSMenu(title: "小猫品种")
    private var breedMenuItems: [CatBreed: NSMenuItem] = [:]
    private let menuMusicHeaderItem = NSMenuItem.sectionHeader(title: "Apple Music")
    private let menuPlayPauseItem = NSMenuItem(title: "播放", action: nil, keyEquivalent: "")
    private let menuPrevItem = NSMenuItem(title: "上一首", action: nil, keyEquivalent: "")
    private let menuNextItem = NSMenuItem(title: "下一首", action: nil, keyEquivalent: "")
    private let soundMenuItem = NSMenuItem(title: "开启音效", action: nil, keyEquivalent: "")
    private let volumeSlider = NSSlider(value: 70, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let volumeIconButton = NSButton(title: "", target: nil, action: nil)
    private let volumeValueLabel = NSTextField(labelWithString: "70%")
    private let updateMainMenuItem = NSMenuItem(title: "检查更新…", action: nil, keyEquivalent: "")
    private let updateSkipMenuItem = NSMenuItem(title: "跳过此版本", action: nil, keyEquivalent: "")
    private let updateNotesMenuItem = NSMenuItem(title: "在 GitHub 查看更新说明", action: nil, keyEquivalent: "")
    private let autoUpdateMenuItem = NSMenuItem(title: "自动检测更新", action: nil, keyEquivalent: "")
    private var lastAppliedState: CatSessionState?
    private var musicPhase: Double = 0
    private var musicSwayIntensity: CGFloat = 0

    // Tactile GPU squash-and-stretch + joyful wiggle when clicking/petting the cat
    private var petAnimActive = false
    private var petAnimElapsed: TimeInterval = 0
    private var petAnimDir: CGFloat = 1.0
    private static let petAnimDuration: TimeInterval = 0.58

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
    private var isHighRefresh = false
    private var currentCatVisualRect = NSRect.zero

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

    init(store: SessionStateStore, updateManager: UpdateManager) {
        self.store = store
        self.updateManager = updateManager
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

        store.onChange = { [weak self] snap in
            self?.apply(snapshot: snap)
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
            self?.contextMenu.cancelTrackingWithoutAnimation()
        }
        startFrameTimer()
    }

    func shutdown() {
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
        pillDot.layer?.cornerRadius = 3.5

        cardContent.wantsLayer = true
        cardContent.alphaValue = 0
        cardContent.isHidden = true

        stateBadge.wantsLayer = true
        stateBadge.layer?.cornerRadius = 9

        stateBadgeDot.wantsLayer = true
        stateBadgeDot.layer?.cornerRadius = 3.5

        PixelFont.registerIfNeeded()
        stateLabel.font = PixelFont.ofSize(12)
        stateLabel.textColor = .white

        toolLabel.font = PixelFont.ofSize(12)
        toolLabel.textColor = NSColor(calibratedWhite: 0.78, alpha: 1)
        toolLabel.lineBreakMode = .byTruncatingTail
        toolLabel.maximumNumberOfLines = 1
        toolLabel.usesSingleLineMode = true
        toolLabel.cell?.truncatesLastVisibleLine = true
        toolLabel.wantsLayer = true

        elapsedLabel.font = PixelFont.ofSize(12)
        elapsedLabel.textColor = NSColor(calibratedWhite: 0.52, alpha: 1)
        elapsedLabel.maximumNumberOfLines = 1
        elapsedLabel.usesSingleLineMode = true

        // Sleek monochrome Apple Music mini-player bar
        musicBar.wantsLayer = true
        musicBar.layer?.cornerRadius = 11
        musicBar.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.08).cgColor

        musicArtworkView.wantsLayer = true
        musicArtworkView.layer?.cornerRadius = 7
        musicArtworkView.layer?.masksToBounds = true
        musicArtworkView.layer?.backgroundColor = NSColor.white.cgColor
        musicArtworkView.imageScaling = .scaleProportionallyUpOrDown

        let noteCfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)
        musicArtworkIcon.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Apple Music")?
            .withSymbolConfiguration(noteCfg)
        musicArtworkIcon.contentTintColor = .black
        musicArtworkIcon.imageScaling = .scaleProportionallyDown

        musicTitleLabel.font = PixelFont.ofSize(12)
        musicTitleLabel.textColor = .white
        musicTitleLabel.lineBreakMode = .byTruncatingTail
        musicTitleLabel.maximumNumberOfLines = 1

        musicArtistLabel.font = PixelFont.ofSize(12)
        musicArtistLabel.textColor = NSColor(calibratedWhite: 0.56, alpha: 1)
        musicArtistLabel.lineBreakMode = .byTruncatingTail
        musicArtistLabel.maximumNumberOfLines = 1

        styleMusicControlButton(musicPrevButton, symbol: "backward.fill", size: 11, emphasized: false)
        musicPrevButton.target = self
        musicPrevButton.action = #selector(musicPrevious)

        styleMusicControlButton(musicPlayPauseButton, symbol: "play.fill", size: 12.5, emphasized: true)
        musicPlayPauseButton.target = self
        musicPlayPauseButton.action = #selector(musicTogglePlayPause)

        styleMusicControlButton(musicNextButton, symbol: "forward.fill", size: 11, emphasized: false)
        musicNextButton.target = self
        musicNextButton.action = #selector(musicNext)

        musicArtworkView.onClick = { [weak self] in
            self?.openAppleMusic()
        }

        styleButton(openButton, title: "打开 Antigravity", primary: true)
        openButton.target = self
        openButton.action = #selector(openAntigravity)
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") == nil {
            openButton.isEnabled = false
        }

        styleButton(quitButton, title: "退出", primary: false)
        quitButton.target = self
        quitButton.action = #selector(quitApp)

        islandView.addSubview(cardContent)
        islandView.addSubview(pillDot)
        islandView.addSubview(heroCat)

        cardContent.addSubview(stateBadge)
        stateBadge.addSubview(stateBadgeDot)
        stateBadge.addSubview(stateLabel)
        cardContent.addSubview(toolLabel)
        cardContent.addSubview(elapsedLabel)
        cardContent.addSubview(musicBar)
        musicBar.addSubview(musicArtworkView)
        musicArtworkView.addSubview(musicArtworkIcon)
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
        cardContent.addSubview(quitButton)

        let islandClick = NSClickGestureRecognizer(target: self, action: #selector(handleIslandClick(_:)))
        islandClick.buttonMask = 0x1
        islandClick.delegate = self
        islandView.addGestureRecognizer(islandClick)

        let rightClick = NSClickGestureRecognizer(target: self, action: #selector(handleRightClick(_:)))
        rightClick.buttonMask = 0x2
        islandView.addGestureRecognizer(rightClick)

        panel.orderFrontRegardless()
    }

    private func styleButton(_ button: AnimatedPillButton, title: String, primary: Bool) {
        button.title = title
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.font = PixelFont.ofSize(12)
        button.contentTintColor = primary ? .black : NSColor(calibratedWhite: 0.88, alpha: 1)
        button.layer?.cornerRadius = 9
        button.hoverScale = 1.03
        button.pressScale = 0.955
        if primary {
            button.baseBgColor = NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor
            button.hoverBgColor = NSColor.white.cgColor
            button.pressBgColor = NSColor(calibratedWhite: 0.82, alpha: 1.0).cgColor
        } else {
            button.baseBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
            button.hoverBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor
            button.pressBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.34).cgColor
        }
        button.layer?.backgroundColor = button.baseBgColor
    }

    private func styleMusicControlButton(_ button: AnimatedPillButton, symbol: String, size: CGFloat, emphasized: Bool) {
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.imagePosition = .imageOnly
        button.contentTintColor = emphasized ? .white : NSColor(calibratedWhite: 0.88, alpha: 1)
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?.withSymbolConfiguration(cfg)
        button.layer?.cornerRadius = emphasized ? 13 : 12
        button.hoverScale = 1.14
        button.pressScale = 0.84
        if emphasized {
            button.baseBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
            button.hoverBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.32).cgColor
            button.pressBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.42).cgColor
        } else {
            button.baseBgColor = NSColor.clear.cgColor
            button.hoverBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
            button.pressBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.28).cgColor
        }
        button.layer?.backgroundColor = button.baseBgColor
    }

    private func setupMenu() {
        contextMenu.delegate = self
        contextMenu.autoenablesItems = false

        // Header: live app version & cat state
        menuHeaderItem.isEnabled = false
        contextMenu.addItem(menuHeaderItem)
        contextMenu.addItem(NSMenuItem.separator())

        // Antigravity section
        let openItem = makeMenuItem(title: "打开 Antigravity", symbol: "arrow.up.forward.app", action: #selector(openAntigravity))
        let resetItem = makeMenuItem(title: "重置为空闲", symbol: "arrow.counterclockwise", action: #selector(resetIdle))
        contextMenu.addItem(openItem)
        contextMenu.addItem(resetItem)
        contextMenu.addItem(NSMenuItem.separator())

        // Cat breed switcher submenu (5 handcrafted breeds)
        menuBreedItem.image = menuSymbol("cat.fill")
        menuBreedItem.submenu = breedSubmenu
        breedSubmenu.autoenablesItems = false
        for breed in CatBreed.allCases {
            let item = NSMenuItem(title: breed.displayName, action: #selector(selectBreed(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = breed.rawValue
            item.image = makeBreedSwatchImage(color: breed.swatchNSColor)
            breedSubmenu.addItem(item)
            breedMenuItems[breed] = item
        }
        contextMenu.addItem(menuBreedItem)
        contextMenu.addItem(NSMenuItem.separator())

        // Apple Music section
        menuMusicHeaderItem.isEnabled = false
        contextMenu.addItem(menuMusicHeaderItem)

        menuPlayPauseItem.target = self
        menuPlayPauseItem.action = #selector(musicTogglePlayPause)
        menuPrevItem.target = self
        menuPrevItem.action = #selector(musicPrevious)
        menuPrevItem.image = menuSymbol("backward.fill")
        menuNextItem.target = self
        menuNextItem.action = #selector(musicNext)
        menuNextItem.image = menuSymbol("forward.fill")
        let openMusicItem = makeMenuItem(title: "打开 Apple Music", symbol: "music.note", action: #selector(openAppleMusic))

        contextMenu.addItem(menuPlayPauseItem)
        contextMenu.addItem(menuPrevItem)
        contextMenu.addItem(menuNextItem)
        contextMenu.addItem(openMusicItem)
        contextMenu.addItem(NSMenuItem.separator())

        // Sound & Volume section
        let soundHeader = NSMenuItem.sectionHeader(title: "音效与音量")
        contextMenu.addItem(soundHeader)

        soundMenuItem.target = self
        soundMenuItem.action = #selector(toggleSound)
        contextMenu.addItem(soundMenuItem)

        let volumeItem = NSMenuItem()
        volumeItem.view = buildVolumeSliderView()
        contextMenu.addItem(volumeItem)
        contextMenu.addItem(NSMenuItem.separator())

        // Update section
        let updateHeader = NSMenuItem.sectionHeader(title: "更新")
        contextMenu.addItem(updateHeader)

        updateMainMenuItem.target = self
        updateMainMenuItem.action = #selector(handleUpdateMenuPrimary)
        contextMenu.addItem(updateMainMenuItem)

        updateSkipMenuItem.target = self
        updateSkipMenuItem.action = #selector(skipUpdateVersion)
        updateSkipMenuItem.image = menuSymbol("forward.end")
        updateSkipMenuItem.isHidden = true
        contextMenu.addItem(updateSkipMenuItem)

        updateNotesMenuItem.target = self
        updateNotesMenuItem.action = #selector(openUpdateReleaseNotes)
        updateNotesMenuItem.image = menuSymbol("safari")
        updateNotesMenuItem.isHidden = true
        contextMenu.addItem(updateNotesMenuItem)

        autoUpdateMenuItem.target = self
        autoUpdateMenuItem.action = #selector(toggleAutoUpdate)
        autoUpdateMenuItem.image = menuSymbol("arrow.triangle.2.circlepath")
        contextMenu.addItem(autoUpdateMenuItem)
        contextMenu.addItem(NSMenuItem.separator())

        // Quit
        let quitItem = makeMenuItem(title: "退出 NotchCat", symbol: "power", action: #selector(quitApp), keyEquivalent: "q")
        contextMenu.addItem(quitItem)

        refreshMenuState()
    }

    private func makeMenuItem(title: String, symbol: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.image = menuSymbol(symbol)
        return item
    }

    private func menuSymbol(_ name: String) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: name)?.withSymbolConfiguration(cfg)
    }

    private func makeBreedSwatchImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size)
        img.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 10, height: 10)
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.35).setStroke()
        let border = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.0
        border.stroke()
        img.unlockFocus()
        return img
    }

    private func buildVolumeSliderView() -> NSView {
        let row = NSView(frame: NSRect(x: 0, y: 0, width: 228, height: 30))

        volumeIconButton.frame = NSRect(x: 16, y: 4, width: 22, height: 22)
        volumeIconButton.isBordered = false
        volumeIconButton.imagePosition = .imageOnly
        volumeIconButton.target = self
        volumeIconButton.action = #selector(toggleSound)

        volumeSlider.frame = NSRect(x: 42, y: 5, width: 134, height: 20)
        volumeSlider.controlSize = .small
        volumeSlider.isContinuous = true
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeSliderChanged(_:))

        volumeValueLabel.frame = NSRect(x: 180, y: 7, width: 36, height: 16)
        volumeValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        volumeValueLabel.textColor = .secondaryLabelColor
        volumeValueLabel.alignment = .right

        row.addSubview(volumeIconButton)
        row.addSubview(volumeSlider)
        row.addSubview(volumeValueLabel)
        return row
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        hoverCloseWork?.cancel(); hoverCloseWork = nil
        autoCloseWork?.cancel(); autoCloseWork = nil
        updateAutoCloseWork?.cancel(); updateAutoCloseWork = nil
        refreshMenuState()
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        let suppress = suppressNextMenuCloseCollapse
        suppressNextMenuCloseCollapse = false
        guard !suppress else { return }
        // Re-evaluate hover state gently after menu closes so card only folds if pointer actually left
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isExpanded, !self.isMenuOpen else { return }
            let mouse = NSEvent.mouseLocation
            let active = self.screenRect(for: self.currentExpandedRect()).insetBy(dx: -4, dy: -4)
            let trigger = self.screenRect(for: self.currentRestingRect()).insetBy(dx: -4, dy: -4)
            let inside = active.contains(mouse) || trigger.contains(mouse)
            self.pointerInside = inside
            if !inside {
                self.handleHoverChange(inside: false)
            }
        }
    }

    private func refreshMenuState() {
        let ver = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        menuHeaderItem.title = "NotchCat v\(ver) · \(heroCat.breed.displayName) · \(store.snapshot.state.label)"
        openButton.isEnabled = (NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") != nil)
        menuBreedItem.title = "小猫品种（\(heroCat.breed.displayName)）"
        for (breed, item) in breedMenuItems {
            item.state = (breed == heroCat.breed) ? .on : .off
        }

        let m = music.info
        if !m.title.isEmpty {
            let shortTitle = m.title.count > 18 ? String(m.title.prefix(17)) + "…" : m.title
            menuMusicHeaderItem.title = m.isPlaying ? "正在播放 · \(shortTitle)" : "已暂停 · \(shortTitle)"
        } else {
            menuMusicHeaderItem.title = "Apple Music · 未在播放"
        }
        menuPlayPauseItem.title = m.isPlaying ? "暂停播放" : "播放音乐"
        menuPlayPauseItem.image = menuSymbol(m.isPlaying ? "pause.fill" : "play.fill")
        menuPrevItem.isEnabled = m.isRunning
        menuNextItem.isEnabled = m.isRunning

        let effectiveVol = sounds.isEnabled ? Int((sounds.volume * 100.0).rounded()) : 0
        soundMenuItem.state = (sounds.isEnabled && sounds.volume > 0.005) ? .on : .off
        soundMenuItem.image = menuSymbol(volumeSymbolName(for: effectiveVol))
        volumeSlider.doubleValue = Double(effectiveVol)
        volumeValueLabel.stringValue = "\(effectiveVol)%"
        volumeIconButton.image = menuSymbol(volumeSymbolName(for: effectiveVol))

        refreshUpdateMenuState()
    }

    private func refreshUpdateMenuState() {
        updateSkipMenuItem.isHidden = true
        updateNotesMenuItem.isHidden = true

        switch updateManager.state {
        case .idle:
            updateMainMenuItem.title = "检查更新…"
            updateMainMenuItem.image = menuSymbol("arrow.triangle.2.circlepath")
            updateMainMenuItem.isEnabled = true
        case .checking:
            updateMainMenuItem.title = "正在检查更新…"
            updateMainMenuItem.image = menuSymbol("arrow.triangle.2.circlepath")
            updateMainMenuItem.isEnabled = false
        case .upToDate(let v):
            updateMainMenuItem.title = "已是最新版本 (v\(v))"
            updateMainMenuItem.image = menuSymbol("checkmark.circle")
            updateMainMenuItem.isEnabled = false
        case .available(let m, _):
            updateMainMenuItem.title = "一键更新至 \(m.tag)"
            updateMainMenuItem.image = menuSymbol("arrow.down.circle.fill")
            updateMainMenuItem.isEnabled = true
            updateSkipMenuItem.title = "跳过 \(m.tag)"
            updateSkipMenuItem.isHidden = false
            updateNotesMenuItem.isHidden = false
        case .downloading(let m, let progress):
            let pct = Int((progress * 100.0).rounded())
            updateMainMenuItem.title = "正在下载 \(m.tag) (\(pct)%) · 取消"
            updateMainMenuItem.image = menuSymbol("xmark.circle")
            updateMainMenuItem.isEnabled = true
        case .verifying(let m):
            updateMainMenuItem.title = "正在校验 \(m.tag) · 取消"
            updateMainMenuItem.image = menuSymbol("xmark.circle")
            updateMainMenuItem.isEnabled = true
        case .installing(let m):
            updateMainMenuItem.title = "正在准备重启至 \(m.tag)…"
            updateMainMenuItem.image = menuSymbol("arrow.clockwise.circle")
            updateMainMenuItem.isEnabled = false
        case .manualRequired:
            updateMainMenuItem.title = "前往 GitHub 手动下载…"
            updateMainMenuItem.image = menuSymbol("arrow.up.right.square")
            updateMainMenuItem.isEnabled = true
        case .failed(_, let m):
            updateMainMenuItem.title = "更新失败 · 重试检查"
            updateMainMenuItem.image = menuSymbol("exclamationmark.circle")
            updateMainMenuItem.isEnabled = true
            updateNotesMenuItem.isHidden = (m == nil)
        }

        let autoOn = updateManager.isAutoCheckEnabled
        autoUpdateMenuItem.state = autoOn ? .on : .off
        if case .installing = updateManager.state {
            autoUpdateMenuItem.isEnabled = false
        } else {
            autoUpdateMenuItem.isEnabled = true
        }
        autoUpdateMenuItem.toolTip = autoOn
            ? "默认开启，每 24 小时检测一次 GitHub Release"
            : "已关闭，无后台联网；仅在手动点击检查更新时联网"
    }

    private func volumeSymbolName(for percent: Int) -> String {
        if percent <= 0 { return "speaker.slash.fill" }
        if percent < 35 { return "speaker.wave.1.fill" }
        if percent < 70 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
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
            self?.startFrameTimer()
        }
    }

    private func handleActiveSpaceDidChange() {
        suppressNextMenuCloseCollapse = false
        if isMenuOpen {
            contextMenu.cancelTrackingWithoutAnimation()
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

    private func currentRestingRect() -> NSRect {
        // Extend 24pt cleanly inside the dead camera notch with a flat right edge + flat bottom edge
        // so the black wing merges 100% seamlessly with the physical MacBook notch!
        let left = notchLeftLocalX - Self.wingWidth
        let right = notchLeftLocalX + 24.0
        let bottom = Self.panelHeight - barHeight
        return NSRect(x: left, y: bottom, width: right - left, height: barHeight)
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

        let r0 = currentRestingRect()
        let r1 = currentExpandedRect()

        let left = r0.minX + (r1.minX - r0.minX) * wt
        let right = r0.maxX + (r1.maxX - r0.maxX) * wt
        let bottom = r0.minY + (r1.minY - r0.minY) * dtShape
        let top = Self.panelHeight

        // Left ear breathes smoothly from 9pt (hardware notch match) -> 10.5pt (horizontal) -> 14pt (expanded card)
        let leftShoulder = Self.restingShoulder + 1.5 * wt + (Self.expandedShoulder - Self.restingShoulder - 1.5) * dt
        // Bottom-left radius breathes gracefully 11pt -> 13.5pt during horizontal slide, then 13.5pt -> 22pt during drop
        let lbr = Self.pillBottomRadius + 2.5 * wt + (Self.cardBottomRadius - Self.pillBottomRadius - 2.5) * dt
        // Right bottom corner stays EXACTLY 0 when flush with the notch (no dent!),
        // and grows strictly smaller than the drop distance so it never eats into the notch baseline.
        let rbr = Self.cardBottomRadius * max(0, min(1, dt / 0.24))
        let rightShoulder = Self.expandedShoulder * max(0, min(1, dt / 0.18))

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
        let expandedHeadX = r1.minX + 16.0 + 44.0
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

        var catTransform = CATransform3DMakeTranslation(catOriginX, catOriginY + beatBounce + petLiftY, 0)
        catTransform = CATransform3DScale(catTransform, s, s, 1.0)
        if abs(petSX - 1.0) > 0.0005 || abs(petSY - 1.0) > 0.0005 {
            // Squash-and-stretch pivoted cleanly at paws bottom center (48, 4) in canonical 96×84 space
            catTransform = CATransform3DTranslate(catTransform, 48.0, 4.0, 0)
            catTransform = CATransform3DScale(catTransform, petSX, petSY, 1.0)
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

        let settledEndpoint = !animActive && !petAnimActive && musicSwayIntensity < 0.005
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

        // Resting status dot fades cleanly out as the card expands (stateBadgeDot takes over inside card).
        let dotAlpha: CGFloat = dt > 0.04 ? 0 : max(0, min(1, 1.0 - wt * 1.8))
        pillDot.frame = NSRect(x: notchLeftLocalX - 10, y: barCenterY - 3.5, width: 7, height: 7)
        pillDot.alphaValue = dotAlpha
        pillDot.isHidden = dotAlpha < 0.02

        // Expanded card content (status + Apple Music mini-player + optional update banner + action buttons) clipped cleanly to island mask.
        let cardW = r1.width
        let contentPhase = max(0, min(1, (dt - 0.12) / 0.88))
        let eased = 1.0 - pow(1.0 - contentPhase, 3.0)
        let slideY = (1.0 - eased) * 20.0
        let contentAlpha = max(0, min(1, (dt - 0.16) / 0.60))

        cardContent.frame = NSRect(x: r1.minX, y: r1.minY + slideY, width: cardW, height: contentH)
        cardContent.alphaValue = contentAlpha
        cardContent.isHidden = contentAlpha < 0.02

        // Top section: status badge, tool, elapsed (beside cat, aligned for crisp 12pt Fusion Pixel)
        stateBadge.frame = NSRect(x: 120, y: contentH - 36, width: 88, height: 22)
        stateBadgeDot.frame = NSRect(x: 8, y: 7.5, width: 7, height: 7)
        stateLabel.frame = NSRect(x: 20, y: 3.5, width: 62, height: 15)
        toolLabel.frame = NSRect(x: 120, y: contentH - 63, width: cardW - 134, height: 18)
        elapsedLabel.frame = NSRect(x: 120, y: contentH - 84, width: cardW - 134, height: 17)

        // Middle section: sleek monochrome Apple Music mini-player bar (42pt for crisp 2-line 12pt pixel font)
        let barW = cardW - 32
        let musicPhaseIn = max(0, min(1, (dt - 0.22) / 0.72))
        let musicEase = 1.0 - pow(1.0 - musicPhaseIn, 3.0)
        let musicShiftY = (1.0 - musicEase) * 8.0
        let musicBarY: CGFloat = isUpdateBannerVisible ? 86 : 48
        setFrameIfNeeded(musicBar, NSRect(x: 16, y: musicBarY + musicShiftY, width: barW, height: 42))
        musicBar.alphaValue = musicEase
        setFrameIfNeeded(musicArtworkView, NSRect(x: 6, y: 6, width: 30, height: 30))
        setFrameIfNeeded(musicArtworkIcon, NSRect(x: 5, y: 5, width: 20, height: 20))
        setFrameIfNeeded(musicTitleLabel, NSRect(x: 43, y: 21, width: barW - 130, height: 16))
        setFrameIfNeeded(musicArtistLabel, NSRect(x: 43, y: 5, width: barW - 130, height: 15))
        setFrameIfNeeded(musicPrevButton, NSRect(x: barW - 84, y: 9, width: 24, height: 24))
        setFrameIfNeeded(musicPlayPauseButton, NSRect(x: barW - 58, y: 8, width: 26, height: 26))
        setFrameIfNeeded(musicNextButton, NSRect(x: barW - 30, y: 9, width: 24, height: 24))

        // Optional update banner tucked cleanly between music bar and action buttons
        updateBannerView.isHidden = !isUpdateBannerVisible
        if isUpdateBannerVisible {
            setFrameIfNeeded(updateBannerView, NSRect(x: 16, y: 48 + musicShiftY, width: barW, height: 30))
            updateBannerView.alphaValue = musicEase
        }

        // Bottom section: primary actions (subtle staggered cascade behind music bar!)
        let btnPhaseIn = max(0, min(1, (dt - 0.30) / 0.68))
        let btnEase = 1.0 - pow(1.0 - btnPhaseIn, 3.0)
        let btnShiftY = (1.0 - btnEase) * 10.0
        setFrameIfNeeded(openButton, NSRect(x: 16, y: 12 + btnShiftY, width: 194, height: 28))
        openButton.alphaValue = btnEase
        setFrameIfNeeded(quitButton, NSRect(x: cardW - 16 - 78, y: 12 + btnShiftY, width: 78, height: 28))
        quitButton.alphaValue = btnEase
    }

    private func setFrameIfNeeded(_ view: NSView, _ rect: NSRect) {
        if view.frame != rect {
            view.frame = rect
        }
    }

    private func setExpanded(_ expand: Bool, silent: Bool = false) {
        guard expand != isExpanded else { return }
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
            installExpandedMonitors()
            startElapsedTimer()
            updateElapsedText()
        } else {
            removeExpandedMonitors()
            stopElapsedTimer()
            openButton.resetVisualState()
            quitButton.resetVisualState()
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
        setFrameRate(high: animActive || petAnimActive)
    }

    private func setFrameRate(high: Bool) {
        if frameTimer != nil && isHighRefresh == high { return }
        frameTimer?.invalidate()
        isHighRefresh = high
        lastTickTime = ProcessInfo.processInfo.systemUptime
        let interval: TimeInterval = high ? (1.0 / 120.0) : (1.0 / 30.0)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = high ? 0.0 : 0.005
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopTimers() {
        frameTimer?.invalidate(); frameTimer = nil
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
                if !petAnimActive { setFrameRate(high: false) }
            }
            needsGeometryRefresh = true
        }

        if petAnimActive {
            petAnimElapsed += dt
            if petAnimElapsed >= Self.petAnimDuration {
                petAnimActive = false
                petAnimElapsed = 0
                if !animActive { setFrameRate(high: false) }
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

        // Hover hit testing
        let mouse = NSEvent.mouseLocation
        let triggerRect = screenRect(for: currentRestingRect()).insetBy(dx: -4, dy: -4)
        let expandedHitRect = screenRect(for: currentExpandedRect()).insetBy(dx: -4, dy: -4)
        let hit = isExpanded ? (expandedHitRect.contains(mouse) || triggerRect.contains(mouse)) : triggerRect.contains(mouse)
        panel.ignoresMouseEvents = !hit

        if hit != pointerInside {
            pointerInside = hit
            handleHoverChange(inside: hit)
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
        lastAppliedState = snapshot.state
        let wasExpanded = isExpanded

        heroCat.state = snapshot.state
        let dotColor = dotNSColor(for: snapshot.state)
        stateBadgeDot.layer?.backgroundColor = dotColor.cgColor
        stateBadge.layer?.backgroundColor = dotColor.withAlphaComponent(0.18).cgColor
        stateLabel.stringValue = snapshot.state.label
        updateToolLabel(for: snapshot)
        updateElapsedText()
        refreshPillDotColor()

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

        if let art = musicInfo.artwork {
            musicArtworkView.image = art
            musicArtworkView.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 1).cgColor
            musicArtworkIcon.isHidden = true
        } else {
            musicArtworkView.image = nil
            musicArtworkView.layer?.backgroundColor = NSColor.white.cgColor
            musicArtworkIcon.isHidden = false
        }

        let symbolName = musicInfo.isPlaying ? "pause.fill" : "play.fill"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        musicPlayPauseButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: symbolName)?.withSymbolConfiguration(cfg)
        if let prevPlaying = lastMusicPlayingState, prevPlaying != musicInfo.isPlaying, isExpanded {
            musicPlayPauseButton.playPop()
        }
        lastMusicPlayingState = musicInfo.isPlaying
        musicBar.layer?.backgroundColor = musicInfo.isPlaying
            ? NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
            : NSColor(calibratedWhite: 1.0, alpha: 0.08).cgColor
        musicBar.layer?.borderWidth = musicInfo.isPlaying ? 1.0 : 0.0
        musicBar.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
    }

    private func refreshPillDotColor() {
        if store.snapshot.state == .idle && music.info.isPlaying {
            pillDot.layer?.backgroundColor = NSColor.white.cgColor
        } else {
            pillDot.layer?.backgroundColor = dotNSColor(for: store.snapshot.state).cgColor
        }
    }

    private func updateToolLabel(for snapshot: SessionSnapshot) {
        let friendlyTool = snapshot.lastTool.map { Self.friendlyToolName($0) }
        let prefix: String
        let value: String
        let prefixColor = NSColor(calibratedWhite: 0.48, alpha: 1)
        let valueColor: NSColor

        switch snapshot.state {
        case .idle:
            prefix = "状态 "
            value = "待命中 · 随时开工"
            valueColor = NSColor(calibratedWhite: 0.62, alpha: 1)
        case .thinking:
            if let tool = friendlyTool {
                prefix = "上步 "
                value = tool
            } else {
                prefix = "思考 "
                value = "梳理思路中..."
            }
            valueColor = NSColor(calibratedRed: 0.84, green: 0.78, blue: 1.0, alpha: 1)
        case .working:
            prefix = "正在 "
            value = friendlyTool ?? "执行任务中..."
            valueColor = NSColor(calibratedWhite: 0.94, alpha: 1)
        case .done:
            prefix = "完成 "
            value = friendlyTool ?? "本轮任务已结束"
            valueColor = NSColor(calibratedRed: 0.64, green: 0.96, blue: 0.78, alpha: 1)
        case .error:
            prefix = "异常 "
            value = friendlyTool ?? "执行中断"
            valueColor = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.64, alpha: 1)
        }

        let combined = prefix + value
        let font = PixelFont.ofSize(12)
        let attr = NSMutableAttributedString(string: combined, attributes: [.font: font, .foregroundColor: valueColor])
        attr.addAttribute(.foregroundColor, value: prefixColor, range: NSRange(location: 0, length: (prefix as NSString).length))

        let changed = toolLabel.attributedStringValue.string != combined
        if changed && isExpanded && !cardContent.isHidden {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.14
            toolLabel.layer?.add(fade, forKey: "notchcat.tool.fade")
        }
        toolLabel.attributedStringValue = attr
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
        case .idle:     return NSColor(calibratedRed: 0.52, green: 0.60, blue: 0.72, alpha: 1)
        case .thinking: return NSColor(calibratedRed: 0.72, green: 0.58, blue: 1.00, alpha: 1)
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
        guard let interval else {
            elapsedLabel.stringValue = "耗时：--:--"
            return
        }
        let total = Int(interval)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        elapsedLabel.stringValue = h > 0
            ? String(format: "耗时：%d:%02d:%02d", h, m, s)
            : String(format: "耗时：%02d:%02d", m, s)
    }

    private func updateControlHoverStates(mouseScreen: NSPoint) {
        let active = isExpanded && dropVal > 0.72 && !cardContent.isHidden
        guard active else {
            openButton.setHovered(false)
            quitButton.setHovered(false)
            musicPrevButton.setHovered(false)
            musicPlayPauseButton.setHovered(false)
            musicNextButton.setHovered(false)
            musicArtworkView.setHovered(false)
            updateBannerView.updateHover(pointInPanel: .zero, active: false)
            return
        }
        let ptInPanel = NSPoint(x: mouseScreen.x - panel.frame.origin.x, y: mouseScreen.y - panel.frame.origin.y)
        openButton.setHovered(openButton.bounds.contains(openButton.convert(ptInPanel, from: nil)))
        quitButton.setHovered(quitButton.bounds.contains(quitButton.convert(ptInPanel, from: nil)))
        musicPrevButton.setHovered(musicPrevButton.bounds.contains(musicPrevButton.convert(ptInPanel, from: nil)))
        musicPlayPauseButton.setHovered(musicPlayPauseButton.bounds.contains(musicPlayPauseButton.convert(ptInPanel, from: nil)))
        musicNextButton.setHovered(musicNextButton.bounds.contains(musicNextButton.convert(ptInPanel, from: nil)))
        musicArtworkView.setHovered(musicArtworkView.bounds.contains(musicArtworkView.convert(ptInPanel, from: nil)))
        updateBannerView.updateHover(pointInPanel: ptInPanel, active: isUpdateBannerVisible)
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        let pt = event.locationInWindow
        var interactiveViews: [NSView] = [
            openButton, quitButton,
            musicPrevButton, musicPlayPauseButton, musicNextButton,
            musicArtworkView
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
            if currentRestingRect().insetBy(dx: -4, dy: -4).contains(pt) {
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

    @objc private func selectBreed(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let breed = CatBreed(rawValue: raw) else { return }
        CatBreed.saved = breed
        heroCat.breed = breed
        refreshMenuState()
        triggerPetBounce()
        heroCat.triggerBreedGreeting()
        if !screenAsleep {
            sounds.play(.open, ignoreCooldown: true)
        }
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

    @objc private func volumeSliderChanged(_ sender: NSSlider) {
        let pct = Int(sender.doubleValue.rounded())
        let norm = Float(pct) / 100.0
        sounds.volume = norm
        sounds.isEnabled = pct > 0
        volumeValueLabel.stringValue = "\(pct)%"
        let sym = menuSymbol(volumeSymbolName(for: pct))
        volumeIconButton.image = sym
        soundMenuItem.image = sym
        soundMenuItem.state = pct > 0 ? .on : .off

        // Debounced preview chime (works reliably inside NSMenu tracking & keyboard arrow adjusts).
        volumePreviewWork?.cancel()
        volumePreviewWork = nil
        if pct > 0 {
            let work = DispatchWorkItem { [weak self] in
                self?.sounds.play(.open)
            }
            volumePreviewWork = work
            RunLoop.main.add(Timer(fire: Date().addingTimeInterval(0.16), interval: 0, repeats: false) { _ in
                work.perform()
            }, forMode: .common)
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
        contextMenu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func openAntigravity() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") else { return }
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
    }
}

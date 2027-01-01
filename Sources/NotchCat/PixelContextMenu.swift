import AppKit
import QuartzCore

/// Entry model for the Stardew-Valley-styled pixel dialog context menu.
enum PixelMenuEntry {
    case header(text: String, leftIcon: StardewTheme.PixelIcon? = nil, rightIcon: StardewTheme.PixelIcon? = nil)
    case section(title: String, icon: StardewTheme.PixelIcon? = nil)
    case divider
    case action(
        id: String,
        title: String,
        icon: StardewTheme.PixelIcon,
        iconAccent: NSColor = StardewTheme.rivetMid,
        enabled: Bool = true,
        checked: Bool? = nil,
        hasSubmenu: Bool = false,
        handler: (() -> Void)? = nil
    )
    case breedOption(
        breed: CatBreed,
        selected: Bool,
        handler: () -> Void
    )
    case volumeBar(
        percent: Int,
        isMuted: Bool,
        onToggleMute: () -> Void,
        onChange: (Int) -> Void
    )
}

/// Non-activating popup `NSPanel` rendering a sleek Dark-Pixel OLED menu (`#131313` stepped carbon box,
/// dual-comet `1pt` border shimmer sweep, anchor spring pop, top-to-bottom waterfall row cascade,
/// gliding keycap hover highlight, and linked side submenu).
final class PixelContextMenu: NSObject {
    var onWillOpen: (() -> Void)?
    var onDidClose: (() -> Void)?
    var submenuEntriesProvider: (() -> [PixelMenuEntry])?

    private static let panelPad: CGFloat = 14

    private var mainPanel: MenuPanel?
    private var subPanel: MenuPanel?
    private var mainView: PixelMenuContentView?
    private var subView: PixelMenuContentView?
    private var mainPivot: CGPoint = .zero
    private var subPivot: CGPoint = .zero
    private var submenuOpenedLeft = false
    private var submenuHideWork: DispatchWorkItem?
    private var closingPanels: [MenuPanel] = []

    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var localEscapeKeyMonitor: Any?
    private var mouseMoveMonitor: Any?
    private var openGeneration: Int = 0

    private(set) var isOpen = false
    private var anchorPoint: NSPoint = .zero
    private var submenuTriggerFrame: NSRect = .zero

    private final class MenuPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var mainContentScreenRect: NSRect? {
        mainPanel?.frame.insetBy(dx: Self.panelPad, dy: Self.panelPad)
    }

    private var subContentScreenRect: NSRect? {
        subPanel?.frame.insetBy(dx: Self.panelPad, dy: Self.panelPad)
    }

    func show(entries: [PixelMenuEntry], at screenPoint: NSPoint) {
        dismiss(animated: false)
        openGeneration &+= 1
        onWillOpen?()

        let width: CGFloat = 236
        let content = PixelMenuContentView(
            entries: entries,
            width: width,
            isSubmenu: false
        )
        content.onDismiss = { [weak self] in self?.dismiss(animated: true) }
        content.onHoverSubmenuTrigger = { [weak self] rectInView in
            self?.submenuHideWork?.cancel()
            self?.submenuHideWork = nil
            self?.showSubmenuIfNeeded(triggerRect: rectInView)
        }
        content.onHoverNonSubmenu = { [weak self] in
            self?.scheduleHideSubmenu()
        }

        let size = content.preferredSize
        let contentOrigin = clampedOrigin(preferredTopLeft: screenPoint, size: size, allowAboveVisibleTop: true)
        let panelFrame = NSRect(origin: contentOrigin, size: size).insetBy(dx: -Self.panelPad, dy: -Self.panelPad)
        let panel = makePanel(frame: panelFrame, content: content)

        // Pivot directly at the exact right-click cursor point in content-local coords
        // (leaving AppKit's layer.anchorPoint untouched at (0, 0) so layout never resets it).
        let pivot = CGPoint(
            x: max(0.0, min(size.width, screenPoint.x - contentOrigin.x)),
            y: max(0.0, min(size.height, screenPoint.y - contentOrigin.y))
        )
        self.mainPivot = pivot

        self.mainView = content
        self.mainPanel = panel
        self.anchorPoint = screenPoint
        self.isOpen = true

        content.startMicroMotion()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        animateIn(content: content, pivot: pivot, offsetX: 0, offsetY: 0, isSubmenu: false)

        installMonitors()
    }

    func updateEntries(_ entries: [PixelMenuEntry]) {
        guard isOpen, let panel = mainPanel, let content = mainView, let oldContentRect = mainContentScreenRect else { return }
        content.updateEntries(entries)
        let newSize = content.preferredSize
        let topLeft = NSPoint(x: oldContentRect.minX, y: oldContentRect.maxY)
        let newContentOrigin = clampedOrigin(preferredTopLeft: topLeft, size: newSize, allowAboveVisibleTop: true)
        let newPanelFrame = NSRect(origin: newContentOrigin, size: newSize).insetBy(dx: -Self.panelPad, dy: -Self.panelPad)
        let updatedPivot = CGPoint(
            x: max(0.0, min(newSize.width, anchorPoint.x - newContentOrigin.x)),
            y: max(0.0, min(newSize.height, anchorPoint.y - newContentOrigin.y))
        )
        mainPivot = updatedPivot
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(newPanelFrame, display: true)
        if let containerLayer = panel.contentView?.layer {
            containerLayer.frame = NSRect(origin: .zero, size: newPanelFrame.size)
        }
        content.frame = NSRect(x: Self.panelPad, y: Self.panelPad, width: newSize.width, height: newSize.height)
        if let layer = content.layer {
            layer.shadowPath = CGPath(rect: CGRect(origin: .zero, size: newSize), transform: nil)
        }
        CATransaction.commit()
    }

    func dismiss(animated: Bool = true) {
        guard isOpen || mainPanel != nil else { return }
        submenuHideWork?.cancel()
        submenuHideWork = nil
        removeMonitors()
        hideSubmenu(animated: animated)

        let closingPanel = mainPanel
        let closingView = mainView
        let pivot = mainPivot
        mainPanel = nil
        mainView = nil
        isOpen = false

        closingView?.stopMicroMotion()
        if let closingPanel, let closingView {
            closingPanel.ignoresMouseEvents = true
            if animated {
                animateOut(panel: closingPanel, content: closingView, pivot: pivot, offsetX: 0, offsetY: 0, isSubmenu: false)
            } else {
                closingPanel.orderOut(nil)
            }
        }
        onDidClose?()
    }

    private func scheduleHideSubmenu() {
        guard subPanel != nil else { return }
        submenuHideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.subPanel != nil else { return }
            let pt = NSEvent.mouseLocation
            if self.subContentScreenRect?.contains(pt) == true { return }
            self.hideSubmenu(animated: true)
        }
        submenuHideWork = work
        // 0.14s diagonal grace delay so moving from "小猫品种" into the side submenu never drops it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func showSubmenuIfNeeded(triggerRect: NSRect) {
        submenuHideWork?.cancel()
        submenuHideWork = nil
        guard let mainContentRect = mainContentScreenRect, let provider = submenuEntriesProvider else { return }
        submenuTriggerFrame = triggerRect
        if subPanel != nil { return }

        let entries = provider()
        let content = PixelMenuContentView(
            entries: entries,
            width: 156,
            isSubmenu: true
        )
        content.onDismiss = { [weak self] in self?.dismiss(animated: true) }

        let size = content.preferredSize
        let triggerScreenY = mainContentRect.minY + triggerRect.maxY + 6
        var subX = mainContentRect.maxX - 4
        var openedLeft = false
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mainContentRect.origin) }) ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            if subX + size.width > vf.maxX - 6 {
                subX = mainContentRect.minX - size.width + 4
                openedLeft = true
            }
            subX = max(vf.minX + 6, min(subX, vf.maxX - size.width - 6))
        }
        let contentOrigin = clampedOrigin(preferredTopLeft: NSPoint(x: subX, y: triggerScreenY), size: size)
        let panelFrame = NSRect(origin: contentOrigin, size: size).insetBy(dx: -Self.panelPad, dy: -Self.panelPad)
        let panel = makePanel(frame: panelFrame, content: content)
        let pivot = CGPoint(x: openedLeft ? size.width : 0.0, y: size.height)

        submenuOpenedLeft = openedLeft
        subPivot = pivot
        subView = content
        subPanel = panel

        content.startMicroMotion()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        animateIn(content: content, pivot: pivot, offsetX: openedLeft ? 10 : -10, offsetY: 0, isSubmenu: true)
    }

    private func hideSubmenu(animated: Bool = true) {
        submenuHideWork?.cancel()
        submenuHideWork = nil
        guard let closingPanel = subPanel, let closingView = subView else {
            subPanel = nil
            subView = nil
            return
        }
        let pivot = subPivot
        let openedLeft = submenuOpenedLeft
        subPanel = nil
        subView = nil
        closingView.stopMicroMotion()
        closingPanel.ignoresMouseEvents = true
        if animated {
            animateOut(panel: closingPanel, content: closingView, pivot: pivot, offsetX: openedLeft ? 7 : -7, offsetY: 0, isSubmenu: true)
        } else {
            closingPanel.orderOut(nil)
        }
    }

    private func makePanel(frame: NSRect, content: NSView) -> MenuPanel {
        let panel = MenuPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Render shadow directly on content.layer so it scales smoothly with zero AppKit shadow lag.
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 6)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false

        // Layer-hosting container so Core Animation transforms run smoothly from frame 0.
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let hostLayer = CALayer()
        hostLayer.frame = container.bounds
        hostLayer.backgroundColor = NSColor.clear.cgColor
        container.layer = hostLayer
        container.wantsLayer = true

        content.wantsLayer = true
        content.frame = NSRect(x: Self.panelPad, y: Self.panelPad, width: content.frame.width, height: content.frame.height)
        if let layer = content.layer {
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = 0.62
            layer.shadowRadius = 12
            layer.shadowOffset = CGSize(width: 0, height: -5)
            layer.shadowPath = CGPath(rect: CGRect(origin: .zero, size: content.frame.size), transform: nil)
            layer.masksToBounds = false
        }
        container.addSubview(content)
        panel.contentView = container
        return panel
    }

    /// Scales around `pivot` (in content-local coords) without mutating AppKit's `layer.anchorPoint`.
    private func makePivotTransform(pivot: CGPoint, scaleX: CGFloat, scaleY: CGFloat, tx: CGFloat, ty: CGFloat) -> CATransform3D {
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, pivot.x + tx, pivot.y + ty, 0)
        t = CATransform3DScale(t, scaleX, scaleY, 1.0)
        t = CATransform3DTranslate(t, -pivot.x, -pivot.y, 0)
        return t
    }

    private func animateIn(content: NSView, pivot: CGPoint, offsetX: CGFloat, offsetY: CGFloat, isSubmenu: Bool) {
        guard let layer = content.layer else { return }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 0.08
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "popOpacity")
            CATransaction.commit()
            return
        }

        let startTransform = makePivotTransform(
            pivot: pivot,
            scaleX: isSubmenu ? 0.86 : 0.80,
            scaleY: isSubmenu ? 0.92 : 0.74,
            tx: offsetX,
            ty: isSubmenu ? offsetY : (offsetY + 4.0)
        )

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startTransform)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 0.56
        spring.stiffness = 620
        spring.damping = 24
        spring.initialVelocity = isSubmenu ? 2.0 : 2.6
        spring.duration = spring.settlingDuration

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = isSubmenu ? 0.08 : 0.09
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1.0
        layer.transform = CATransform3DIdentity
        layer.add(spring, forKey: "popTransform")
        layer.add(fade, forKey: "popOpacity")
        CATransaction.commit()
    }

    private func animateOut(panel: MenuPanel, content: NSView, pivot: CGPoint, offsetX: CGFloat, offsetY: CGFloat, isSubmenu: Bool) {
        guard let layer = content.layer else {
            panel.orderOut(nil)
            return
        }
        closingPanels.append(panel)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration: CFTimeInterval = reduceMotion ? 0.07 : (isSubmenu ? 0.09 : 0.11)
        let currentOpacity = layer.presentation()?.opacity ?? layer.opacity
        let currentTransform = layer.presentation()?.transform ?? layer.transform
        let endTransform = makePivotTransform(
            pivot: pivot,
            scaleX: isSubmenu ? 0.86 : 0.84,
            scaleY: isSubmenu ? 0.92 : 0.80,
            tx: offsetX,
            ty: isSubmenu ? offsetY : (offsetY + 2.0)
        )

        var cleanedUp = false
        let finish: () -> Void = { [weak self, weak panel] in
            guard !cleanedUp else { return }
            cleanedUp = true
            guard let panel else { return }
            panel.orderOut(nil)
            self?.closingPanels.removeAll { $0 === panel }
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async(execute: finish)
        }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = currentOpacity
        fade.toValue = 0.0
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
        layer.add(fade, forKey: "popOpacity")

        if !reduceMotion {
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = NSValue(caTransform3D: currentTransform)
            shrink.toValue = NSValue(caTransform3D: endTransform)
            shrink.duration = duration
            shrink.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
            layer.add(shrink, forKey: "popTransform")
        }

        CATransaction.setDisableActions(true)
        layer.opacity = 0.0
        if !reduceMotion {
            layer.transform = endTransform
        }
        CATransaction.commit()

        // Safety fallback in case Core Animation skips completion on display sleep / space change.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.06, execute: finish)
    }

    private func clampedOrigin(preferredTopLeft: NSPoint, size: NSSize, allowAboveVisibleTop: Bool = false) -> NSPoint {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(preferredTopLeft) }) ?? NSScreen.main
        var x = floor(preferredTopLeft.x)
        var y = floor(preferredTopLeft.y - size.height)
        if let screen {
            let vf = screen.visibleFrame
            if x + size.width > vf.maxX - 8 {
                x = floor(vf.maxX - size.width - 8)
            }
            if x < vf.minX + 8 { x = floor(vf.minX + 8) }
            if y < vf.minY + 8 { y = floor(vf.minY + 8) }
            let upperLimit = allowAboveVisibleTop ? (screen.frame.maxY - 2) : (vf.maxY - 4)
            if y + size.height > upperLimit {
                y = floor(upperLimit - size.height)
            }
        }
        return NSPoint(x: x, y: y)
    }

    private func installMonitors() {
        removeMonitors()
        let gen = openGeneration
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.isOpen, self.openGeneration == gen else { return }
            let pt = NSEvent.mouseLocation
            let inMain = self.mainContentScreenRect?.contains(pt) ?? false
            let inSub = self.subContentScreenRect?.contains(pt) ?? false
            if !inMain && !inSub {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isOpen, self.openGeneration == gen else { return }
                    self.dismiss(animated: true)
                }
            }
        }
        // Global monitors only observe other apps; catch clicks on NotchCat's own card/wing locally.
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isOpen else { return event }
            let pt = NSEvent.mouseLocation
            let inMain = (event.window === self.mainPanel) && (self.mainContentScreenRect?.contains(pt) ?? false)
            let inSub = (event.window === self.subPanel) && (self.subContentScreenRect?.contains(pt) ?? false)
            if !inMain && !inSub {
                self.dismiss(animated: true)
                return nil
            }
            return event
        }
        escapeKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, self.openGeneration == gen, event.keyCode == 53 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOpen, self.openGeneration == gen else { return }
                self.dismiss(animated: true)
            }
        }
        localEscapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, event.keyCode == 53 else { return event }
            self.dismiss(animated: true)
            return nil
        }
        // Global mouseMoved so hover highlights always stay crisp even when NotchCat is non-active.
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.updateHoverAtScreenPoint(NSEvent.mouseLocation)
        }
    }

    private func updateHoverAtScreenPoint(_ pt: NSPoint) {
        if let subRect = subContentScreenRect, let subView {
            if subRect.contains(pt) {
                submenuHideWork?.cancel()
                submenuHideWork = nil
                let local = NSPoint(x: pt.x - subRect.minX, y: pt.y - subRect.minY)
                subView.updateHover(localPoint: local)
                mainView?.keepSubmenuRowHighlighted()
                return
            } else {
                subView.updateHover(localPoint: NSPoint(x: -100, y: -100))
            }
        }
        if let mainRect = mainContentScreenRect, let mainView {
            if mainRect.contains(pt) {
                let local = NSPoint(x: pt.x - mainRect.minX, y: pt.y - mainRect.minY)
                mainView.updateHover(localPoint: local)
            } else {
                mainView.updateHover(localPoint: NSPoint(x: -100, y: -100))
            }
        }
    }

    private func removeMonitors() {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = escapeKeyMonitor { NSEvent.removeMonitor(m); escapeKeyMonitor = nil }
        if let m = localEscapeKeyMonitor { NSEvent.removeMonitor(m); localEscapeKeyMonitor = nil }
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m); mouseMoveMonitor = nil }
    }
}

/// Inner view rendering the Dark-Pixel stepped carbon menu box, dual-comet border shimmer,
/// top-to-bottom staggered waterfall row reveal, gliding dark keycap highlight, and silver pixel volume bar.
final class PixelMenuContentView: NSView {
    var onDismiss: (() -> Void)?
    var onHoverSubmenuTrigger: ((NSRect) -> Void)?
    var onHoverNonSubmenu: (() -> Void)?

    private var entries: [PixelMenuEntry]
    private var rowRects: [NSRect] = []
    private let fixedWidth: CGFloat
    private let isSubmenu: Bool

    private var hoveredIndex: Int?
    private var clickedIndex: Int?
    private var draggingVolumeIndex: Int?
    private var localVolumePercent: Int = 70
    private var localVolumeMuted: Bool = false

    // Smooth 60Hz menu timeline & micro-motion (runs ONLY while menu is open -> zero idle cost when closed)
    private var microTimer: Timer?
    private var lastMicroTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var animPhase: Double = 0
    private var openElapsed: TimeInterval = 0
    private var reduceMotionActive = false
    private var visualHoverY: CGFloat?
    private var visualHoverAlpha: CGFloat = 0
    private var lastCursorBob: Int = 0

    private static let framePad: CGFloat = 6
    private static let rowHeightAction: CGFloat = 24
    private static let rowHeightHeader: CGFloat = 24
    private static let rowHeightSection: CGFloat = 17
    private static let rowHeightDivider: CGFloat = 9
    private static let rowHeightVolume: CGFloat = 26
    private static let cascadeCompleteTime: TimeInterval = 0.27

    private var shimmerDuration: TimeInterval {
        isSubmenu ? 0.32 : 0.42
    }

    var shimmerProgress: CGFloat? {
        guard !reduceMotionActive, openElapsed < shimmerDuration else { return nil }
        return CGFloat(max(0.0, min(1.0, openElapsed / shimmerDuration)))
    }

    static func splitHeaderText(_ raw: String) -> (title: String, version: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: " v", options: .backwards) {
            let verBody = trimmed[range.upperBound...]
            if let first = verBody.first, first.isNumber || first == "?" {
                let title = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    return (title, "v" + String(verBody))
                }
            }
        }
        return (trimmed, nil)
    }

    static func rowRevealState(index: Int, elapsed: TimeInterval, reduceMotion: Bool) -> (alpha: CGFloat, offsetY: CGFloat) {
        if reduceMotion {
            return (1.0, 0.0)
        }
        let delay = min(0.13, Double(max(0, index)) * 0.010)
        let duration = 0.13
        let rawT = max(0.0, min(1.0, (elapsed - delay) / duration))
        let eased = CGFloat(1.0 - pow(1.0 - rawT, 3.0))
        let rawOffset = (1.0 - eased) * 4.0
        let offsetY = (rawOffset * 2.0).rounded() / 2.0
        return (alpha: eased, offsetY: offsetY)
    }

    var preferredSize: NSSize {
        var totalH = Self.framePad * 2 + 4
        for e in entries {
            totalH += rowHeight(for: e)
        }
        return NSSize(width: fixedWidth, height: totalH)
    }

    init(
        entries: [PixelMenuEntry],
        width: CGFloat,
        isSubmenu: Bool,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    ) {
        self.entries = entries
        self.fixedWidth = width
        self.isSubmenu = isSubmenu
        self.reduceMotionActive = reduceMotion
        if reduceMotion {
            self.openElapsed = 10.0
        }
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: width, height: 100)))
        syncLocalVolume()
        recomputeLayout()
        frame = NSRect(origin: .zero, size: preferredSize)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    deinit {
        stopMicroMotion()
    }

    func startMicroMotion() {
        guard microTimer == nil else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !reduceMotionActive {
            reduceMotionActive = true
            openElapsed = 10.0
            needsDisplay = true
        }
        lastMicroTime = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepMicroMotion()
        }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        microTimer = t
    }

    func stopMicroMotion() {
        microTimer?.invalidate()
        microTimer = nil
    }

    func advanceTimelineForTesting(dt: TimeInterval) {
        advanceTimeline(dt: dt)
    }

    func rowIndexAtPointForTesting(_ pt: NSPoint) -> Int? {
        rowRects.firstIndex(where: { $0.contains(pt) })
    }

    private func stepMicroMotion() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(max(now - lastMicroTime, 0.001), 0.05)
        lastMicroTime = now
        advanceTimeline(dt: dt)
    }

    private func advanceTimeline(dt: TimeInterval) {
        animPhase += dt
        var dirty = false

        let summonEnd = max(shimmerDuration, Self.cascadeCompleteTime) + 0.04
        if !reduceMotionActive && openElapsed < summonEnd {
            openElapsed += dt
            dirty = true
        }

        // Smooth gliding dark-keycap hover band across rows
        let targetAlpha: CGFloat = hoveredIndex != nil ? 1.0 : 0.0
        let alphaK = CGFloat(1.0 - exp(-22.0 * dt))
        let newAlpha = visualHoverAlpha + (targetAlpha - visualHoverAlpha) * alphaK
        if abs(newAlpha - visualHoverAlpha) > 0.005 {
            visualHoverAlpha = abs(targetAlpha - newAlpha) < 0.01 ? targetAlpha : newAlpha
            dirty = true
        }

        if let idx = hoveredIndex, idx < rowRects.count {
            let targetY = rowRects[idx].minY
            if let curY = visualHoverY {
                let yK = CGFloat(1.0 - exp(-28.0 * dt))
                let nextY = curY + (targetY - curY) * yK
                if abs(nextY - curY) > 0.1 {
                    visualHoverY = abs(targetY - nextY) < 0.25 ? targetY : nextY
                    dirty = true
                }
            } else {
                visualHoverY = targetY
                dirty = true
            }

            let bob = sin(animPhase * 7.5) > 0.0 ? 1 : 0
            if bob != lastCursorBob {
                lastCursorBob = bob
                dirty = true
            }
        } else if visualHoverAlpha <= 0.01 {
            visualHoverY = nil
        }

        if dirty {
            needsDisplay = true
        }
    }

    func updateEntries(_ newEntries: [PixelMenuEntry]) {
        self.entries = newEntries
        syncLocalVolume()
        recomputeLayout()
        needsDisplay = true
    }

    private func syncLocalVolume() {
        for e in entries {
            if case .volumeBar(let pct, let muted, _, _) = e {
                localVolumePercent = pct
                localVolumeMuted = muted
            }
        }
    }

    private func rowHeight(for entry: PixelMenuEntry) -> CGFloat {
        switch entry {
        case .header:      return Self.rowHeightHeader
        case .section:     return Self.rowHeightSection
        case .divider:     return Self.rowHeightDivider
        case .action:      return Self.rowHeightAction
        case .breedOption: return Self.rowHeightAction
        case .volumeBar:   return Self.rowHeightVolume
        }
    }

    private func recomputeLayout() {
        let size = preferredSize
        var y = size.height - Self.framePad - 2
        rowRects = []
        rowRects.reserveCapacity(entries.count)
        let innerX = Self.framePad
        let innerW = fixedWidth - Self.framePad * 2
        for e in entries {
            let h = rowHeight(for: e)
            y -= h
            rowRects.append(NSRect(x: innerX, y: y, width: innerW, height: h))
        }
    }

    func keepSubmenuRowHighlighted() {
        for (idx, e) in entries.enumerated() {
            if case .action(_, _, _, _, _, _, true, _) = e {
                if hoveredIndex != idx {
                    hoveredIndex = idx
                    needsDisplay = true
                }
                return
            }
        }
    }

    func updateHover(localPoint: NSPoint) {
        var newHover: Int?
        for (idx, rect) in rowRects.enumerated() where rect.contains(localPoint) {
            switch entries[idx] {
            case .action(_, _, _, _, let enabled, _, _, _):
                if enabled { newHover = idx }
            case .breedOption:
                newHover = idx
            default:
                break
            }
            break
        }
        if newHover != hoveredIndex {
            hoveredIndex = newHover
            needsDisplay = true
            if let idx = newHover, case .action(_, _, _, _, true, _, true, _) = entries[idx] {
                onHoverSubmenuTrigger?(rowRects[idx])
            } else if newHover != nil || !bounds.contains(localPoint) {
                onHoverNonSubmenu?()
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(localPoint: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = rowRects.firstIndex(where: { $0.contains(pt) }) else { return }

        switch entries[idx] {
        case .action(_, _, _, _, let enabled, _, let hasSubmenu, let handler):
            guard enabled else { return }
            if hasSubmenu {
                onHoverSubmenuTrigger?(rowRects[idx])
                return
            }
            hoveredIndex = idx
            visualHoverY = rowRects[idx].minY
            visualHoverAlpha = 1.0
            clickedIndex = idx
            needsDisplay = true
            onDismiss?()
            handler?()

        case .breedOption(_, _, let handler):
            hoveredIndex = idx
            visualHoverY = rowRects[idx].minY
            visualHoverAlpha = 1.0
            clickedIndex = idx
            needsDisplay = true
            onDismiss?()
            handler()

        case .volumeBar(_, _, let onToggleMute, let onChange):
            let rect = rowRects[idx]
            let speakerRect = NSRect(x: rect.minX + 6, y: rect.minY + 3, width: 22, height: 20)
            if speakerRect.contains(pt) {
                onToggleMute()
                needsDisplay = true
                return
            }
            draggingVolumeIndex = idx
            handleVolumeDrag(point: pt, in: rect, onChange: onChange)

        default:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let idx = draggingVolumeIndex,
              idx < entries.count,
              case .volumeBar(_, _, _, let onChange) = entries[idx] else { return }
        let pt = convert(event.locationInWindow, from: nil)
        handleVolumeDrag(point: pt, in: rowRects[idx], onChange: onChange)
    }

    override func mouseUp(with event: NSEvent) {
        if draggingVolumeIndex != nil {
            draggingVolumeIndex = nil
            needsDisplay = true
        }
    }

    private func handleVolumeDrag(point: NSPoint, in rect: NSRect, onChange: (Int) -> Void) {
        let barLeft = rect.minX + 34
        let barWidth: CGFloat = rect.width - 78
        let ratio = max(0.0, min(1.0, (point.x - barLeft) / max(1, barWidth)))
        let pct = Int((ratio * 10.0).rounded()) * 10
        localVolumePercent = pct
        localVolumeMuted = (pct == 0)
        onChange(pct)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        DarkPixelTheme.drawMenuPanel(
            in: bounds,
            pixelRadius: isSubmenu ? 5 : 6,
            shimmerProgress: shimmerProgress,
            showRivets: !isSubmenu,
            splitFromLeftEdge: isSubmenu
        )

        PixelFont.registerIfNeeded()

        // Smooth gliding dark-keycap hover highlight (or guaranteed row-locked white click-flash band!)
        let innerW = fixedWidth - Self.framePad * 2
        if let cIdx = clickedIndex, cIdx < rowRects.count {
            let cReveal = Self.rowRevealState(index: cIdx, elapsed: openElapsed, reduceMotion: reduceMotionActive)
            let cRect = rowRects[cIdx].offsetBy(dx: 0, dy: cReveal.offsetY)
            let flashRect = NSRect(
                x: Self.framePad + 2,
                y: floor(cRect.minY) + 1,
                width: innerW - 4,
                height: Self.rowHeightAction - 2
            )
            drawHoverHighlight(in: flashRect, alpha: max(0.35, cReveal.alpha), flash: true)
        } else if let hoverY = visualHoverY, visualHoverAlpha > 0.02 {
            let hoverRowAlpha: CGFloat
            if let hIdx = hoveredIndex {
                hoverRowAlpha = Self.rowRevealState(index: hIdx, elapsed: openElapsed, reduceMotion: reduceMotionActive).alpha
            } else {
                hoverRowAlpha = 1.0
            }
            let combinedAlpha = visualHoverAlpha * hoverRowAlpha
            if combinedAlpha > 0.02 {
                let glideRect = NSRect(
                    x: Self.framePad + 2,
                    y: floor(hoverY) + 1,
                    width: innerW - 4,
                    height: Self.rowHeightAction - 2
                )
                drawHoverHighlight(in: glideRect, alpha: combinedAlpha, flash: false)
            }
        }

        let cursorBobX: CGFloat = CGFloat(lastCursorBob)
        let emeraldPrimary = NSColor(calibratedRed: 0.36, green: 0.92, blue: 0.58, alpha: 1.0)
        let emeraldHi      = NSColor(calibratedRed: 0.62, green: 0.98, blue: 0.76, alpha: 1.0)
        let emeraldDeepBg  = NSColor(calibratedRed: 0.06, green: 0.22, blue: 0.14, alpha: 1.0)
        let heartPrimary   = NSColor(calibratedRed: 1.00, green: 0.37, blue: 0.50, alpha: 1.0)
        let heartHi        = NSColor(calibratedRed: 1.00, green: 0.68, blue: 0.76, alpha: 1.0)

        for (idx, entry) in entries.enumerated() {
            let reveal = Self.rowRevealState(index: idx, elapsed: openElapsed, reduceMotion: reduceMotionActive)
            guard reveal.alpha > 0.01 else { continue }

            let rect = rowRects[idx].offsetBy(dx: 0, dy: reveal.offsetY)
            let isHovered = (hoveredIndex == idx)
            let isFlash = (clickedIndex != nil && clickedIndex == idx)

            ctx.saveGState()
            ctx.setAlpha(reveal.alpha)

            switch entry {
            case .header(let text, let leftIcon, let rightIcon):
                let (titlePart, versionPart) = Self.splitHeaderText(text)
                var textX = rect.minX + 10
                if let leftIcon {
                    leftIcon.draw(
                        at: CGPoint(x: textX, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: .white,
                        accent: NSColor(calibratedWhite: 0.72, alpha: 1.0)
                    )
                    textX += 12
                }

                var rightReserved: CGFloat = 10
                if let rightIcon {
                    rightIcon.draw(
                        at: CGPoint(x: rect.maxX - 16, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: emeraldPrimary,
                        accent: emeraldHi
                    )
                    rightReserved = 20
                } else if let ver = versionPart {
                    let verFont = PixelFont.ofSize(11)
                    let verAttr = NSAttributedString(string: ver, attributes: [
                        .font: verFont,
                        .foregroundColor: NSColor(calibratedWhite: 0.48, alpha: 1.0)
                    ])
                    let verSz = verAttr.size()
                    verAttr.draw(at: NSPoint(x: floor(rect.maxX - 10 - verSz.width), y: floor(rect.midY - verSz.height / 2.0) - 0.5))
                    rightReserved = ceil(verSz.width) + 16
                }

                let maxTextW = max(20, rect.maxX - textX - rightReserved)
                drawPixelText(
                    titlePart,
                    in: NSRect(x: textX, y: floor(rect.midY - 7), width: maxTextW, height: 15),
                    color: NSColor(calibratedWhite: 0.96, alpha: 1.0)
                )

            case .section(let title, let icon):
                var tx = rect.minX + 9
                if let icon {
                    icon.draw(
                        at: CGPoint(x: tx, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: NSColor(calibratedWhite: 0.54, alpha: 1.0),
                        accent: NSColor(calibratedWhite: 0.36, alpha: 1.0)
                    )
                    tx += 11
                }
                drawPixelText(
                    title,
                    in: NSRect(x: tx, y: floor(rect.midY - 7), width: rect.maxX - tx - 8, height: 14),
                    color: NSColor(calibratedWhite: 0.46, alpha: 1.0)
                )

            case .divider:
                DarkPixelTheme.drawMenuDivider(
                    in: NSRect(x: rect.minX + 6, y: rect.minY, width: rect.width - 12, height: rect.height),
                    withOrnament: !isSubmenu
                )

            case .action(_, let title, let icon, _, let enabled, let checked, let hasSubmenu, _):
                if isHovered && enabled {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.minX + 6 + cursorBobX, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: isFlash ? DarkPixelTheme.keyPrimaryInk : .white
                    )
                }

                let displayIcon: StardewTheme.PixelIcon
                let iconPrimary: NSColor
                let iconAccent: NSColor
                if let checked {
                    displayIcon = checked ? .checkOn : .checkOff
                    if !enabled {
                        iconPrimary = NSColor(calibratedWhite: 0.30, alpha: 1.0)
                        iconAccent  = NSColor(calibratedWhite: 0.14, alpha: 1.0)
                    } else if isFlash {
                        iconPrimary = DarkPixelTheme.keyPrimaryInk
                        iconAccent  = DarkPixelTheme.keyPrimaryFill
                    } else if checked {
                        iconPrimary = isHovered ? emeraldHi : emeraldPrimary
                        iconAccent  = emeraldDeepBg
                    } else {
                        iconPrimary = NSColor(calibratedWhite: 0.32, alpha: 1.0)
                        iconAccent  = NSColor(calibratedWhite: 0.10, alpha: 1.0)
                    }
                } else {
                    displayIcon = icon
                    if !enabled {
                        iconPrimary = NSColor(calibratedWhite: 0.32, alpha: 1.0)
                        iconAccent  = NSColor(calibratedWhite: 0.22, alpha: 1.0)
                    } else if isFlash {
                        iconPrimary = DarkPixelTheme.keyPrimaryInk
                        iconAccent  = DarkPixelTheme.keyPrimaryFill
                    } else if isHovered {
                        iconPrimary = .white
                        iconAccent  = NSColor(calibratedWhite: 0.88, alpha: 1.0)
                    } else {
                        iconPrimary = NSColor(calibratedWhite: 0.82, alpha: 1.0)
                        iconAccent  = NSColor(calibratedWhite: 0.54, alpha: 1.0)
                    }
                }

                // Center all 7×7..11×11 icons cleanly inside a dedicated 11×11 icon column (x = 13..24)
                displayIcon.drawCentered(
                    in: NSRect(x: rect.minX + 13, y: floor(rect.midY - 5.5), width: 11, height: 11),
                    pixelSize: 1.0,
                    primary: iconPrimary,
                    accent: iconAccent
                )

                let textColor: NSColor
                if !enabled {
                    textColor = NSColor(calibratedWhite: 0.34, alpha: 1.0)
                } else if isFlash {
                    textColor = DarkPixelTheme.keyPrimaryInk
                } else if isHovered {
                    textColor = .white
                } else {
                    textColor = NSColor(calibratedWhite: 0.91, alpha: 1.0)
                }

                let textW = rect.width - (hasSubmenu ? 50 : 36)
                drawPixelText(
                    title,
                    in: NSRect(x: rect.minX + 29, y: floor(rect.midY - 7), width: textW, height: 15),
                    color: textColor
                )

                if hasSubmenu {
                    let subArrowCol: NSColor
                    if !enabled {
                        subArrowCol = NSColor(calibratedWhite: 0.28, alpha: 1.0)
                    } else if isFlash {
                        subArrowCol = DarkPixelTheme.keyPrimaryInk
                    } else if isHovered {
                        subArrowCol = .white
                    } else {
                        subArrowCol = NSColor(calibratedWhite: 0.50, alpha: 1.0)
                    }
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.maxX - 13, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: subArrowCol
                    )
                }

            case .breedOption(let breed, let selected, _):
                if isHovered {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.minX + 5 + cursorBobX, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: isFlash ? DarkPixelTheme.keyPrimaryInk : .white
                    )
                }
                ctx.saveGState()
                ctx.setShouldAntialias(false)
                let swRect = CGRect(x: rect.minX + 14, y: floor(rect.midY - 4), width: 8, height: 8)
                let swatchBorder = isFlash
                    ? DarkPixelTheme.keyPrimaryInk
                    : (isHovered ? .white : NSColor(calibratedWhite: 0.30, alpha: 1.0))
                ctx.setFillColor(swatchBorder.cgColor)
                ctx.fill(swRect)
                ctx.setFillColor(breed.swatchNSColor.cgColor)
                ctx.fill(swRect.insetBy(dx: 1, dy: 1))
                ctx.restoreGState()

                let nameCol = isFlash
                    ? DarkPixelTheme.keyPrimaryInk
                    : (isHovered ? .white : NSColor(calibratedWhite: 0.91, alpha: 1.0))
                drawPixelText(
                    breed.displayName,
                    in: NSRect(x: rect.minX + 26, y: floor(rect.midY - 7), width: rect.width - 48, height: 15),
                    color: nameCol
                )
                if selected {
                    StardewTheme.PixelIcon.heart.draw(
                        at: CGPoint(x: rect.maxX - 16, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: heartPrimary,
                        accent: heartHi
                    )
                }

            case .volumeBar:
                let pct = localVolumeMuted ? 0 : localVolumePercent
                let spk: StardewTheme.PixelIcon = pct <= 0 ? .mute : .speaker
                spk.draw(
                    at: CGPoint(x: rect.minX + 15, y: floor(rect.midY - 3.5)),
                    pixelSize: 1.0,
                    primary: pct <= 0
                        ? NSColor(calibratedWhite: 0.38, alpha: 1.0)
                        : NSColor(calibratedWhite: 0.86, alpha: 1.0)
                )

                let blockCount = 10
                let barLeft = rect.minX + 34
                let barRight = rect.maxX - 42
                let totalW = barRight - barLeft
                let gap: CGFloat = 2
                let blockW = floor((totalW - CGFloat(blockCount - 1) * gap) / CGFloat(blockCount))
                let blockH: CGFloat = 9
                let blockY = floor(rect.midY - blockH / 2)
                let filled = Int((Double(pct) / 10.0).rounded())

                ctx.saveGState()
                ctx.setShouldAntialias(false)
                for i in 0..<blockCount {
                    let bx = barLeft + CGFloat(i) * (blockW + gap)
                    let r = CGRect(x: bx, y: blockY, width: blockW, height: blockH)
                    if i < filled {
                        let isActiveCap = (draggingVolumeIndex == idx && i == filled - 1)
                        let rimCol = isActiveCap
                            ? emeraldHi
                            : NSColor(calibratedWhite: 0.32, alpha: 1.0)
                        let bodyCol = isActiveCap
                            ? NSColor.white
                            : NSColor(calibratedWhite: 0.88, alpha: 1.0)
                        ctx.setFillColor(rimCol.cgColor)
                        ctx.fill(r)
                        ctx.setFillColor(bodyCol.cgColor)
                        ctx.fill(r.insetBy(dx: 1, dy: 1))
                        ctx.setFillColor(NSColor.white.cgColor)
                        ctx.fill(CGRect(x: bx + 1, y: blockY + blockH - 2, width: max(1, blockW - 2), height: 1))
                    } else {
                        ctx.setFillColor(NSColor(calibratedWhite: 0.17, alpha: 1.0).cgColor)
                        ctx.fill(r)
                        ctx.setFillColor(NSColor(calibratedWhite: 0.095, alpha: 1.0).cgColor)
                        ctx.fill(r.insetBy(dx: 1, dy: 1))
                    }
                }
                ctx.restoreGState()

                drawPixelText(
                    "\(pct)%",
                    in: NSRect(x: rect.maxX - 38, y: floor(rect.midY - 7), width: 32, height: 15),
                    color: NSColor(calibratedWhite: 0.56, alpha: 1.0),
                    alignment: .right
                )
            }

            ctx.restoreGState()
        }
    }

    private func drawHoverHighlight(in rect: NSRect, alpha: CGFloat = 1.0, flash: Bool = false) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        if flash {
            DarkPixelTheme.drawSteppedBox(
                in: rect,
                pixelRadius: 3,
                fill: DarkPixelTheme.keyPrimaryFill,
                border: .white,
                topHighlight: .white,
                bottomShade: DarkPixelTheme.keyPrimaryLo,
                showRivets: false
            )
        } else {
            DarkPixelTheme.drawSteppedBox(
                in: rect,
                pixelRadius: 3,
                fill: DarkPixelTheme.menuHoverFill,
                border: DarkPixelTheme.menuHoverTopHi,
                topHighlight: NSColor(calibratedWhite: 0.27, alpha: 1.0),
                bottomShade: DarkPixelTheme.menuHoverBotLo,
                showRivets: false
            )
        }
        ctx.restoreGState()
    }

    private func drawPixelText(_ text: String, in rect: NSRect, color: NSColor, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: PixelFont.ofSize(12),
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        NSAttributedString(string: text, attributes: attrs).draw(in: rect)
    }
}

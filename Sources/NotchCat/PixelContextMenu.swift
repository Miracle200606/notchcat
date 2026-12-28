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

/// Non-activating popup `NSPanel` rendering a Stardew Valley warm-wood & parchment
/// pixel dialog menu with strictly pixelated typography (`Fusion Pixel 12px`),
/// stepped borders, golden corner rivets, pixel icons, hover cursor, and a floating side submenu.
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

        let width: CGFloat = 232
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

        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        content.startMicroMotion()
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
            width: 152,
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

        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        content.startMicroMotion()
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
            layer.shadowOpacity = 0.40
            layer.shadowRadius = 8
            layer.shadowOffset = CGSize(width: 0, height: -4)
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
            scaleX: isSubmenu ? 0.84 : 0.46,
            scaleY: isSubmenu ? 0.90 : 0.36,
            tx: offsetX,
            ty: offsetY
        )

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startTransform)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = isSubmenu ? 0.58 : 0.60
        spring.stiffness = isSubmenu ? 600 : 580
        spring.damping = isSubmenu ? 26 : 25
        spring.initialVelocity = isSubmenu ? 1.8 : 2.8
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
            scaleX: isSubmenu ? 0.84 : 0.42,
            scaleY: isSubmenu ? 0.90 : 0.36,
            tx: offsetX,
            ty: offsetY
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

/// Inner view rendering the Stardew wood/parchment pixel dialog box, items, dividers, and pixel volume bar.
private final class PixelMenuContentView: NSView {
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

    // Smooth menu micro-motion (runs ONLY while menu is open -> zero idle cost when closed)
    private var microTimer: Timer?
    private var lastMicroTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var animPhase: Double = 0
    private var visualHoverY: CGFloat?
    private var visualHoverAlpha: CGFloat = 0
    private var lastCursorBob: Int = 0

    private static let framePad: CGFloat = 6
    private static let rowHeightAction: CGFloat = 24
    private static let rowHeightHeader: CGFloat = 24
    private static let rowHeightSection: CGFloat = 17
    private static let rowHeightDivider: CGFloat = 9
    private static let rowHeightVolume: CGFloat = 26

    var preferredSize: NSSize {
        var totalH = Self.framePad * 2 + 4 // extra breathing room for top/bottom rivets
        for e in entries {
            totalH += rowHeight(for: e)
        }
        return NSSize(width: fixedWidth, height: totalH)
    }

    init(entries: [PixelMenuEntry], width: CGFloat, isSubmenu: Bool) {
        self.entries = entries
        self.fixedWidth = width
        self.isSubmenu = isSubmenu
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

    private func stepMicroMotion() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(max(now - lastMicroTime, 0.001), 0.05)
        lastMicroTime = now
        animPhase += dt

        var dirty = false

        // Smooth gliding parchment hover band across rows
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

            // Crisp 1pt integer horizontal RPG cursor bob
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
            clickedIndex = idx
            needsDisplay = true
            onDismiss?()
            handler?()

        case .breedOption(_, _, let handler):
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
        StardewTheme.drawDialogBox(in: bounds, compact: false, showRivets: true)

        // Subtle Stardew corner leaf accents on the main menu header
        if !isSubmenu {
            StardewTheme.PixelIcon.star.draw(
                at: CGPoint(x: bounds.maxX - 18, y: bounds.maxY - 17),
                pixelSize: 1.0,
                primary: StardewTheme.woodLight,
                accent: StardewTheme.rivetMid
            )
        }

        PixelFont.registerIfNeeded()

        // Smooth gliding hover highlight band behind all menu rows (zero-AA pixel borders)
        if let hoverY = visualHoverY, visualHoverAlpha > 0.02 {
            let innerW = fixedWidth - Self.framePad * 2
            let glideRect = NSRect(
                x: Self.framePad + 2,
                y: floor(hoverY) + 1,
                width: innerW - 4,
                height: Self.rowHeightAction - 2
            )
            let isFlash = (clickedIndex != nil && clickedIndex == hoveredIndex)
            drawHoverHighlight(in: glideRect, alpha: visualHoverAlpha, flash: isFlash)
        }

        let cursorBobX: CGFloat = CGFloat(lastCursorBob)

        for (idx, entry) in entries.enumerated() {
            let rect = rowRects[idx]
            let isHovered = (hoveredIndex == idx)

            switch entry {
            case .header(let text, let leftIcon, let rightIcon):
                var textX = rect.minX + 8
                if let leftIcon {
                    leftIcon.draw(
                        at: CGPoint(x: rect.minX + 8, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: StardewTheme.heartRed,
                        accent: StardewTheme.heartHi
                    )
                    textX += 11
                }
                let maxTextW = rect.maxX - textX - (rightIcon != nil ? 18 : 8)
                drawPixelText(
                    text,
                    in: NSRect(x: textX, y: floor(rect.midY - 7), width: maxTextW, height: 15),
                    color: StardewTheme.ink
                )
                if let rightIcon {
                    rightIcon.draw(
                        at: CGPoint(x: rect.maxX - 16, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: StardewTheme.greenLeaf,
                        accent: StardewTheme.greenLeafHi
                    )
                }

            case .section(let title, let icon):
                var tx = rect.minX + 8
                if let icon {
                    icon.draw(
                        at: CGPoint(x: tx, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: StardewTheme.woodMid,
                        accent: StardewTheme.rivetMid
                    )
                    tx += 11
                }
                drawPixelText(
                    title,
                    in: NSRect(x: tx, y: floor(rect.midY - 7), width: rect.maxX - tx - 8, height: 14),
                    color: StardewTheme.textMuted
                )

            case .divider:
                StardewTheme.drawPixelDivider(
                    in: NSRect(x: rect.minX + 6, y: rect.minY, width: rect.width - 12, height: rect.height),
                    withOrnament: !isSubmenu
                )

            case .action(_, let title, let icon, let iconAccent, let enabled, let checked, let hasSubmenu, _):
                // Hover cursor arrow (classic Stardew RPG selector with gentle 1pt pixel bob!)
                if isHovered && enabled {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.minX + 6 + cursorBobX, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: StardewTheme.ink
                    )
                }

                let iconColor = enabled ? StardewTheme.ink : StardewTheme.textDisabled
                let displayIcon: StardewTheme.PixelIcon
                if let checked {
                    displayIcon = checked ? .checkOn : .checkOff
                } else {
                    displayIcon = icon
                }
                displayIcon.draw(
                    at: CGPoint(x: rect.minX + 15, y: floor(rect.midY - 3.5)),
                    pixelSize: 1.0,
                    primary: iconColor,
                    accent: checked == true ? StardewTheme.greenLeafHi : (enabled ? iconAccent : StardewTheme.parchmentDim)
                )

                let textW = rect.width - (hasSubmenu ? 48 : 34)
                drawPixelText(
                    title,
                    in: NSRect(x: rect.minX + 27, y: floor(rect.midY - 7), width: textW, height: 15),
                    color: enabled ? StardewTheme.textPrimary : StardewTheme.textDisabled
                )

                if hasSubmenu {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.maxX - 13, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: enabled ? StardewTheme.woodDark : StardewTheme.textDisabled
                    )
                }

            case .breedOption(let breed, let selected, _):
                if isHovered {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.minX + 5 + cursorBobX, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: StardewTheme.ink
                    )
                }
                // Crisp pixel fur swatch square with espresso outline
                if let ctx = NSGraphicsContext.current?.cgContext {
                    ctx.saveGState()
                    ctx.setShouldAntialias(false)
                    let swRect = CGRect(x: rect.minX + 14, y: floor(rect.midY - 4), width: 8, height: 8)
                    ctx.setFillColor(StardewTheme.ink.cgColor)
                    ctx.fill(swRect)
                    ctx.setFillColor(breed.swatchNSColor.cgColor)
                    ctx.fill(swRect.insetBy(dx: 1, dy: 1))
                    ctx.restoreGState()
                }
                drawPixelText(
                    breed.displayName,
                    in: NSRect(x: rect.minX + 26, y: floor(rect.midY - 7), width: rect.width - 48, height: 15),
                    color: StardewTheme.textPrimary
                )
                if selected {
                    StardewTheme.PixelIcon.heart.draw(
                        at: CGPoint(x: rect.maxX - 16, y: floor(rect.midY - 3.5)),
                        pixelSize: 1.0,
                        primary: StardewTheme.heartRed,
                        accent: StardewTheme.heartHi
                    )
                }

            case .volumeBar:
                let pct = localVolumeMuted ? 0 : localVolumePercent
                let spk: StardewTheme.PixelIcon = pct <= 0 ? .mute : .speaker
                spk.draw(
                    at: CGPoint(x: rect.minX + 15, y: floor(rect.midY - 3.5)),
                    pixelSize: 1.0,
                    primary: pct <= 0 ? StardewTheme.textMuted : StardewTheme.ink
                )

                // 10 chunky Stardew pixel blocks!
                let blockCount = 10
                let barLeft = rect.minX + 34
                let barRight = rect.maxX - 42
                let totalW = barRight - barLeft
                let gap: CGFloat = 2
                let blockW = floor((totalW - CGFloat(blockCount - 1) * gap) / CGFloat(blockCount))
                let blockH: CGFloat = 10
                let blockY = floor(rect.midY - blockH / 2)
                let filled = Int((Double(pct) / 10.0).rounded())

                if let ctx = NSGraphicsContext.current?.cgContext {
                    ctx.saveGState()
                    ctx.setShouldAntialias(false)
                    for i in 0..<blockCount {
                        let bx = barLeft + CGFloat(i) * (blockW + gap)
                        let r = CGRect(x: bx, y: blockY, width: blockW, height: blockH)
                        ctx.setFillColor(StardewTheme.ink.cgColor)
                        ctx.fill(r)
                        if i < filled {
                            let isActiveCap = (draggingVolumeIndex == idx && i == filled - 1)
                            ctx.setFillColor((isActiveCap ? StardewTheme.goldHi : StardewTheme.goldFill).cgColor)
                            ctx.fill(r.insetBy(dx: 1, dy: 1))
                            ctx.setFillColor((isActiveCap ? StardewTheme.rivetHi : StardewTheme.goldHi).cgColor)
                            ctx.fill(CGRect(x: bx + 1, y: blockY + blockH - 2, width: blockW - 2, height: 1))
                        } else {
                            ctx.setFillColor(StardewTheme.parchmentLo.cgColor)
                            ctx.fill(r.insetBy(dx: 1, dy: 1))
                        }
                    }
                    ctx.restoreGState()
                }

                drawPixelText(
                    "\(pct)%",
                    in: NSRect(x: rect.maxX - 38, y: floor(rect.midY - 7), width: 32, height: 15),
                    color: StardewTheme.textMuted,
                    alignment: .right
                )
            }
        }
    }

    private func drawHoverHighlight(in rect: NSRect, alpha: CGFloat = 1.0, flash: Bool = false) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setAlpha(alpha)
        let fill = flash ? StardewTheme.goldHi : StardewTheme.parchmentHov
        let border = flash ? StardewTheme.goldLo : StardewTheme.woodLight
        ctx.setFillColor(fill.cgColor)
        ctx.fill(rect)
        ctx.setFillColor(border.cgColor)
        ctx.fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1))
        ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1))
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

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
        content.configureUnfold(pivotX: pivot.x, openedLeft: false)

        self.mainView = content
        self.mainPanel = panel
        self.anchorPoint = screenPoint
        self.isOpen = true

        content.startMicroMotion()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        animateIn(content: content)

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
        content.configureUnfold(pivotX: updatedPivot.x, openedLeft: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let containerLayer = panel.contentView?.layer {
            containerLayer.frame = NSRect(origin: .zero, size: newPanelFrame.size)
        }
        content.frame = NSRect(x: Self.panelPad, y: Self.panelPad, width: newSize.width, height: newSize.height)
        content.invalidateShadowCache()
        panel.setFrame(newPanelFrame, display: true)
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
        mainPanel = nil
        mainView = nil
        isOpen = false

        if let closingPanel, let closingView {
            closingPanel.ignoresMouseEvents = true
            if animated {
                animateOut(panel: closingPanel, content: closingView)
            } else {
                closingView.stopMicroMotion()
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
        content.configureUnfold(pivotX: pivot.x, openedLeft: openedLeft)

        content.startMicroMotion()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        animateIn(content: content)
    }

    private func hideSubmenu(animated: Bool = true) {
        submenuHideWork?.cancel()
        submenuHideWork = nil
        guard let closingPanel = subPanel, let closingView = subView else {
            subPanel = nil
            subView = nil
            return
        }
        subPanel = nil
        subView = nil
        closingPanel.ignoresMouseEvents = true
        if animated {
            animateOut(panel: closingPanel, content: closingView)
        } else {
            closingView.stopMicroMotion()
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

    private func animateIn(content: PixelMenuContentView) {
        guard let layer = content.layer else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1.0
        layer.transform = CATransform3DIdentity
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 0.08
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "popOpacity")
        }
        CATransaction.commit()
    }

    private func animateOut(panel: MenuPanel, content: PixelMenuContentView) {
        guard let layer = content.layer else {
            content.stopMicroMotion()
            panel.orderOut(nil)
            return
        }
        closingPanels.append(panel)

        var cleanedUp = false
        let finish: () -> Void = { [weak self, weak panel, weak content] in
            guard !cleanedUp else { return }
            cleanedUp = true
            content?.stopMicroMotion()
            guard let panel else { return }
            panel.orderOut(nil)
            self?.closingPanels.removeAll { $0 === panel }
        }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            content.stopMicroMotion()
            let duration: CFTimeInterval = 0.07
            let currentOpacity = layer.presentation()?.opacity ?? layer.opacity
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
            CATransaction.setDisableActions(true)
            layer.opacity = 0.0
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.06, execute: finish)
            return
        }

        // 120Hz two-stage stepped pixel fold-up -> horizontal beam collapse -> 4x4 white pixel spark!
        content.beginPixelFoldClose(holdFlash: content.hasClickedItem) {
            DispatchQueue.main.async(execute: finish)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: finish)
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

/// Inner view rendering the Dark-Pixel stepped carbon menu box with a 120Hz zero-blur two-stage
/// stepped-pixel box unfold, bright bottom scanline reveal, crowning border shimmer, and reverse fold-to-spark close.
final class PixelMenuContentView: NSView {
    struct UnfoldFrameState: Equatable {
        let boxRect: NSRect
        let scanlineAlpha: CGFloat
        let ignitionCoreAlpha: CGFloat
        let sparkRect: NSRect?
        let isSettled: Bool
    }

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

    // Adaptive 120Hz (during pixel unfold/fold) -> 60Hz (settled hover micro-motion) timeline
    private var microTimer: Timer?
    private var timerHighRate = false
    private var lastMicroTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var animPhase: Double = 0
    private var openElapsed: TimeInterval = 0
    private var reduceMotionActive = false
    private var unfoldPivotX: CGFloat = 118
    private var submenuOpenedLeft = false
    private var lastShadowRect: NSRect = .null

    // Reverse pixel fold-close state
    private var isClosing = false
    private var closeElapsed: TimeInterval = 0
    private var closeHoldRemaining: TimeInterval = 0
    private var closeStartRect: NSRect = .zero
    private var closeCompletion: (() -> Void)?

    private var visualHoverY: CGFloat?
    private var visualHoverAlpha: CGFloat = 0
    private var lastCursorBob: Int = 0

    private static let framePad: CGFloat = 6
    private static let rowHeightAction: CGFloat = 24
    private static let rowHeightHeader: CGFloat = 24
    private static let rowHeightSection: CGFloat = 17
    private static let rowHeightDivider: CGFloat = 9
    private static let rowHeightVolume: CGFloat = 26

    var hasClickedItem: Bool {
        clickedIndex != nil
    }

    private var openUnfoldDuration: TimeInterval {
        isSubmenu ? 0.19 : 0.25
    }

    private var postUnfoldShimmerDuration: TimeInterval {
        isSubmenu ? 0.18 : 0.22
    }

    var shimmerProgress: CGFloat? {
        guard !reduceMotionActive, !isClosing else { return nil }
        let postStart = openUnfoldDuration * 0.85
        let totalEnd = postStart + postUnfoldShimmerDuration
        guard openElapsed >= postStart, openElapsed < totalEnd else { return nil }
        return CGFloat(max(0.0, min(1.0, (openElapsed - postStart) / postUnfoldShimmerDuration)))
    }

    var currentUnfoldState: UnfoldFrameState {
        if isClosing {
            if closeHoldRemaining > 0 {
                return UnfoldFrameState(
                    boxRect: closeStartRect,
                    scanlineAlpha: 0,
                    ignitionCoreAlpha: 0,
                    sparkRect: nil,
                    isSettled: false
                )
            }
            return Self.computeCloseFrame(
                startRect: closeStartRect,
                pivotX: unfoldPivotX,
                isSubmenu: isSubmenu,
                openedLeft: submenuOpenedLeft,
                elapsed: closeElapsed,
                reduceMotion: reduceMotionActive
            ).state
        }
        return Self.computeOpenFrame(
            size: preferredSize,
            pivotX: unfoldPivotX,
            isSubmenu: isSubmenu,
            openedLeft: submenuOpenedLeft,
            elapsed: openElapsed,
            reduceMotion: reduceMotionActive
        )
    }

    static func computeOpenFrame(
        size: NSSize,
        pivotX: CGFloat,
        isSubmenu: Bool,
        openedLeft: Bool,
        elapsed: TimeInterval,
        reduceMotion: Bool
    ) -> UnfoldFrameState {
        let fullRect = NSRect(origin: .zero, size: size)
        let totalDur: TimeInterval = isSubmenu ? 0.19 : 0.25
        if reduceMotion || elapsed >= totalDur || size.width < 20 || size.height < 14 {
            return UnfoldFrameState(boxRect: fullRect, scanlineAlpha: 0, ignitionCoreAlpha: 0, sparkRect: nil, isSettled: true)
        }

        if isSubmenu {
            let u1 = min(1.0, max(0.0, elapsed / 0.065))
            let e1 = CGFloat(1.0 - pow(1.0 - u1, 2.2))
            let minW = min(size.width, 24.0)
            let rawW = minW + (size.width - minW) * e1
            let curW = u1 >= 0.98 ? size.width : min(size.width, max(minW, floor(rawW / 4.0) * 4.0))
            let boxLeft: CGFloat = openedLeft ? (size.width - curW) : 0.0

            let minH = min(size.height, 22.0)
            let u2 = min(1.0, max(0.0, (elapsed - 0.045) / 0.145))
            let e2 = CGFloat(1.0 - pow(1.0 - u2, 2.4))
            let rawH = minH + (size.height - minH) * e2
            let curH = u2 >= 0.985 ? size.height : min(size.height, max(minH, floor(rawH / 4.0) * 4.0))

            let rect = NSRect(x: boxLeft, y: size.height - curH, width: curW, height: curH)
            let core: CGFloat = u2 < 0.20 ? CGFloat(1.0 - u2 / 0.20) : 0.0
            let scan: CGFloat = u2 <= 0.01 ? 0.0 : (u2 > 0.80 ? CGFloat(max(0.0, 1.0 - (u2 - 0.80) / 0.20)) : 1.0)
            return UnfoldFrameState(boxRect: rect, scanlineAlpha: scan, ignitionCoreAlpha: core, sparkRect: nil, isSettled: false)
        }

        // Main menu Stage 1 (0...0.075s): horizontal pixel bar snap around right-click pivotX
        let ax = max(16.0, min(size.width - 16.0, floor(pivotX)))
        let startW = min(size.width, 28.0)
        let startLeft = max(0.0, min(size.width - startW, ax - startW * 0.5))
        let startRight = startLeft + startW

        let u1 = min(1.0, max(0.0, elapsed / 0.075))
        let e1 = CGFloat(1.0 - pow(1.0 - u1, 2.4))
        let boxLeft: CGFloat = u1 >= 0.98 ? 0.0 : floor((startLeft * (1.0 - e1)) / 2.0) * 2.0
        let boxRight: CGFloat = u1 >= 0.98 ? size.width : ceil((startRight + (size.width - startRight) * e1) / 2.0) * 2.0
        let curW = max(startW, min(size.width, boxRight - boxLeft))

        // Main menu Stage 2 (0.060...0.250s): 4pt-quantized vertical stepped pixel roll-down + scanline
        let minH = min(size.height, 14.0)
        let u2 = min(1.0, max(0.0, (elapsed - 0.060) / 0.190))
        let e2 = CGFloat(1.0 - pow(1.0 - u2, 2.5))
        let rawH = minH + (size.height - minH) * e2
        let curH = u2 >= 0.985 ? size.height : min(size.height, max(minH, floor(rawH / 4.0) * 4.0))

        let rect = NSRect(x: boxLeft, y: size.height - curH, width: curW, height: curH)
        let core: CGFloat = u2 < 0.18 ? CGFloat(1.0 - u2 / 0.18) : 0.0
        let scan: CGFloat = u2 <= 0.01 ? 0.0 : (u2 > 0.80 ? CGFloat(max(0.0, 1.0 - (u2 - 0.80) / 0.20)) : 1.0)
        return UnfoldFrameState(boxRect: rect, scanlineAlpha: scan, ignitionCoreAlpha: core, sparkRect: nil, isSettled: false)
    }

    static func computeCloseFrame(
        startRect: NSRect,
        pivotX: CGFloat,
        isSubmenu: Bool,
        openedLeft: Bool,
        elapsed: TimeInterval,
        reduceMotion: Bool
    ) -> (state: UnfoldFrameState, finished: Bool) {
        if reduceMotion || startRect.width < 12 || startRect.height < 10 {
            return (UnfoldFrameState(boxRect: startRect, scanlineAlpha: 0, ignitionCoreAlpha: 0, sparkRect: nil, isSettled: true), elapsed >= 0.07)
        }

        let foldUpEnd: TimeInterval = isSubmenu ? 0.070 : 0.095
        let horizEnd: TimeInterval = isSubmenu ? 0.110 : 0.140
        let sparkEnd: TimeInterval = isSubmenu ? 0.124 : 0.158

        if elapsed >= sparkEnd {
            return (UnfoldFrameState(boxRect: .zero, scanlineAlpha: 0, ignitionCoreAlpha: 0, sparkRect: nil, isSettled: false), true)
        }

        let topY = startRect.maxY
        let ax: CGFloat = isSubmenu
            ? (openedLeft ? startRect.maxX - 6.0 : startRect.minX + 6.0)
            : max(startRect.minX + 12.0, min(startRect.maxX - 12.0, floor(pivotX)))

        if elapsed >= horizEnd {
            let spark = NSRect(x: floor(ax - 2.0), y: floor(topY - 8.0), width: 4.0, height: 4.0)
            return (UnfoldFrameState(boxRect: .zero, scanlineAlpha: 0, ignitionCoreAlpha: 0, sparkRect: spark, isSettled: false), false)
        }

        let minBarH = min(startRect.height, 12.0)
        if elapsed < foldUpEnd {
            let u = max(0.0, min(1.0, elapsed / foldUpEnd))
            let e = CGFloat(pow(u, 1.35))
            let rawH = startRect.height - (startRect.height - minBarH) * e
            let curH = min(startRect.height, max(minBarH, ceil(rawH / 6.0) * 6.0))
            let rect = NSRect(x: startRect.minX, y: topY - curH, width: startRect.width, height: curH)
            let core: CGFloat = u > 0.72 ? CGFloat((u - 0.72) / 0.28) : 0.0
            return (UnfoldFrameState(boxRect: rect, scanlineAlpha: 1.0, ignitionCoreAlpha: core, sparkRect: nil, isSettled: false), false)
        }

        let u = max(0.0, min(1.0, (elapsed - foldUpEnd) / (horizEnd - foldUpEnd)))
        let e = CGFloat(1.0 - pow(1.0 - u, 2.0))
        let endLeft = max(startRect.minX, min(startRect.maxX - 14.0, ax - 7.0))
        let endRight = min(startRect.maxX, endLeft + 14.0)
        let curLeft = floor((startRect.minX + (endLeft - startRect.minX) * e) / 2.0) * 2.0
        let curRight = ceil((startRect.maxX - (startRect.maxX - endRight) * e) / 2.0) * 2.0
        let rect = NSRect(x: curLeft, y: topY - minBarH, width: max(12.0, curRight - curLeft), height: minBarH)
        return (UnfoldFrameState(boxRect: rect, scanlineAlpha: 0, ignitionCoreAlpha: 1.0, sparkRect: nil, isSettled: false), false)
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
        self.unfoldPivotX = width * 0.5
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

    func configureUnfold(pivotX: CGFloat, openedLeft: Bool) {
        self.unfoldPivotX = pivotX
        self.submenuOpenedLeft = openedLeft
        needsDisplay = true
    }

    func beginPixelFoldClose(holdFlash: Bool, completion: @escaping () -> Void) {
        let liveRect = currentUnfoldState.boxRect
        closeStartRect = (liveRect.width >= 12 && liveRect.height >= 10)
            ? liveRect
            : NSRect(origin: .zero, size: preferredSize)
        closeElapsed = 0
        closeHoldRemaining = holdFlash ? 0.045 : 0.0
        isClosing = true
        closeCompletion = completion
        ensureTimerRate(high: true)
        needsDisplay = true
    }

    func startMicroMotion() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !reduceMotionActive {
            reduceMotionActive = true
            openElapsed = 10.0
            needsDisplay = true
        }
        let needsHigh = !reduceMotionActive && (isClosing || !currentUnfoldState.isSettled)
        ensureTimerRate(high: needsHigh)
    }

    private func ensureTimerRate(high: Bool) {
        if microTimer != nil && timerHighRate == high { return }
        microTimer?.invalidate()
        timerHighRate = high
        lastMicroTime = ProcessInfo.processInfo.systemUptime
        let interval: TimeInterval = high ? (1.0 / 120.0) : (1.0 / 60.0)
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.stepMicroMotion()
        }
        t.tolerance = high ? 0.0005 : 0.002
        RunLoop.main.add(t, forMode: .common)
        microTimer = t
    }

    func stopMicroMotion() {
        microTimer?.invalidate()
        microTimer = nil
        closeCompletion = nil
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

        if isClosing {
            if closeHoldRemaining > 0 {
                closeHoldRemaining = max(0, closeHoldRemaining - dt)
                dirty = true
            } else {
                closeElapsed += dt
                let outcome = Self.computeCloseFrame(
                    startRect: closeStartRect,
                    pivotX: unfoldPivotX,
                    isSubmenu: isSubmenu,
                    openedLeft: submenuOpenedLeft,
                    elapsed: closeElapsed,
                    reduceMotion: reduceMotionActive
                )
                dirty = true
                if outcome.finished {
                    let cb = closeCompletion
                    closeCompletion = nil
                    stopMicroMotion()
                    cb?()
                    return
                }
            }
        } else {
            let summonEnd = openUnfoldDuration + postUnfoldShimmerDuration + 0.05
            if !reduceMotionActive && openElapsed < summonEnd {
                openElapsed += dt
                dirty = true
                if microTimer != nil && timerHighRate && currentUnfoldState.isSettled {
                    ensureTimerRate(high: false)
                }
            }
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

    func invalidateShadowCache() {
        lastShadowRect = .null
    }

    private func syncShadowPath(to boxRect: NSRect) {
        guard let layer = self.layer else { return }
        guard lastShadowRect != boxRect else { return }
        lastShadowRect = boxRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if boxRect.width >= 10 && boxRect.height >= 10 {
            layer.shadowOpacity = 0.62
            layer.shadowPath = CGPath(rect: boxRect, transform: nil)
        } else {
            layer.shadowOpacity = 0.0
            layer.shadowPath = nil
        }
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let frameState = currentUnfoldState
        let boxRect = frameState.boxRect
        syncShadowPath(to: boxRect)

        // Final 4x4 pixel closing spark right before window orders out
        if let spark = frameState.sparkRect, boxRect.width < 10 {
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            ctx.setFillColor(NSColor(calibratedRed: 0.78, green: 0.86, blue: 0.96, alpha: 0.55).cgColor)
            ctx.fill(CGRect(x: spark.minX - 2, y: spark.minY + 1, width: 8, height: 2))
            ctx.fill(CGRect(x: spark.minX + 1, y: spark.minY - 2, width: 2, height: 8))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(spark)
            ctx.restoreGState()
            return
        }

        guard boxRect.width >= 10, boxRect.height >= 10 else { return }

        let targetRadius = isSubmenu ? 5 : 6
        let dynamicRadius = min(targetRadius, max(1, Int(boxRect.height) / 3 - 1))
        let showRivets = !isSubmenu && boxRect.height >= 38 && boxRect.width >= fixedWidth - 4

        DarkPixelTheme.drawMenuPanel(
            in: boxRect,
            pixelRadius: dynamicRadius,
            shimmerProgress: shimmerProgress,
            showRivets: showRivets,
            splitFromLeftEdge: isSubmenu
        )

        // Stage-1 horizontal ignition / Stage-2 fold-close bright pixel core bar
        if frameState.ignitionCoreAlpha > 0.02 {
            let insetX = min(boxRect.width * 0.25, 6.0)
            let coreW = max(4.0, boxRect.width - insetX * 2.0)
            let coreY = floor(boxRect.midY - 1.0)
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            ctx.setFillColor(NSColor(calibratedRed: 0.76, green: 0.86, blue: 0.96, alpha: 0.45 * frameState.ignitionCoreAlpha).cgColor)
            ctx.fill(CGRect(x: boxRect.minX + insetX, y: coreY - 1, width: coreW, height: 4))
            ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.92 * frameState.ignitionCoreAlpha).cgColor)
            ctx.fill(CGRect(x: boxRect.minX + insetX, y: coreY, width: coreW, height: 2))
            ctx.restoreGState()
        }

        PixelFont.registerIfNeeded()

        // Clip interior rows strictly inside the currently unfolded stepped pixel box (1:1 zero-scale sharpness!)
        let clipRect = boxRect.insetBy(dx: 2.0, dy: 3.0)
        if clipRect.width > 8 && clipRect.height > 6 {
            ctx.saveGState()
            ctx.clip(to: clipRect)

            let innerW = fixedWidth - Self.framePad * 2
            if let cIdx = clickedIndex, cIdx < rowRects.count {
                let cRect = rowRects[cIdx]
                let flashRect = NSRect(
                    x: Self.framePad + 2,
                    y: floor(cRect.minY) + 1,
                    width: innerW - 4,
                    height: Self.rowHeightAction - 2
                )
                drawHoverHighlight(in: flashRect, alpha: 1.0, flash: true)
            } else if let hoverY = visualHoverY, visualHoverAlpha > 0.02 {
                let glideRect = NSRect(
                    x: Self.framePad + 2,
                    y: floor(hoverY) + 1,
                    width: innerW - 4,
                    height: Self.rowHeightAction - 2
                )
                drawHoverHighlight(in: glideRect, alpha: visualHoverAlpha, flash: false)
            }

            let cursorBobX: CGFloat = CGFloat(lastCursorBob)
            let emeraldPrimary = NSColor(calibratedRed: 0.36, green: 0.92, blue: 0.58, alpha: 1.0)
            let emeraldHi      = NSColor(calibratedRed: 0.62, green: 0.98, blue: 0.76, alpha: 1.0)
            let emeraldDeepBg  = NSColor(calibratedRed: 0.06, green: 0.22, blue: 0.14, alpha: 1.0)
            let heartPrimary   = NSColor(calibratedRed: 1.00, green: 0.37, blue: 0.50, alpha: 1.0)
            let heartHi        = NSColor(calibratedRed: 1.00, green: 0.68, blue: 0.76, alpha: 1.0)

            for (idx, entry) in entries.enumerated() {
                let rect = rowRects[idx]
                guard rect.intersects(clipRect) else { continue }

                let isHovered = (hoveredIndex == idx)
                let isFlash = (clickedIndex != nil && clickedIndex == idx)

                // Phosphor wake sheen on the row currently emerging just above the advancing pixel scanline
                if !frameState.isSettled && !isClosing && frameState.scanlineAlpha > 0.05 {
                    let distAboveScan = rect.midY - boxRect.minY
                    if distAboveScan >= 0 && distAboveScan < 20.0 {
                        let wake = (1.0 - distAboveScan / 20.0) * 0.16 * frameState.scanlineAlpha
                        ctx.saveGState()
                        ctx.setShouldAntialias(false)
                        ctx.setFillColor(NSColor(calibratedRed: 0.85, green: 0.92, blue: 1.0, alpha: wake).cgColor)
                        ctx.fill(CGRect(x: rect.minX + 2, y: rect.minY, width: rect.width - 4, height: rect.height))
                        ctx.restoreGState()
                    }
                }

                ctx.saveGState()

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

            ctx.restoreGState()
        }

        // Crisp 2pt bright-white + cool-silver pixel scanline riding the advancing/folding bottom border!
        if frameState.scanlineAlpha > 0.02 && boxRect.height >= 16 {
            let insetX = CGFloat(max(4, dynamicRadius))
            let scanW = max(6.0, boxRect.width - insetX * 2.0)
            let scanX = boxRect.minX + insetX
            let scanY = boxRect.minY + 2.0
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.94 * frameState.scanlineAlpha).cgColor)
            ctx.fill(CGRect(x: scanX, y: scanY, width: scanW, height: 1.0))
            ctx.setFillColor(NSColor(calibratedRed: 0.68, green: 0.80, blue: 0.94, alpha: 0.52 * frameState.scanlineAlpha).cgColor)
            ctx.fill(CGRect(x: scanX, y: scanY + 1.0, width: scanW, height: 1.0))
            ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.16 * frameState.scanlineAlpha).cgColor)
            ctx.fill(CGRect(x: scanX, y: scanY + 2.0, width: scanW, height: 2.0))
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

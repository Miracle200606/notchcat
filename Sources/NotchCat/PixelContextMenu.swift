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

    private var mainPanel: MenuPanel?
    private var subPanel: MenuPanel?
    private var mainView: PixelMenuContentView?
    private var subView: PixelMenuContentView?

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
        content.onDismiss = { [weak self] in self?.dismiss(animated: false) }
        content.onHoverSubmenuTrigger = { [weak self] rectInView in
            self?.showSubmenuIfNeeded(triggerRect: rectInView)
        }
        content.onHoverNonSubmenu = { [weak self] in
            self?.hideSubmenu()
        }

        let size = content.preferredSize
        let origin = clampedOrigin(preferredTopLeft: screenPoint, size: size)
        let panel = makePanel(frame: NSRect(origin: origin, size: size), content: content)

        self.mainView = content
        self.mainPanel = panel
        self.anchorPoint = screenPoint
        self.isOpen = true

        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }

        installMonitors()
    }

    func updateEntries(_ entries: [PixelMenuEntry]) {
        guard isOpen, let panel = mainPanel, let content = mainView else { return }
        content.updateEntries(entries)
        let newSize = content.preferredSize
        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let origin = clampedOrigin(preferredTopLeft: topLeft, size: newSize)
        panel.setFrame(NSRect(origin: origin, size: newSize), display: true)
    }

    func dismiss(animated: Bool = false) {
        guard isOpen || mainPanel != nil else { return }
        removeMonitors()
        hideSubmenu()

        let closingPanel = mainPanel
        mainPanel = nil
        mainView = nil
        isOpen = false

        closingPanel?.orderOut(nil)
        onDidClose?()
    }

    private func showSubmenuIfNeeded(triggerRect: NSRect) {
        guard let mainPanel, let provider = submenuEntriesProvider else { return }
        submenuTriggerFrame = triggerRect
        if subPanel != nil { return }

        let entries = provider()
        let content = PixelMenuContentView(
            entries: entries,
            width: 152,
            isSubmenu: true
        )
        content.onDismiss = { [weak self] in self?.dismiss(animated: false) }

        let size = content.preferredSize
        let triggerScreenY = mainPanel.frame.minY + triggerRect.maxY + 6
        var subX = mainPanel.frame.maxX - 4
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mainPanel.frame.origin) }) ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            if subX + size.width > vf.maxX - 6 {
                subX = mainPanel.frame.minX - size.width + 4
            }
            subX = max(vf.minX + 6, min(subX, vf.maxX - size.width - 6))
        }
        let origin = clampedOrigin(preferredTopLeft: NSPoint(x: subX, y: triggerScreenY), size: size)
        let panel = makePanel(frame: NSRect(origin: origin, size: size), content: content)

        subView = content
        subPanel = panel
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.08
            panel.animator().alphaValue = 1.0
        }
    }

    private func hideSubmenu() {
        subPanel?.orderOut(nil)
        subPanel = nil
        subView = nil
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
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 6)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = content
        return panel
    }

    private func clampedOrigin(preferredTopLeft: NSPoint, size: NSSize) -> NSPoint {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(preferredTopLeft) }) ?? NSScreen.main
        var x = floor(preferredTopLeft.x)
        var y = floor(preferredTopLeft.y - size.height)
        if let vf = screen?.visibleFrame {
            if x + size.width > vf.maxX - 8 {
                x = floor(vf.maxX - size.width - 8)
            }
            if x < vf.minX + 8 { x = floor(vf.minX + 8) }
            if y < vf.minY + 8 { y = floor(vf.minY + 8) }
            if y + size.height > vf.maxY - 4 {
                y = floor(vf.maxY - size.height - 4)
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
            let inMain = self.mainPanel?.frame.contains(pt) ?? false
            let inSub = self.subPanel?.frame.contains(pt) ?? false
            if !inMain && !inSub {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isOpen, self.openGeneration == gen else { return }
                    self.dismiss(animated: false)
                }
            }
        }
        // Global monitors only observe other apps; catch clicks on NotchCat's own card/wing locally.
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isOpen else { return event }
            let isMenuWindow = (event.window != nil && (event.window === self.mainPanel || event.window === self.subPanel))
            if !isMenuWindow {
                self.dismiss(animated: false)
                return nil
            }
            return event
        }
        escapeKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, self.openGeneration == gen, event.keyCode == 53 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOpen, self.openGeneration == gen else { return }
                self.dismiss(animated: false)
            }
        }
        localEscapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen, event.keyCode == 53 else { return event }
            self.dismiss(animated: false)
            return nil
        }
        // Global mouseMoved so hover highlights always stay crisp even when NotchCat is non-active.
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.updateHoverAtScreenPoint(NSEvent.mouseLocation)
        }
    }

    private func updateHoverAtScreenPoint(_ pt: NSPoint) {
        if let subPanel, let subView {
            if subPanel.frame.contains(pt) {
                let local = NSPoint(x: pt.x - subPanel.frame.minX, y: pt.y - subPanel.frame.minY)
                subView.updateHover(localPoint: local)
                mainView?.keepSubmenuRowHighlighted()
                return
            } else {
                subView.updateHover(localPoint: NSPoint(x: -100, y: -100))
            }
        }
        if let mainPanel, let mainView {
            if mainPanel.frame.contains(pt) {
                let local = NSPoint(x: pt.x - mainPanel.frame.minX, y: pt.y - mainPanel.frame.minY)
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
    private var draggingVolumeIndex: Int?
    private var localVolumePercent: Int = 70
    private var localVolumeMuted: Bool = false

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
            onDismiss?()
            handler?()

        case .breedOption(_, _, let handler):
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
        draggingVolumeIndex = nil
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
                if isHovered && enabled {
                    drawHoverHighlight(in: rect.insetBy(dx: 2, dy: 1))
                }

                // Hover cursor arrow (classic Stardew RPG selector!)
                if isHovered && enabled {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.minX + 6, y: floor(rect.midY - 3.5)),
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
                    drawHoverHighlight(in: rect.insetBy(dx: 2, dy: 1))
                }
                if isHovered {
                    StardewTheme.PixelIcon.arrowRight.draw(
                        at: CGPoint(x: rect.minX + 5, y: floor(rect.midY - 3.5)),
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
                            ctx.setFillColor(StardewTheme.goldFill.cgColor)
                            ctx.fill(r.insetBy(dx: 1, dy: 1))
                            ctx.setFillColor(StardewTheme.goldHi.cgColor)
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

    private func drawHoverHighlight(in rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setFillColor(StardewTheme.parchmentHov.cgColor)
        ctx.fill(rect)
        ctx.setFillColor(StardewTheme.woodLight.cgColor)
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

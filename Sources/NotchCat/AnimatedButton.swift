import AppKit
import QuartzCore

/// Tactile pixel-keycap button with hover lift, physical arcade keycap press dip, and spring rebound.
/// Designed specifically for borderless `.nonactivatingPanel` windows:
/// - Overrides `acceptsFirstMouse(for:)` so first click works immediately without activating the app.
/// - Supports explicit `setHovered(_:)` driven from the panel's cursor loop.
/// - Uses center-pivoted `CATransform3D` with vertical micro-lift so AppKit `frame` layout never conflicts with `anchorPoint`.
final class AnimatedPillButton: NSButton {
    var pixelStyle: DarkPixelTheme.KeycapStyle? = nil {
        didSet {
            if pixelStyle != nil {
                layer?.backgroundColor = NSColor.clear.cgColor
                layer?.cornerRadius = 0
            }
            needsDisplay = true
        }
    }

    var pixelRadius: Int = 2 {
        didSet { needsDisplay = true }
    }

    var pixelIcon: StardewTheme.PixelIcon? = nil {
        didSet { needsDisplay = true }
    }
    var pixelIconSize: CGFloat = 1.5 {
        didSet { needsDisplay = true }
    }
    var pixelIconColor: NSColor? = nil {
        didSet { needsDisplay = true }
    }
    var pixelIconHoverColor: NSColor? = nil {
        didSet { needsDisplay = true }
    }

    var baseBgColor: CGColor = NSColor.clear.cgColor {
        didSet {
            if pixelStyle == nil && !isHovered && !isPressed {
                layer?.backgroundColor = baseBgColor
            }
        }
    }
    var hoverBgColor: CGColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
    var pressBgColor: CGColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor

    var hoverScale: CGFloat = 1.028
    var pressScale: CGFloat = 0.962
    var hoverLiftY: CGFloat = 1.0
    var pressDropY: CGFloat = -1.2

    override var title: String {
        didSet {
            if pixelStyle != nil { needsDisplay = true }
        }
    }

    override var isEnabled: Bool {
        didSet {
            if pixelStyle != nil { needsDisplay = true }
        }
    }

    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func disableDefaultHighlight() {
        (cell as? NSButtonCell)?.highlightsBy = []
        (cell as? NSButtonCell)?.showsStateBy = []
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let style = pixelStyle else {
            super.draw(dirtyRect)
            return
        }

        DarkPixelTheme.drawPixelKeycap(
            in: bounds,
            pixelRadius: pixelRadius,
            style: style,
            hovered: isHovered,
            pressed: isPressed,
            enabled: isEnabled
        )

        // NSButton isFlipped == true (y grows downward): pressing shifts glyph DOWN (+1pt),
        // and the 2pt bottom 3D lip shifts the resting top face UP (-0.5pt).
        let pressShiftY: CGFloat = isPressed ? 1.0 : 0.0
        let faceBiasY: CGFloat = (style == .ghost || isPressed) ? 0.0 : -0.5
        let fgColor: NSColor
        if !isEnabled {
            fgColor = DarkPixelTheme.keyDisabledText
        } else if let hoverCol = pixelIconHoverColor, isHovered || isPressed {
            fgColor = hoverCol
        } else if let customCol = pixelIconColor {
            fgColor = customCol
        } else {
            switch style {
            case .primary:         fgColor = DarkPixelTheme.keyPrimaryInk
            case .secondary:       fgColor = DarkPixelTheme.keyDarkText
            case .mediaEmphasized: fgColor = .white
            case .ghost:           fgColor = isHovered ? .white : DarkPixelTheme.textSecondary
            }
        }

        let hasTitle = !title.isEmpty
        if let icon = pixelIcon, !hasTitle {
            // Optical center: play triangle's visual center of mass (centroid) sits ~0.7px left of its
            // bounding box center because its heavy vertical base is on the left and tip is on the right.
            let optX: CGFloat = (icon == .play) ? 1.5 : 0.0
            let optY: CGFloat = faceBiasY + pressShiftY
            icon.drawCentered(
                in: bounds,
                pixelSize: pixelIconSize,
                primary: fgColor,
                accent: StardewTheme.rivetMid,
                opticalOffsetX: optX,
                opticalOffsetY: optY
            )
            return
        }

        if hasTitle {
            PixelFont.registerIfNeeded()
            let drawFont = font ?? PixelFont.ofSize(12)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: drawFont,
                .foregroundColor: fgColor
            ]
            let attrStr = NSAttributedString(string: title, attributes: attrs)
            let textSize = attrStr.size()

            var iconW: CGFloat = 0
            var iconH: CGFloat = 0
            let gap: CGFloat = 6
            if let icon = pixelIcon {
                let b = icon.inkedBounds
                iconW = CGFloat(b.maxCol - b.minCol + 1) * pixelIconSize
                iconH = CGFloat(b.maxRow - b.minRow + 1) * pixelIconSize
            }

            let totalW = (iconW > 0 ? (iconW + gap) : 0) + textSize.width
            let startX = floor((bounds.width - totalW) / 2.0)
            let baseMidY = bounds.midY + faceBiasY + pressShiftY

            if let icon = pixelIcon {
                let iconRect = NSRect(x: startX, y: floor(baseMidY - iconH / 2.0), width: iconW, height: iconH)
                icon.drawCentered(in: iconRect, pixelSize: pixelIconSize, primary: fgColor, accent: StardewTheme.rivetMid)
            }

            let tx = iconW > 0 ? (startX + iconW + gap) : startX
            let ty = floor(baseMidY - textSize.height / 2.0)
            attrStr.draw(at: NSPoint(x: tx, y: ty))
        }
    }

    func setHovered(_ hovered: Bool) {
        guard isEnabled else {
            if isHovered {
                isHovered = false
                if pixelStyle != nil { needsDisplay = true }
                animateState(scale: 1.0, dy: 0, bg: baseBgColor, spring: true, stiffness: 420, damping: 26)
            }
            return
        }
        guard hovered != isHovered else { return }
        isHovered = hovered
        if pixelStyle != nil { needsDisplay = true }
        guard !isPressed else { return }
        if hovered {
            animateState(scale: hoverScale, dy: hoverLiftY, bg: hoverBgColor, spring: true, stiffness: 520, damping: 23)
        } else {
            animateState(scale: 1.0, dy: 0, bg: baseBgColor, spring: true, stiffness: 420, damping: 26)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        if pixelStyle != nil { needsDisplay = true }
        animateState(scale: pressScale, dy: pressDropY, bg: pressBgColor, spring: false, duration: 0.055)

        var inside = true
        if let win = window {
            win.trackEvents(
                matching: [.leftMouseDragged, .leftMouseUp],
                timeout: NSEvent.foreverDuration,
                mode: .eventTracking
            ) { [weak self] ev, stop in
                guard let self, let ev else {
                    stop.pointee = true
                    return
                }
                let pt = self.convert(ev.locationInWindow, from: nil)
                let nowInside = self.bounds.insetBy(dx: -6, dy: -6).contains(pt)
                if ev.type == .leftMouseDragged {
                    if nowInside != inside {
                        inside = nowInside
                        self.isPressed = inside
                        if self.pixelStyle != nil { self.needsDisplay = true }
                        self.animateState(
                            scale: inside ? self.pressScale : 1.0,
                            dy: inside ? self.pressDropY : 0,
                            bg: inside ? self.pressBgColor : self.baseBgColor,
                            spring: false,
                            duration: 0.065
                        )
                    }
                } else if ev.type == .leftMouseUp {
                    inside = nowInside
                    stop.pointee = true
                }
            }
        }

        isPressed = false
        isHovered = inside
        if pixelStyle != nil { needsDisplay = true }
        animateState(
            scale: inside ? hoverScale : 1.0,
            dy: inside ? hoverLiftY : 0,
            bg: inside ? hoverBgColor : baseBgColor,
            spring: true,
            stiffness: 560,
            damping: 18
        )

        if inside, let action {
            sendAction(action, to: target)
        }
    }

    /// Plays a crisp tactile pop (e.g., when Play/Pause icon toggles).
    func playPop() {
        guard let layer else { return }
        let start = centerTransform(scale: 0.80, dy: -1.0)
        let target = centerTransform(scale: isHovered ? hoverScale : 1.0, dy: isHovered ? hoverLiftY : 0)
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: start)
        anim.toValue = NSValue(caTransform3D: target)
        anim.stiffness = 580
        anim.damping = 17
        anim.mass = 0.72
        anim.duration = anim.settlingDuration
        layer.transform = target
        layer.add(anim, forKey: "notchcat.pop")
    }

    func resetVisualState() {
        isHovered = false
        isPressed = false
        if pixelStyle != nil { needsDisplay = true }
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.transform = CATransform3DIdentity
        if pixelStyle == nil {
            layer.backgroundColor = baseBgColor
        }
        CATransaction.commit()
    }

    private func centerTransform(scale: CGFloat, dy: CGFloat) -> CATransform3D {
        if abs(scale - 1.0) < 0.0005 && abs(dy) < 0.05 { return CATransform3DIdentity }
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DMakeTranslation(cx, cy + dy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    private func animateState(
        scale: CGFloat,
        dy: CGFloat,
        bg: CGColor,
        spring: Bool,
        stiffness: CGFloat = 460,
        damping: CGFloat = 24,
        duration: CFTimeInterval = 0.12
    ) {
        guard let layer else { return }
        let targetTransform = centerTransform(scale: scale, dy: dy)
        let currentTransform = layer.presentation()?.transform ?? layer.transform

        if spring {
            let sAnim = CASpringAnimation(keyPath: "transform")
            sAnim.fromValue = NSValue(caTransform3D: currentTransform)
            sAnim.toValue = NSValue(caTransform3D: targetTransform)
            sAnim.stiffness = stiffness
            sAnim.damping = damping
            sAnim.mass = 0.72
            sAnim.duration = sAnim.settlingDuration
            layer.transform = targetTransform
            layer.add(sAnim, forKey: "notchcat.scale")
        } else {
            let bAnim = CABasicAnimation(keyPath: "transform")
            bAnim.fromValue = NSValue(caTransform3D: currentTransform)
            bAnim.toValue = NSValue(caTransform3D: targetTransform)
            bAnim.duration = duration
            bAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.transform = targetTransform
            layer.add(bAnim, forKey: "notchcat.scale")
        }

        if pixelStyle == nil {
            let currentBg = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? baseBgColor
            let bgAnim = CABasicAnimation(keyPath: "backgroundColor")
            bgAnim.fromValue = currentBg
            bgAnim.toValue = bg
            bgAnim.duration = spring ? 0.14 : duration
            bgAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.backgroundColor = bg
            layer.add(bgAnim, forKey: "notchcat.bg")
        }
    }
}

/// Interactive unified pixel-tile album-art button: draws its own stepped pixel border,
/// album art (or centered pixel `♪` placeholder) inside ONE single layer so hover-lift
/// and press-dip animate the whole tile cohesively like `AnimatedPillButton` (zero border detach!).
final class AnimatedArtworkView: NSView {
    var onClick: (() -> Void)?
    var artworkImage: NSImage? = nil {
        didSet { needsDisplay = true }
    }
    var pixelRadius: Int = 3 {
        didSet { needsDisplay = true }
    }

    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let bgFill: NSColor
        if artworkImage != nil {
            bgFill = DarkPixelTheme.surfaceBottomLo
        } else {
            bgFill = isPressed ? DarkPixelTheme.mediaPress : (isHovered ? DarkPixelTheme.mediaHover : DarkPixelTheme.mediaFill)
        }
        let borderCol = isPressed ? DarkPixelTheme.border : (isHovered ? DarkPixelTheme.rivetActive : DarkPixelTheme.borderActive)
        let topHi = isPressed ? DarkPixelTheme.mediaLo : (isHovered ? DarkPixelTheme.mediaHi : DarkPixelTheme.surfaceTopHi)

        DarkPixelTheme.drawSteppedBox(
            in: bounds,
            pixelRadius: pixelRadius,
            fill: bgFill,
            border: borderCol,
            topHighlight: topHi,
            bottomShade: DarkPixelTheme.surfaceBottomLo,
            showRivets: false
        )

        let pressShiftY: CGFloat = isPressed ? -1.0 : 0.0
        if let art = artworkImage {
            let insetRect = bounds.insetBy(dx: 2, dy: 2)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .high
            art.draw(in: insetRect, from: .zero, operation: .sourceOver, fraction: isPressed ? 0.85 : 1.0)
            NSGraphicsContext.restoreGraphicsState()
            // Re-stamp crisp outer 1pt pixel border over corners so stepped pixel silhouette stays sharp
            DarkPixelTheme.drawSteppedBox(
                in: bounds,
                pixelRadius: pixelRadius,
                fill: .clear,
                border: borderCol,
                topHighlight: .clear,
                bottomShade: .clear,
                showRivets: false
            )
        } else {
            StardewTheme.PixelIcon.note.drawCentered(
                in: bounds,
                pixelSize: 2.0,
                primary: isHovered ? .white : DarkPixelTheme.textPrimary,
                opticalOffsetX: -0.5,
                opticalOffsetY: pressShiftY
            )
        }
    }

    func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        needsDisplay = true
        guard !isPressed else { return }
        animateTransform(scale: hovered ? 1.055 : 1.0, dy: hovered ? 1.0 : 0, stiffness: hovered ? 520 : 420, damping: hovered ? 22 : 26)
    }

    func resetVisualState() {
        isHovered = false
        isPressed = false
        needsDisplay = true
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
        animateTransform(scale: 0.93, dy: -1.0, stiffness: 620, damping: 32)

        var inside = true
        if let win = window {
            win.trackEvents(
                matching: [.leftMouseDragged, .leftMouseUp],
                timeout: NSEvent.foreverDuration,
                mode: .eventTracking
            ) { [weak self] ev, stop in
                guard let self, let ev else {
                    stop.pointee = true
                    return
                }
                let pt = self.convert(ev.locationInWindow, from: nil)
                let nowInside = self.bounds.insetBy(dx: -6, dy: -6).contains(pt)
                if ev.type == .leftMouseDragged {
                    if nowInside != inside {
                        inside = nowInside
                        self.isPressed = inside
                        self.needsDisplay = true
                        self.animateTransform(scale: inside ? 0.93 : 1.0, dy: inside ? -1.0 : 0, stiffness: 520, damping: 28)
                    }
                } else if ev.type == .leftMouseUp {
                    inside = nowInside
                    stop.pointee = true
                }
            }
        }

        isPressed = false
        isHovered = inside
        needsDisplay = true
        animateTransform(scale: inside ? 1.055 : 1.0, dy: inside ? 1.0 : 0, stiffness: 560, damping: 18)
        if inside { onClick?() }
    }

    private func animateTransform(scale: CGFloat, dy: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        guard let layer else { return }
        let cx = bounds.midX
        let cy = bounds.midY
        var target = CATransform3DIdentity
        if abs(scale - 1.0) >= 0.0005 || abs(dy) >= 0.05 {
            target = CATransform3DMakeTranslation(cx, cy + dy, 0)
            target = CATransform3DScale(target, scale, scale, 1.0)
            target = CATransform3DTranslate(target, -cx, -cy, 0)
        }
        let current = layer.presentation()?.transform ?? layer.transform
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: current)
        anim.toValue = NSValue(caTransform3D: target)
        anim.stiffness = stiffness
        anim.damping = damping
        anim.mass = 0.72
        anim.duration = anim.settlingDuration
        layer.transform = target
        layer.add(anim, forKey: "notchcat.art.scale")
    }
}

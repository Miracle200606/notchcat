import AppKit
import QuartzCore

/// Tactile Dynamic-Island-style button with smooth hover lift, press squash, and spring rebound.
/// Designed specifically for borderless `.nonactivatingPanel` windows:
/// - Overrides `acceptsFirstMouse(for:)` so first click works immediately without activating the app.
/// - Supports explicit `setHovered(_:)` driven from the panel's cursor loop (100% reliable even when
///   `ignoresMouseEvents` toggles dynamically on an `LSUIElement` app).
/// - Uses center-pivoted `CATransform3D` so AppKit `frame` layout never conflicts with `anchorPoint`.
final class AnimatedPillButton: NSButton {
    enum PixelStyle {
        case none
        case primary   // golden amber Stardew wood button
        case secondary // warm cream oak Stardew button
        case ghost     // flat icon button with warm pixel hover frame
    }

    var pixelStyle: PixelStyle = .none {
        didSet { needsDisplay = true }
    }
    var pixelIcon: StardewTheme.PixelIcon? {
        didSet { needsDisplay = true }
    }
    var pixelIconSize: CGFloat = 1.0 {
        didSet { needsDisplay = true }
    }

    var baseBgColor: CGColor = NSColor.clear.cgColor {
        didSet {
            if pixelStyle == .none && !isHovered && !isPressed {
                layer?.backgroundColor = baseBgColor
            }
        }
    }
    var hoverBgColor: CGColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
    var pressBgColor: CGColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor

    var hoverScale: CGFloat = 1.03
    var pressScale: CGFloat = 0.96

    private var isHovered = false
    private var isPressed = false

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard pixelStyle != .none else {
            super.draw(dirtyRect)
            return
        }
        switch pixelStyle {
        case .primary:
            StardewTheme.drawPixelButton(in: bounds, primary: true, hovered: isHovered, pressed: isPressed, enabled: isEnabled)
        case .secondary:
            StardewTheme.drawPixelButton(in: bounds, primary: false, hovered: isHovered, pressed: isPressed, enabled: isEnabled)
        case .ghost:
            if isHovered || isPressed {
                StardewTheme.drawPixelButton(in: bounds, primary: false, hovered: isHovered, pressed: isPressed, enabled: isEnabled)
            }
        case .none:
            break
        }

        if let icon = pixelIcon {
            let rows = icon.bitmap
            let cols = rows.first?.count ?? 0
            let iw = CGFloat(cols) * pixelIconSize
            let ih = CGFloat(rows.count) * pixelIconSize
            let ox = floor((bounds.width - iw) * 0.5)
            let oy = floor((bounds.height - ih) * 0.5) + (isPressed ? -1 : 0)
            icon.draw(at: CGPoint(x: ox, y: oy), pixelSize: pixelIconSize, primary: isEnabled ? StardewTheme.ink : StardewTheme.textDisabled)
        } else if !title.isEmpty {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? PixelFont.ofSize(12),
                .foregroundColor: isEnabled ? StardewTheme.ink : StardewTheme.textDisabled,
                .paragraphStyle: style
            ]
            let attr = NSAttributedString(string: title, attributes: attrs)
            let sz = attr.size()
            let ty = floor((bounds.height - sz.height) * 0.5) + (isPressed ? -1 : 0)
            attr.draw(in: NSRect(x: 2, y: ty, width: bounds.width - 4, height: sz.height + 1))
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func disableDefaultHighlight() {
        (cell as? NSButtonCell)?.highlightsBy = []
        (cell as? NSButtonCell)?.showsStateBy = []
    }

    func setHovered(_ hovered: Bool) {
        guard isEnabled else {
            if isHovered {
                isHovered = false
                if pixelStyle != .none { needsDisplay = true }
                animateState(scale: 1.0, bg: baseBgColor, spring: true, stiffness: 360, damping: 26)
            }
            return
        }
        guard hovered != isHovered else { return }
        isHovered = hovered
        if pixelStyle != .none { needsDisplay = true }
        guard !isPressed else { return }
        if hovered {
            animateState(scale: hoverScale, bg: hoverBgColor, spring: true, stiffness: 440, damping: 22)
        } else {
            animateState(scale: 1.0, bg: baseBgColor, spring: true, stiffness: 360, damping: 26)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        if pixelStyle != .none { needsDisplay = true }
        animateState(scale: pressScale, bg: pressBgColor, spring: false, duration: 0.065)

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
                        self.animateState(
                            scale: inside ? self.pressScale : 1.0,
                            bg: inside ? self.pressBgColor : self.baseBgColor,
                            spring: false,
                            duration: 0.08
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
        if pixelStyle != .none { needsDisplay = true }
        animateState(
            scale: inside ? hoverScale : 1.0,
            bg: inside ? hoverBgColor : baseBgColor,
            spring: true,
            stiffness: 520,
            damping: 19
        )

        if inside, let action {
            sendAction(action, to: target)
        }
    }

    /// Plays a crisp tactile pop (e.g., when Play/Pause icon toggles).
    func playPop() {
        guard let layer else { return }
        let start = centerScaleTransform(0.82)
        let target = centerScaleTransform(isHovered ? hoverScale : 1.0)
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: start)
        anim.toValue = NSValue(caTransform3D: target)
        anim.stiffness = 500
        anim.damping = 20
        anim.mass = 0.85
        anim.duration = anim.settlingDuration
        layer.transform = target
        layer.add(anim, forKey: "notchcat.pop")
    }

    func resetVisualState() {
        isHovered = false
        isPressed = false
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.transform = CATransform3DIdentity
        if pixelStyle == .none {
            layer.backgroundColor = baseBgColor
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            needsDisplay = true
        }
        CATransaction.commit()
    }

    private func centerScaleTransform(_ scale: CGFloat) -> CATransform3D {
        if abs(scale - 1.0) < 0.0005 { return CATransform3DIdentity }
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DMakeTranslation(cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    private func animateState(
        scale: CGFloat,
        bg: CGColor,
        spring: Bool,
        stiffness: CGFloat = 420,
        damping: CGFloat = 24,
        duration: CFTimeInterval = 0.14
    ) {
        guard let layer else { return }
        let targetTransform = centerScaleTransform(scale)
        let currentTransform = layer.presentation()?.transform ?? layer.transform
        let currentBg = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? baseBgColor

        if spring {
            let sAnim = CASpringAnimation(keyPath: "transform")
            sAnim.fromValue = NSValue(caTransform3D: currentTransform)
            sAnim.toValue = NSValue(caTransform3D: targetTransform)
            sAnim.stiffness = stiffness
            sAnim.damping = damping
            sAnim.mass = 0.85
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

        if pixelStyle == .none {
            let bgAnim = CABasicAnimation(keyPath: "backgroundColor")
            bgAnim.fromValue = currentBg
            bgAnim.toValue = bg
            bgAnim.duration = spring ? 0.16 : duration
            bgAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.backgroundColor = bg
            layer.add(bgAnim, forKey: "notchcat.bg")
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            needsDisplay = true
        }
    }
}

/// Interactive album-art thumbnail view with first-mouse clicks, reliable cursor-loop hover lift, and press pop.
final class AnimatedArtworkView: NSImageView {
    var onClick: (() -> Void)?
    private var isHovered = false
    private var isPressed = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// Claim all hits inside our bounds so child badge labels (`♪`) never swallow clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        guard !isPressed else { return }
        animateScale(hovered ? 1.09 : 1.0, stiffness: hovered ? 440 : 360, damping: hovered ? 21 : 25)
    }

    func resetVisualState() {
        isHovered = false
        isPressed = false
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        animateScale(0.88, stiffness: 600, damping: 32)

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
                        self.animateScale(inside ? 0.88 : 1.0, stiffness: 500, damping: 28)
                    }
                } else if ev.type == .leftMouseUp {
                    inside = nowInside
                    stop.pointee = true
                }
            }
        }

        isPressed = false
        isHovered = inside
        animateScale(inside ? 1.09 : 1.0, stiffness: 520, damping: 19)
        if inside { onClick?() }
    }

    private func animateScale(_ scale: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        guard let layer else { return }
        let cx = bounds.midX
        let cy = bounds.midY
        var target = CATransform3DIdentity
        if abs(scale - 1.0) >= 0.0005 {
            target = CATransform3DMakeTranslation(cx, cy, 0)
            target = CATransform3DScale(target, scale, scale, 1.0)
            target = CATransform3DTranslate(target, -cx, -cy, 0)
        }
        let current = layer.presentation()?.transform ?? layer.transform
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: current)
        anim.toValue = NSValue(caTransform3D: target)
        anim.stiffness = stiffness
        anim.damping = damping
        anim.mass = 0.85
        anim.duration = anim.settlingDuration
        layer.transform = target
        layer.add(anim, forKey: "notchcat.art.scale")
    }
}

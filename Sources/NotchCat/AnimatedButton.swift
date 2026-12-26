import AppKit
import QuartzCore

/// Tactile Dynamic-Island-style button with smooth hover lift, press squash, and spring rebound.
/// Uses center-pivoted `CATransform3D` so AppKit `frame` layout never conflicts with `anchorPoint`.
final class AnimatedPillButton: NSButton {
    var baseBgColor: CGColor = NSColor.clear.cgColor {
        didSet { if !isHovered && !isPressed { layer?.backgroundColor = baseBgColor } }
    }
    var hoverBgColor: CGColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
    var pressBgColor: CGColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor

    var hoverScale: CGFloat = 1.03
    var pressScale: CGFloat = 0.96

    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        (cell as? NSButtonCell)?.highlightsBy = [] // Prevent ugly gray default AppKit highlight overlay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isEnabled else { return }
        isHovered = true
        if !isPressed {
            animateState(scale: hoverScale, bg: hoverBgColor, spring: true, stiffness: 420, damping: 24)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        if !isPressed {
            animateState(scale: 1.0, bg: baseBgColor, spring: true, stiffness: 360, damping: 26)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        animateState(scale: pressScale, bg: pressBgColor, spring: false, duration: 0.065)

        super.mouseDown(with: event)

        isPressed = false
        let inside: Bool
        if let win = window {
            let pt = convert(win.mouseLocationOutsideOfEventStream, from: nil)
            inside = bounds.contains(pt)
        } else {
            inside = false
        }
        isHovered = inside
        animateState(
            scale: inside ? hoverScale : 1.0,
            bg: inside ? hoverBgColor : baseBgColor,
            spring: true,
            stiffness: 520,
            damping: 20
        )
    }

    /// Plays a crisp tactile pop (e.g., when Play/Pause icon toggles).
    func playPop() {
        guard let layer else { return }
        let start = centerScaleTransform(0.84)
        let target = centerScaleTransform(isHovered ? hoverScale : 1.0)
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: start)
        anim.toValue = NSValue(caTransform3D: target)
        anim.stiffness = 500
        anim.damping = 21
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
        layer.backgroundColor = baseBgColor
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
            sAnim.mass = 0.9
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

        let bgAnim = CABasicAnimation(keyPath: "backgroundColor")
        bgAnim.fromValue = currentBg
        bgAnim.toValue = bg
        bgAnim.duration = spring ? 0.16 : duration
        bgAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.backgroundColor = bg
        layer.add(bgAnim, forKey: "notchcat.bg")
    }
}

/// Interactive album-art thumbnail view with smooth hover lift & press pop.
final class AnimatedArtworkView: NSImageView {
    var onClick: (() -> Void)?
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        animateScale(1.07, stiffness: 440, damping: 22)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        animateScale(1.0, stiffness: 360, damping: 25)
    }

    override func mouseDown(with event: NSEvent) {
        animateScale(0.90, stiffness: 600, damping: 32)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(pt)
        isHovered = inside
        animateScale(inside ? 1.07 : 1.0, stiffness: 520, damping: 20)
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

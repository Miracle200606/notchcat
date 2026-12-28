import AppKit

/// Authentic handcrafted pixel-art kitten with multi-breed support, jewel-like layered eyes,
/// smooth continuous blinking, and joyful multi-heart combo petting reactions.
/// Single unified 24×21 rig rendered at canonical integer scale (`px = 4.0`, 96×84) and GPU-scaled
/// via `CALayer.transform`, with continuous `bodyReveal` (0 = head-only notch wing, 1 = full sitting cat).
final class CatView: NSView {
    var breed: CatBreed = CatBreed.saved {
        didSet {
            if breed != oldValue {
                needsDisplay = true
            }
        }
    }

    var state: CatSessionState = .idle {
        didSet {
            if state != oldValue {
                if state == .done { hopVelocity = 1.0 }
                needsDisplay = true
            }
        }
    }

    /// 0.0 = compact head-only framing in the resting notch wing;
    /// 1.0 = full sitting body, paws, wagging tail, and state props.
    var bodyReveal: CGFloat = 0 {
        didSet {
            let clamped = max(0, min(1, bodyReveal))
            if clamped != bodyReveal { bodyReveal = clamped }
            if abs(bodyReveal - oldValue) > 0.001 {
                needsDisplay = true
            }
        }
    }

    var isMusicPlaying: Bool = false {
        didSet {
            if isMusicPlaying != oldValue {
                needsDisplay = true
            }
        }
    }

    /// Active AI assistant shown as a miniature pixel enamel hairpin tucked on the cat's left ear.
    var activeSource: AgentSource = .antigravity {
        didSet {
            if activeSource != oldValue {
                needsDisplay = true
            }
        }
    }

    /// True when the mini resting cat has been idle without mouse motion and should gently close its eyes.
    var isSleeping: Bool = false {
        didSet {
            if isSleeping != oldValue {
                if isSleeping {
                    isBlinking = false
                    blinkProgress = 0
                } else {
                    nextBlinkAt = ProcessInfo.processInfo.systemUptime + Double.random(in: 2.5...5.5)
                }
                needsDisplay = true
            }
        }
    }

    /// True once eyelids have fully settled shut and no transient animations remain (allows dropping timer to low-power nap).
    var isFullyAsleep: Bool {
        isSleeping && sleepLidProgress >= 0.995
            && hopOffset == 0 && hopVelocity == 0
            && petBlushLife == 0 && petHappyEyesLife == 0
            && floatingHearts.isEmpty
    }

    // Continuous smoothed eye gaze in [-1, 1] (x right, y up)
    private(set) var gazeX: CGFloat = 0
    private(set) var gazeY: CGFloat = 0
    var targetGazeX: CGFloat = 0
    var targetGazeY: CGFloat = 0

    private var phase: Double = 0
    private var nextBlinkAt: TimeInterval = ProcessInfo.processInfo.systemUptime + Double.random(in: 2.5...5.5)
    private var blinkStartedAt: TimeInterval = 0
    private var isBlinking = false
    private var blinkProgress: CGFloat = 0 // 0 = open, 1 = closed (smooth eyelid curtain!)
    private var sleepLidProgress: CGFloat = 0 // 0 = awake, 1 = cozy resting closed eyes
    private static let blinkDuration: TimeInterval = 0.17

    private var hopOffset: CGFloat = 0
    private var hopVelocity: CGFloat = 0

    // Expressive petting reaction state (supports rapid combo petting!)
    private struct FloatingHeart {
        var age: Double
        var duration: Double
        var baseX: Int
        var startY: CGFloat
        var swayAmp: CGFloat
        var swayFreq: Double
        var isSparkle: Bool
    }
    private var petBlushLife: CGFloat = 0
    private var petHappyEyesLife: CGFloat = 0
    private var petComboCount: Int = 0
    private var lastPetAt: TimeInterval = 0
    private var floatingHearts: [FloatingHeart] = []

    override var isFlipped: Bool { true } // Top-down pixel grid coordinates

    /// Mouse-transparent: `CatView` is positioned via `CALayer.transform`, so its unscaled `frame` at
    /// `(0, 0, 96, 84)` must NEVER intercept clicks meant for underlying card buttons or artwork.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func triggerPetReaction() {
        let now = ProcessInfo.processInfo.systemUptime
        if (now - lastPetAt) < 1.35 {
            petComboCount = min(petComboCount + 1, 5)
        } else {
            petComboCount = 1
        }
        lastPetAt = now

        petBlushLife = 1.0
        petHappyEyesLife = 0.95
        hopVelocity = min(1.25, 0.88 + CGFloat(petComboCount - 1) * 0.10)

        // Spawn staggered pixel hearts (+ extra forehead heart & gold sparkle on combo pets!)
        floatingHearts.append(FloatingHeart(age: 0.0, duration: 1.05, baseX: 20, startY: 4.0, swayAmp: 0.5, swayFreq: 5.5, isSparkle: false))
        floatingHearts.append(FloatingHeart(age: -0.14, duration: 1.00, baseX: 0, startY: 4.5, swayAmp: -0.5, swayFreq: 5.0, isSparkle: false))
        if petComboCount >= 2 {
            floatingHearts.append(FloatingHeart(age: -0.06, duration: 0.95, baseX: 10, startY: 2.5, swayAmp: 0.35, swayFreq: 6.2, isSparkle: false))
            floatingHearts.append(FloatingHeart(age: -0.22, duration: 0.85, baseX: 18, startY: 2.0, swayAmp: 0.4, swayFreq: 7.0, isSparkle: true))
        }
        if floatingHearts.count > 10 {
            floatingHearts.removeFirst(floatingHearts.count - 10)
        }
        needsDisplay = true
    }

    /// Gentle celebratory hop when switching breeds in the menu.
    func triggerBreedGreeting() {
        petBlushLife = 0.75
        petHappyEyesLife = 0.55
        hopVelocity = 0.90
        floatingHearts.append(FloatingHeart(age: 0.0, duration: 0.95, baseX: 20, startY: 3.5, swayAmp: 0.4, swayFreq: 5.0, isSparkle: true))
        needsDisplay = true
    }

    @discardableResult
    func step(dt: Double, now: TimeInterval) -> Bool {
        let clampedDt = min(max(dt, 0.001), 0.1)

        // Smooth sleepy eyelid curtain: gently droops shut (~0.36s), wakes snappily (~0.16s).
        let prevSleepLid = sleepLidProgress
        let sleepTarget: CGFloat = isSleeping ? 1.0 : 0.0
        if sleepLidProgress != sleepTarget {
            let rate = isSleeping ? (1.0 / 0.36) : (1.0 / 0.16)
            if sleepLidProgress < sleepTarget {
                sleepLidProgress = min(1.0, sleepLidProgress + CGFloat(clampedDt * rate))
            } else {
                sleepLidProgress = max(0.0, sleepLidProgress - CGFloat(clampedDt * rate))
            }
        }
        let sleepMoved = abs(sleepLidProgress - prevSleepLid) > 0.001

        // Short-circuit completely while peacefully napping -> ZERO redraws & ZERO foreground waste!
        if isFullyAsleep && state == .idle && !isMusicPlaying && !sleepMoved {
            return false
        }

        phase += clampedDt

        let speed = state == .working ? 16.0 : 12.0
        let k = CGFloat(1.0 - exp(-speed * clampedDt))
        let prevGX = gazeX
        let prevGY = gazeY
        let effectiveTargetX: CGFloat = isSleeping ? 0 : targetGazeX
        let effectiveTargetY: CGFloat = isSleeping ? -0.35 : targetGazeY
        gazeX += (effectiveTargetX - gazeX) * k
        gazeY += (effectiveTargetY - gazeY) * k
        if abs(effectiveTargetX - gazeX) < 0.003 { gazeX = effectiveTargetX }
        if abs(effectiveTargetY - gazeY) < 0.003 { gazeY = effectiveTargetY }

        // Smooth continuous blink curve (0 -> 1 -> 0 over 0.17s); disabled while sleeping/drowsy
        let prevBlink = blinkProgress
        if !isSleeping && sleepLidProgress < 0.05 && !isBlinking && now >= nextBlinkAt
            && state != .done && state != .error && petHappyEyesLife <= 0 {
            isBlinking = true
            blinkStartedAt = now
        }
        if isBlinking && !isSleeping {
            let elapsed = now - blinkStartedAt
            if elapsed >= Self.blinkDuration {
                isBlinking = false
                blinkProgress = 0
                nextBlinkAt = now + Double.random(in: 2.8...6.0)
            } else {
                let u = elapsed / Self.blinkDuration
                blinkProgress = CGFloat(sin(u * .pi))
            }
        } else {
            isBlinking = false
            blinkProgress = 0
        }

        if hopVelocity != 0 || hopOffset != 0 {
            hopOffset += hopVelocity * CGFloat(clampedDt) * 1.4
            hopVelocity -= 4.8 * CGFloat(clampedDt)
            if hopOffset <= 0 {
                hopOffset = 0
                hopVelocity = hopVelocity < -0.25 ? -hopVelocity * 0.25 : 0
            }
        }

        if petBlushLife > 0 { petBlushLife = max(0, petBlushLife - CGFloat(clampedDt * 0.52)) }
        if petHappyEyesLife > 0 { petHappyEyesLife = max(0, petHappyEyesLife - CGFloat(clampedDt * 0.95)) }

        var hadHearts = !floatingHearts.isEmpty
        if hadHearts {
            for i in floatingHearts.indices {
                floatingHearts[i].age += clampedDt
            }
            floatingHearts.removeAll { $0.age >= $0.duration }
            if floatingHearts.isEmpty { hadHearts = true }
        }

        let moved = abs(gazeX - prevGX) > 0.001 || abs(gazeY - prevGY) > 0.001
        let blinked = abs(blinkProgress - prevBlink) > 0.001
        let hasLoopAnim = (state == .working || state == .thinking || state == .done)
            || isMusicPlaying
            || (bodyReveal > 0.25 && state != .idle)
        let active = moved || blinked || sleepMoved || isBlinking || hopOffset > 0 || hopVelocity != 0
            || petBlushLife > 0 || petHappyEyesLife > 0 || hadHearts || hasLoopAnim
        if active {
            needsDisplay = true
        }
        return active
    }

    private static let propColors: [String: CGColor] = [
        "K": NSColor(calibratedRed: 0.26, green: 0.28, blue: 0.35, alpha: 1).cgColor,  // mini keyboard body
        "L": NSColor(calibratedRed: 0.64, green: 0.67, blue: 0.76, alpha: 1).cgColor,  // mini keyboard keycaps
        "C": NSColor(calibratedRed: 1.00, green: 0.96, blue: 0.78, alpha: 1).cgColor,  // crisp warm-yellow highlight
        "T": NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.24, alpha: 1).cgColor,  // vibrant golden-yellow `?`
        "N": NSColor(calibratedWhite: 0.92, alpha: 1).cgColor,                         // monochrome crisp white pixel `♪`
        "Q": NSColor(calibratedWhite: 0.62, alpha: 1).cgColor,                         // monochrome silver note shade
        "E": NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 1).cgColor,  // pure white sclera / sparkle
    ]

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setAllowsAntialiasing(false)
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        let spec = breed.spec
        let grid = spec.grid
        let cols = grid[0].count
        let rows = grid.count

        // Fixed canonical integer pixel scale (bounds = 96×84 => px = 4.0 exact, 8×8 Retina pixels per art pixel).
        let px = floor(min(bounds.width / CGFloat(cols), bounds.height / CGFloat(rows)))
        let drawW = CGFloat(cols) * px
        let drawH = CGFloat(rows) * px
        let ox = floor((bounds.width - drawW) / 2.0)
        let hopPixels = (hopOffset * 3.0).rounded()
        let oy = floor((bounds.height - drawH) / 2.0) - hopPixels * px

        let reveal = max(0, min(1, bodyReveal))
        let isPettingHappy = petHappyEyesLife > 0.05

        // Tail behind right side (wags rapidly when petted or working!)
        let tailAlpha = max(0, min(1, (reveal - 0.25) / 0.75))
        if tailAlpha > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(tailAlpha)
            let tailSpeed: Double
            if isPettingHappy {
                tailSpeed = 7.5
            } else if state == .working {
                tailSpeed = 5.0
            } else if isMusicPlaying {
                tailSpeed = 3.8
            } else if state == .thinking {
                tailSpeed = 1.4
            } else {
                tailSpeed = 2.0
            }
            let tailFrame = Int(phase * tailSpeed) % 2
            let tailPts: [(Int, Int, Bool)] = tailFrame == 0
                ? [(18, 17, false), (19, 17, false), (20, 16, false), (21, 15, false), (21, 14, true), (20, 13, true)]
                : [(18, 17, false), (19, 16, false), (20, 15, false), (21, 14, false), (22, 13, true), (21, 12, true)]
            for (tx, ty, isTip) in tailPts {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: tx, y: ty, color: isTip ? spec.tailTip : spec.tailMain)
            }
            ctx.restoreGState()
        }

        // Cute ear twitch when thinking or happy ear wiggle when petted!
        let earTwitchRight = (state == .thinking && phase.truncatingRemainder(dividingBy: 2.6) > 2.42)
            || (isPettingHappy && Int(phase * 10.0) % 2 == 0)
        let earTwitchLeft = isPettingHappy && Int(phase * 10.0) % 2 == 1

        // Draw unified pixel cat: head (rows 0..15) ALWAYS 100% opaque;
        // torso/paws (rows 16..19) unfurl smoothly row-by-row underneath the chin.
        let maxVisibleRow = 15.0 + 5.0 * reveal
        for (ry, row) in grid.enumerated() {
            let rowAlpha: CGFloat = ry <= 15 ? 1.0 : max(0, min(1, maxVisibleRow - CGFloat(ry) + 1.0))
            if rowAlpha <= 0.01 { continue }

            ctx.saveGState()
            if rowAlpha < 0.999 { ctx.setAlpha(rowAlpha) }
            for (cx, ch) in row.enumerated() {
                if ch == "." { continue }
                if earTwitchRight && ry == 1 && cx >= 15 && cx <= 18 { continue }
                if earTwitchLeft && ry == 1 && cx >= 3 && cx <= 6 { continue }

                if ch == "B" {
                    let blush = (petBlushLife > 0 || state == .done) ? spec.rosyBlush : spec.everydayBlush
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: cx, y: ry, color: blush)
                    continue
                }
                if let col = spec.furPalette[ch] {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: cx, y: ry, color: col)
                }
            }
            ctx.restoreGState()
        }

        // Extra wide rosy blush glow while being petted or celebrating `.done`!
        if petBlushLife > 0.1 || state == .done {
            let blushAlpha = state == .done ? 0.95 : min(1.0, petBlushLife * 1.15)
            ctx.saveGState()
            ctx.setAlpha(blushAlpha)
            for bx in [4, 5, 16, 17] {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: bx, y: 12, color: spec.rosyBlush)
            }
            ctx.restoreGState()
        }

        // Delicate 1-pixel cheek whisker tufts (cleanly clear of tail)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 1, y: 11, color: spec.whisker)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 1, y: 13, color: spec.whisker)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: 20, y: 11, color: spec.whisker)

        // Cute miniature AI logo enamel hairpin tucked onto the cat's left ear base (fades in as card expands)
        let hairpinAlpha = max(0, min(1, (reveal - 0.30) / 0.45))
        if hairpinAlpha > 0.01 {
            drawAgentHairpin(ctx, ox: ox, oy: oy, px: px, alpha: hairpinAlpha)
        }

        // Upgraded jewel-like 4×4 kawaii eyes (cols 5..8 & 13..16, rows 8..11)
        drawJewelEyes(ctx, ox: ox, oy: oy, px: px, spec: spec, reveal: reveal, isPettingHappy: isPettingHappy)

        // Cozy centered cat mouth directly under nose (cols 10..11)
        drawPixelMouth(ctx, ox: ox, oy: oy, px: px, spec: spec, noseLeftX: 10, y: 13, isPettingHappy: isPettingHappy)

        // Thinking raised chin-paw with breed-matched fur & toe-bean (expanded only)
        if state == .thinking && reveal > 0.30 && !isPettingHappy {
            let pawAlpha = max(0, min(1, (reveal - 0.30) / 0.55))
            ctx.saveGState()
            ctx.setAlpha(pawAlpha)
            let tap = Int(phase * 1.8) % 2 == 1 ? -1 : 0
            let pawPts: [(Int, Int, CGColor)] = [
                (7, 15 + tap, spec.pawMain), (8, 15 + tap, spec.pawMain),
                (6, 16 + tap, spec.pawMain), (7, 16 + tap, spec.toeBean), (8, 16 + tap, spec.pawMain), (9, 16 + tap, spec.pawMain),
                (6, 17 + tap, spec.pawShade), (7, 17 + tap, spec.pawShade), (8, 17 + tap, spec.pawShade),
            ]
            for (pxp, pyp, col) in pawPts {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: pxp, y: pyp, color: col)
            }
            ctx.restoreGState()
        }

        // Working pixel keyboard + breed-matched tapping paws (unfurls with body)
        let kbAlpha = max(0, min(1, (reveal - 0.35) / 0.65))
        if kbAlpha > 0.01 && state == .working {
            ctx.saveGState()
            ctx.setAlpha(kbAlpha)
            let kbY = 19
            for kx in 3...17 {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY, color: Self.propColors["K"]!)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY + 1, color: Self.propColors["K"]!)
            }
            for kx in stride(from: 4, through: 16, by: 2) {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: kx, y: kbY, color: Self.propColors["L"]!)
            }
            let alt = Int(phase * 6.0) % 2 == 0
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 6, y: alt ? 18 : 19, color: spec.pawMain)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 7, y: alt ? 18 : 19, color: spec.pawMain)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 13, y: alt ? 19 : 18, color: spec.pawMain)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: 14, y: alt ? 19 : 18, color: spec.pawMain)
            ctx.restoreGState()
        }

        // Crisp pixel state props (hidden briefly while petting hearts occupy top-right to keep silhouette clean)
        if !isPettingHappy {
            if state == .thinking {
                let bobY = sin(phase * 3.0) > 0.15 ? 0 : 1
                let qColor = Self.propColors["T"]!
                let qHi = Self.propColors["C"]!
                let qPts: [(Int, Int)] = [
                    (20, 0 + bobY), (21, 0 + bobY), (22, 0 + bobY),
                    (22, 1 + bobY),
                    (21, 2 + bobY),
                    (21, 4 + bobY),
                ]
                let shimmerIdx = Int(phase * 5.0) % qPts.count
                for (idx, pt) in qPts.enumerated() {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: pt.0, y: pt.1, color: idx == shimmerIdx ? qHi : qColor)
                }
            } else if state == .done {
                let gold = NSColor(calibratedRed: 1.0, green: 0.85, blue: 0.35, alpha: 1).cgColor
                if Int(phase * 4.0) % 2 == 0 {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 1, color: gold)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: 20, y: 2, color: gold)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 2, color: gold)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: 22, y: 2, color: gold)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 3, color: gold)
                } else {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 2, color: gold)
                }
            } else if state == .error {
                let red = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.45, alpha: 1).cgColor
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 1, color: red)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 2, color: red)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: 21, y: 4, color: red)
            } else if isMusicPlaying {
                let noteBob = sin(phase * 5.8) > 0.0 ? 0 : 1
                let noteCol = Self.propColors["N"]!
                let noteHi = Self.propColors["Q"]!
                let notePts: [(Int, Int)] = [
                    (21, 0 + noteBob), (22, 0 + noteBob), (23, 1 + noteBob),
                    (21, 1 + noteBob), (21, 2 + noteBob), (21, 3 + noteBob),
                    (20, 3 + noteBob), (20, 4 + noteBob), (21, 4 + noteBob),
                ]
                for (idx, pt) in notePts.enumerated() {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: pt.0, y: pt.1, color: idx == 0 ? noteHi : noteCol)
                }
            }
        }

        // Floating multi-heart & sparkle particles from petting / breed greeting!
        for h in floatingHearts where h.age >= 0 {
            let u = CGFloat(h.age / h.duration)
            let alpha = u < 0.15 ? (u / 0.15) : max(0, 1.0 - (u - 0.15) / 0.85)
            let rise = u * 4.2
            let sway = sin(h.age * h.swayFreq) * Double(h.swayAmp)
            let hx = max(0, min(21, Int((CGFloat(h.baseX) + CGFloat(sway)).rounded())))
            let hy = max(0, Int((h.startY - rise).rounded()))

            if h.isSparkle {
                let gold = NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.42, alpha: alpha).cgColor
                let pts = [(1, 0), (0, 1), (1, 1), (2, 1), (1, 2)]
                for (dx, dy) in pts {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: hx + dx, y: hy + dy, color: gold)
                }
            } else {
                let pink = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.64, alpha: alpha).cgColor
                let hi = NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.86, alpha: alpha).cgColor
                let shape = [(0, 0), (2, 0), (0, 1), (1, 1), (2, 1), (1, 2)]
                for (idx, pt) in shape.enumerated() {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: hx + pt.0, y: hy + pt.1, color: idx == 0 ? hi : pink)
                }
            }
        }

        ctx.restoreGState()
    }

    private func drawPixelMouth(
        _ ctx: CGContext,
        ox: CGFloat,
        oy: CGFloat,
        px: CGFloat,
        spec: CatBreed.VisualSpec,
        noseLeftX nl: Int,
        y: Int,
        isPettingHappy: Bool
    ) {
        let mouth = spec.mouth
        let pink = spec.tongue

        if state == .done || isPettingHappy {
            // Joyful open pink meow smile!
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 3, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y + 1, color: pink)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y + 1, color: pink)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
            return
        }

        if state == .error {
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y + 1, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
            drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
            return
        }

        // Classic cozy Neko-Atsume `ω` cat smile
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 2, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 1, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 3, y: y, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl - 1, y: y + 1, color: mouth)
        drawPixel(ctx, ox: ox, oy: oy, px: px, x: nl + 2, y: y + 1, color: mouth)
    }

    private static let pixelEyeSclera: [String] = [
        ".EEEEEE.",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        ".EEEEEE.",
    ]

    private static let pixelEyeIrisNormal: [String] = [
        ".IIII.",
        "IWWPPI",
        "IWWPPI",
        "IIPPPI",
        "IIPPPI",
        "ILLLWI",
        ".LLLL.",
    ]

    // Slightly dilated dark pixel pupil when excited (working or listening to music!)
    private static let pixelEyeIrisExcited: [String] = [
        ".IIII.",
        "IWWPPI",
        "IWWPPI",
        "IPPPPI",
        "IPPPPI",
        "ILLLWI",
        ".LLLL.",
    ]

    private func drawJewelEyes(
        _ ctx: CGContext,
        ox: CGFloat,
        oy: CGFloat,
        px: CGFloat,
        spec: CatBreed.VisualSpec,
        reveal: CGFloat,
        isPettingHappy: Bool
    ) {
        let eyes = [(x: 5, y: 8), (x: 13, y: 8)]
        let eyeWhite = Self.propColors["E"]!

        // Joyful `^ ^` pixel smiling eyes on `.done` OR when being petted!
        if state == .done || isPettingHappy {
            for o in eyes {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x, y: o.y + 2, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 1, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 1, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 3, y: o.y + 2, color: spec.eyeLine)
            }
            return
        }

        // Crisp `> <` pixel startled eyes on `.error`
        if state == .error {
            for (idx, o) in eyes.enumerated() {
                if idx == 0 {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 1, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 2, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 3, color: spec.eyeLine)
                } else {
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 1, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 2, color: spec.eyeLine)
                    drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 3, color: spec.eyeLine)
                }
            }
            return
        }

        // Cozy peaceful closed eyes (`︶ ︶` pixel sleeping lash) when resting in low-power nap!
        if sleepLidProgress >= 0.92 {
            for o in eyes {
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x, y: o.y + 2, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 1, y: o.y + 3, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 2, y: o.y + 3, color: spec.eyeLine)
                drawPixel(ctx, ox: ox, oy: oy, px: px, x: o.x + 3, y: o.y + 2, color: spec.eyeLine)
            }
            return
        }

        // 100% pure zero-antialiasing pixel-art eyes on an 8×8 sub-pixel grid (sub = 0.5 art px = 2pt = 4 Retina px).
        // Zero smooth vector curves, zero anti-aliased blur — razor-sharp GBA/Stardew pixel craft!
        let sub = px * 0.5
        let effectiveGazeX = gazeX
        let effectiveGazeY: CGFloat = state == .thinking ? min(1.0, gazeY + 0.30) : gazeY
        let irisGrid = (state == .working || isMusicPlaying) ? Self.pixelEyeIrisExcited : Self.pixelEyeIrisNormal

        // Quantize iris gaze offset strictly to integer 1pt (0.5 sub-pixel) steps -> fluid tracking, razor-sharp edges!
        let irisShiftX = ((effectiveGazeX + 1.0) * sub).rounded() // 0..2*sub (0..4pt)
        let irisShiftY = ((1.0 - effectiveGazeY) * 0.5 * sub).rounded() // 0..1*sub (0..2pt)
        let effectiveLid = max(blinkProgress, sleepLidProgress)
        let blinkRows = Int((effectiveLid * 8.0).rounded())

        for o in eyes {
            let sx = ox + CGFloat(o.x) * px
            let sy = oy + CGFloat(o.y) * px

            // 1. Crisp 8×8 pixel-rounded white sclera
            ctx.setFillColor(eyeWhite)
            for (ry, row) in Self.pixelEyeSclera.enumerated() {
                for (cx, ch) in row.enumerated() where ch == "E" {
                    ctx.fill(CGRect(x: sx + CGFloat(cx) * sub, y: sy + CGFloat(ry) * sub, width: sub, height: sub))
                }
            }

            // 2. Crisp 6×7 breed-colored pixel iris + lower crescent glow + dark pixel pupil + dual pixel sparkles
            for (ry, row) in irisGrid.enumerated() {
                for (cx, ch) in row.enumerated() {
                    let col: CGColor
                    switch ch {
                    case "I": col = spec.iris
                    case "L": col = spec.irisLight
                    case "P": col = spec.pupil
                    case "W": col = eyeWhite
                    default: continue
                    }
                    ctx.setFillColor(col)
                    ctx.fill(CGRect(
                        x: sx + irisShiftX + CGFloat(cx) * sub,
                        y: sy + irisShiftY + CGFloat(ry) * sub,
                        width: sub,
                        height: sub
                    ))
                }
            }

            // 3. Stepped pixel eyelid curtain when blinking (strictly aligned to the 8×8 pixel grid!)
            if blinkRows > 0 {
                let clampedRows = min(8, blinkRows)
                for ry in 0..<clampedRows {
                    let rowCol = (ry == clampedRows - 1) ? spec.eyeLine : spec.lidColor
                    ctx.setFillColor(rowCol)
                    for (cx, ch) in Self.pixelEyeSclera[ry].enumerated() where ch == "E" {
                        ctx.fill(CGRect(x: sx + CGFloat(cx) * sub, y: sy + CGFloat(ry) * sub, width: sub, height: sub))
                    }
                }
            }
        }
    }

    /// Draws a borderless miniature pixel-art AI logo hairpin (true 4-quarter-circle 4-color Google Gemini
    /// sparkle or refined 15×15 white-filled black OpenAI 6-petal blossom) clipped onto the cat's left temple/face
    /// with a diagonal 45° silver hairpin clasp anchor.
    private func drawAgentHairpin(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, px: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setShouldAntialias(false)

        // 1pt logical pixel unit (= 2×2 Retina pixels on canonical 96×84 cat rig)
        let u: CGFloat = max(1.0, floor(px * 0.25))

        // Nestled cleanly on the cat's left temple/upper face (clear of the left eye at y = 32pt)
        let anchorX = floor(ox + 2.00 * px) // 8pt (aligned cleanly with left head contour)
        let anchorY = floor(oy + 4.00 * px) // 16pt

        func fillP(_ baseX: CGFloat, _ baseY: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rw: CGFloat, _ rh: CGFloat, _ c: CGColor) {
            ctx.setFillColor(c)
            ctx.fill(CGRect(x: baseX + rx * u, y: baseY + ry * u, width: rw * u, height: rh * u))
        }

        switch activeSource {
        case .antigravity:
            // Authentic 15×15 Google Gemini concave 4-point sparkle (true 4-quarter-circle SVG curve,
            // smooth saturated 4-color Google gradient with zero muddy center and zero icon box!)
            let gx = anchorX + 0 * u
            let gy = anchorY + 0 * u
            let gemMask: [String] = [
                ".......1.......",
                ".......1.......",
                "......111......",
                "......111......",
                ".....11111.....",
                "....1111111....",
                "..11111111111..",
                "111111111111111",
                "..11111111111..",
                "....1111111....",
                ".....11111.....",
                "......111......",
                "......111......",
                ".......1.......",
                ".......1.......",
            ]
            let shadowCol = NSColor(calibratedWhite: 0.0, alpha: 0.34).cgColor
            for (r, row) in gemMask.enumerated() {
                for (c, ch) in row.enumerated() where ch == "1" {
                    fillP(gx, gy, CGFloat(c + 1), CGFloat(r + 1), 1, 1, shadowCol)
                }
            }
            let stops: [(Double, (Double, Double, Double))] = [
                (-180.0, (251, 188,   4)), // Google Yellow (left)
                (-135.0, (245, 130,  22)), // Warm Orange bridge
                ( -90.0, (234,  67,  53)), // Google Red (top)
                ( -45.0, (124, 108, 240)), // Vivid Indigo-Blue bridge
                (   0.0, ( 66, 133, 244)), // Google Blue (right)
                (  45.0, ( 50, 152, 236)), // Sky Blue bridge
                (  90.0, ( 52, 168,  83)), // Google Green (bottom)
                ( 135.0, (148, 186,  38)), // Fresh Lime bridge
                ( 180.0, (251, 188,   4)), // Google Yellow (left)
            ]
            let half = 7.5
            for (r, row) in gemMask.enumerated() {
                for (c, ch) in row.enumerated() where ch == "1" {
                    let nx = (Double(c) + 0.5 - half) / half
                    let ny = (Double(r) + 0.5 - half) / half
                    let ang = atan2(ny, nx) * 180.0 / .pi
                    var rgb: (Double, Double, Double) = (66, 133, 244)
                    for i in 0..<(stops.count - 1) {
                        let (a0, c0) = stops[i]
                        let (a1, c1) = stops[i + 1]
                        if ang >= a0 && ang <= a1 {
                            let t = (ang - a0) / (a1 - a0)
                            rgb = (
                                c0.0 * (1 - t) + c1.0 * t,
                                c0.1 * (1 - t) + c1.1 * t,
                                c0.2 * (1 - t) + c1.2 * t
                            )
                            break
                        }
                    }
                    // Luminous Google Blue center sheen so colors stay vivid with zero mud
                    let dist = hypot(nx, ny)
                    if dist < 0.42 {
                        let w = (1.0 - dist / 0.42) * 0.72
                        rgb = (
                            rgb.0 * (1 - w) + 76.0 * w,
                            rgb.1 * (1 - w) + 146.0 * w,
                            rgb.2 * (1 - w) + 255.0 * w
                        )
                    }
                    let col = NSColor(
                        calibratedRed: CGFloat(rgb.0 / 255.0),
                        green: CGFloat(rgb.1 / 255.0),
                        blue: CGFloat(rgb.2 / 255.0),
                        alpha: 1.0
                    ).cgColor
                    fillP(gx, gy, CGFloat(c), CGFloat(r), 1, 1, col)
                }
            }

        case .codex:
            // Refined 15×15 borderless OpenAI / ChatGPT 6-petal interwoven blossom:
            // ZERO outer square icon box, crisp pure-white interior fill inside the black petals!
            let cx = anchorX + 0 * u
            let cy = anchorY + 0 * u
            let gptGrid: [String] = [
                ".....###.......",
                "....#WWW####...",
                "...#WW##WWWW#..",
                ".###W##WW#WWW#.",
                "##W#W#W#####W#.",
                "#WW#W####WWW##.",
                "#WW#W#WWW##WW##",
                "#WW#W#WWW#W#WW#",
                "##WW##WWW#W#WW#",
                ".##WWW####W#WW#",
                ".#W#####W#W#W##",
                ".#WWW#WW##W###.",
                "..#WWWW##WW#...",
                "...####WWW#....",
                ".......###.....",
            ]
            let ink   = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 1).cgColor
            let white = NSColor(calibratedWhite: 0.99, alpha: 1.0).cgColor
            let drop  = NSColor(calibratedWhite: 0.0, alpha: 0.30).cgColor
            for (r, row) in gptGrid.enumerated() {
                for (c, ch) in row.enumerated() where ch != "." {
                    fillP(cx, cy, CGFloat(c + 1), CGFloat(r + 1), 1, 1, drop)
                }
            }
            for (r, row) in gptGrid.enumerated() {
                for (c, ch) in row.enumerated() {
                    if ch == "#" {
                        fillP(cx, cy, CGFloat(c), CGFloat(r), 1, 1, ink)
                    } else if ch == "W" {
                        fillP(cx, cy, CGFloat(c), CGFloat(r), 1, 1, white)
                    }
                }
            }
        }

        ctx.restoreGState()
    }

    private func drawPixel(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, px: CGFloat, x: Int, y: Int, color: CGColor) {
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: px, height: px))
    }
}

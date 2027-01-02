import AppKit
import CoreGraphics

/// Photorealistic dark optical FaceTime HD camera lens + subtle unlit ambient sensor pinhole
/// centered inside the virtual MacBook notch.
/// - On a physical notched MacBook display, this sits entirely behind the dead camera bezel glass.
/// - In macOS screenshots, screen recordings, and non-notched external monitors, it renders a
///   lifelike multi-coated sapphire optical lens centered in the seamless black notch.
/// - 100% mouse-transparent (`hitTest` returns `nil`).
final class NotchCameraLensView: NSView {
    var barHeight: CGFloat = 37.0 {
        didSet {
            if abs(barHeight - oldValue) > 0.25 {
                needsDisplay = true
            }
        }
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    /// Scales lens outer bezel diameter cleanly from 13pt on notched MacBook menu bars (>= 32pt)
    /// down to 10pt on standard 24pt external display menu bars.
    static func lensDiameter(forBarHeight barHeight: CGFloat) -> CGFloat {
        min(13.0, max(9.5, floor(barHeight * 0.42)))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let d = Self.lensDiameter(forBarHeight: barHeight)
        let r = d * 0.5
        let cx = bounds.midX
        let cy = bounds.midY
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        // 1. Machined dark-obsidian bezel housing ring (Ø d)
        let housingRect = CGRect(x: cx - r, y: cy - r, width: d, height: d)
        if let housingGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor(calibratedRed: 0.145, green: 0.158, blue: 0.195, alpha: 1.0).cgColor,
                NSColor(calibratedRed: 0.075, green: 0.082, blue: 0.105, alpha: 1.0).cgColor,
                NSColor(calibratedRed: 0.032, green: 0.035, blue: 0.048, alpha: 1.0).cgColor,
            ] as CFArray,
            locations: [0.0, 0.62, 1.0]
        ) {
            ctx.saveGState()
            ctx.addEllipse(in: housingRect)
            ctx.clip()
            ctx.drawLinearGradient(
                housingGrad,
                start: CGPoint(x: cx - r, y: cy + r),
                end: CGPoint(x: cx + r, y: cy - r),
                options: []
            )
            ctx.restoreGState()
        }
        // Whisper-fine metallic top-left rim bevel
        ctx.setStrokeColor(NSColor(calibratedRed: 0.24, green: 0.26, blue: 0.32, alpha: 0.55).cgColor)
        ctx.setLineWidth(0.5)
        ctx.strokeEllipse(in: housingRect.insetBy(dx: 0.25, dy: 0.25))

        // 2. Recessed matte optical barrel well (Ø 0.78 * d)
        let barrelR = r * 0.78
        let barrelRect = CGRect(x: cx - barrelR, y: cy - barrelR, width: barrelR * 2, height: barrelR * 2)
        if let barrelGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor(calibratedRed: 0.025, green: 0.028, blue: 0.040, alpha: 1.0).cgColor,
                NSColor(calibratedRed: 0.070, green: 0.080, blue: 0.112, alpha: 1.0).cgColor,
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.saveGState()
            ctx.addEllipse(in: barrelRect)
            ctx.clip()
            ctx.drawRadialGradient(
                barrelGrad,
                startCenter: CGPoint(x: cx, y: cy),
                startRadius: 0,
                endCenter: CGPoint(x: cx, y: cy),
                endRadius: barrelR,
                options: []
            )
            ctx.restoreGState()
        }

        // 3. Multi-coated sapphire front glass element (Ø 0.60 * d) with blue/teal/violet AR coating sheen
        let glassR = r * 0.60
        let glassRect = CGRect(x: cx - glassR, y: cy - glassR, width: glassR * 2, height: glassR * 2)
        if let glassGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor(calibratedRed: 0.14, green: 0.32, blue: 0.62, alpha: 0.94).cgColor,
                NSColor(calibratedRed: 0.10, green: 0.23, blue: 0.36, alpha: 0.96).cgColor,
                NSColor(calibratedRed: 0.15, green: 0.10, blue: 0.30, alpha: 0.98).cgColor,
                NSColor(calibratedRed: 0.02, green: 0.03, blue: 0.05, alpha: 1.00).cgColor,
            ] as CFArray,
            locations: [0.0, 0.36, 0.72, 1.0]
        ) {
            ctx.saveGState()
            ctx.addEllipse(in: glassRect)
            ctx.clip()
            ctx.drawRadialGradient(
                glassGrad,
                startCenter: CGPoint(x: cx - glassR * 0.28, y: cy + glassR * 0.30),
                startRadius: 0.2,
                endCenter: CGPoint(x: cx + glassR * 0.10, y: cy - glassR * 0.10),
                endRadius: glassR * 1.12,
                options: [.drawsAfterEndLocation]
            )

            // 4. Jet-black inner optical aperture core (Ø 0.27 * d)
            let pupilR = r * 0.27
            let pupilRect = CGRect(x: cx - pupilR, y: cy - pupilR, width: pupilR * 2, height: pupilR * 2)
            ctx.setFillColor(NSColor(calibratedRed: 0.008, green: 0.010, blue: 0.020, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: pupilRect)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.28, green: 0.52, blue: 0.86, alpha: 0.42).cgColor)
            ctx.setLineWidth(0.55)
            ctx.strokeEllipse(in: pupilRect)

            // 5a. Upper-left curved cyan-blue anti-reflective coating arc
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.44, green: 0.74, blue: 1.00, alpha: 0.56).cgColor)
            ctx.setLineWidth(max(0.75, d * 0.075))
            ctx.addArc(
                center: CGPoint(x: cx, y: cy),
                radius: glassR * 0.72,
                startAngle: CGFloat.pi * 0.62,
                endAngle: CGFloat.pi * 0.94,
                clockwise: false
            )
            ctx.strokePath()

            // 5b. Lower-right subtle internal emerald-teal bounce reflection
            ctx.setStrokeColor(NSColor(calibratedRed: 0.24, green: 0.78, blue: 0.66, alpha: 0.36).cgColor)
            ctx.setLineWidth(max(0.65, d * 0.06))
            ctx.addArc(
                center: CGPoint(x: cx, y: cy),
                radius: glassR * 0.66,
                startAngle: -CGFloat.pi * 0.32,
                endAngle: -CGFloat.pi * 0.06,
                clockwise: false
            )
            ctx.strokePath()

            // 5c. Crisp upper-left glass specular highlight + faint lower-right counter-glint
            ctx.saveGState()
            ctx.translateBy(x: cx - glassR * 0.42, y: cy + glassR * 0.42)
            ctx.rotate(by: -0.55)
            ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.82).cgColor)
            let specW = max(1.1, d * 0.125)
            let specH = max(0.8, d * 0.085)
            ctx.fillEllipse(in: CGRect(x: -specW * 0.5, y: -specH * 0.5, width: specW, height: specH))
            ctx.restoreGState()

            let subGlintR = max(0.45, d * 0.042)
            ctx.setFillColor(NSColor(calibratedRed: 0.60, green: 0.82, blue: 1.0, alpha: 0.38).cgColor)
            ctx.fillEllipse(in: CGRect(
                x: cx + glassR * 0.34 - subGlintR,
                y: cy - glassR * 0.34 - subGlintR,
                width: subGlintR * 2,
                height: subGlintR * 2
            ))

            ctx.restoreGState() // end glass clip
        }

        // 6. Subtle unlit ambient/camera LED pinhole to the right (strictly neutral dark slate — never bright green!)
        let sensorX = cx + max(11.0, d)
        let sensorR: CGFloat = 1.25
        let sensorRect = CGRect(x: sensorX - sensorR, y: cy - sensorR, width: sensorR * 2, height: sensorR * 2)
        ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: sensorRect)
        ctx.setFillColor(NSColor(calibratedRed: 0.03, green: 0.035, blue: 0.045, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: sensorRect.insetBy(dx: 0.45, dy: 0.45))
        ctx.setStrokeColor(NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.21, alpha: 0.55).cgColor)
        ctx.setLineWidth(0.4)
        ctx.strokeEllipse(in: sensorRect)

        ctx.restoreGState()
    }
}

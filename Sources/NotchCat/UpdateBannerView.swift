import AppKit
import QuartzCore

/// Stardew-Valley-styled warm wood & parchment pixel dialog update banner
/// embedded inside the pure `#000000` expanded notch card.
/// Exposes explicit hover/hit-test hooks required by the non-activating `NotchPanel`.
final class UpdateBannerView: NSView {
    var onPrimaryAction: (() -> Void)?
    var onSecondaryAction: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let boxView = StardewBoxView()
    private let iconView = NSImageView()
    private let messageLabel = NSTextField(labelWithString: "")
    private let progressTrack = PixelProgressBar()
    private let primaryButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let secondaryButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let dismissButton = AnimatedPillButton(title: "", target: nil, action: nil)

    private var showsProgress = false

    var interactiveButtons: [NSView] {
        [primaryButton, secondaryButton, dismissButton]
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupSubviews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupSubviews() {
        boxView.compact = true
        boxView.showRivets = true

        iconView.imageScaling = .scaleNone
        iconView.wantsLayer = true
        iconView.layer?.magnificationFilter = .nearest
        iconView.layer?.minificationFilter = .nearest

        PixelFont.registerIfNeeded()
        messageLabel.font = PixelFont.ofSize(12)
        messageLabel.textColor = StardewTheme.ink
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.maximumNumberOfLines = 1
        messageLabel.usesSingleLineMode = true
        messageLabel.cell?.truncatesLastVisibleLine = true

        progressTrack.isHidden = true

        configureButton(primaryButton, style: .primary)
        primaryButton.target = self
        primaryButton.action = #selector(handlePrimary)

        configureButton(secondaryButton, style: .secondary)
        secondaryButton.target = self
        secondaryButton.action = #selector(handleSecondary)

        configureButton(dismissButton, style: .ghost)
        dismissButton.pixelIcon = .close
        dismissButton.pixelIconSize = 1.0
        dismissButton.target = self
        dismissButton.action = #selector(handleDismiss)

        addSubview(boxView)
        addSubview(iconView)
        addSubview(messageLabel)
        addSubview(progressTrack)
        addSubview(primaryButton)
        addSubview(secondaryButton)
        addSubview(dismissButton)
    }

    private func configureButton(_ button: AnimatedPillButton, style: AnimatedPillButton.PixelStyle) {
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.font = PixelFont.ofSize(12)
        button.pixelStyle = style
        button.hoverScale = 1.04
        button.pressScale = 0.94
        button.layer?.backgroundColor = NSColor.clear.cgColor
    }

    func apply(state: UpdateState, relocateNote: String? = nil) {
        showsProgress = false
        primaryButton.isHidden = true
        primaryButton.isEnabled = true
        secondaryButton.isHidden = true
        secondaryButton.isEnabled = true
        dismissButton.isHidden = true
        dismissButton.isEnabled = true

        // Default warm wood & parchment box
        boxView.fillColor = StardewTheme.parchment
        boxView.highlightColor = StardewTheme.parchmentHi
        boxView.shadeColor = StardewTheme.parchmentLo
        boxView.borderColor = StardewTheme.woodMid
        boxView.borderHighlight = StardewTheme.woodLight
        boxView.borderShadow = StardewTheme.woodShadow
        messageLabel.textColor = StardewTheme.ink

        switch state {
        case .idle:
            messageLabel.stringValue = ""
        case .checking(let manual):
            iconView.image = StardewTheme.PixelIcon.star.image(pixelSize: 1.5, primary: StardewTheme.woodDark, accent: StardewTheme.rivetMid)
            messageLabel.stringValue = manual ? "正在检查更新…" : ""
        case .upToDate(let version):
            iconView.image = StardewTheme.PixelIcon.check.image(pixelSize: 1.5, primary: StardewTheme.greenLeaf, accent: StardewTheme.greenLeafHi)
            messageLabel.stringValue = "已是最新 (v\(version))"
        case .available(let manifest, _):
            iconView.image = StardewTheme.PixelIcon.download.image(pixelSize: 1.5, primary: StardewTheme.woodDark, accent: StardewTheme.rivetMid)
            if let note = relocateNote {
                messageLabel.stringValue = "新版本 \(manifest.tag) · \(note)"
            } else {
                messageLabel.stringValue = "发现新版本 \(manifest.tag)"
            }
            primaryButton.title = "更新"
            primaryButton.pixelStyle = .primary
            primaryButton.isHidden = false
            dismissButton.isHidden = false
        case .downloading(let manifest, let progress):
            showsProgress = true
            let clamped = max(0, min(1, progress))
            progressTrack.progress = clamped
            let pct = Int((clamped * 100.0).rounded())
            iconView.image = StardewTheme.PixelIcon.download.image(pixelSize: 1.5, primary: StardewTheme.ink)
            messageLabel.stringValue = "下载 \(manifest.tag) \(pct)%"
            primaryButton.title = "取消"
            primaryButton.pixelStyle = .secondary
            primaryButton.isHidden = false
        case .verifying(let manifest):
            iconView.image = StardewTheme.PixelIcon.star.image(pixelSize: 1.5, primary: StardewTheme.woodDark, accent: StardewTheme.rivetMid)
            messageLabel.stringValue = "校验 \(manifest.tag) 中…"
            primaryButton.title = "取消"
            primaryButton.pixelStyle = .secondary
            primaryButton.isHidden = false
        case .installing(let manifest):
            iconView.image = StardewTheme.PixelIcon.check.image(pixelSize: 1.5, primary: StardewTheme.greenLeaf)
            messageLabel.stringValue = "准备重启至 \(manifest.tag)…"
        case .manualRequired(let manifest, let reason):
            iconView.image = StardewTheme.PixelIcon.warning.image(pixelSize: 1.5, primary: StardewTheme.woodDark, accent: StardewTheme.rivetMid)
            messageLabel.stringValue = manifest.map { "发现 \($0.tag) · 需手动更新" } ?? reason
            primaryButton.title = "发布页"
            primaryButton.pixelStyle = .primary
            primaryButton.isHidden = false
            dismissButton.isHidden = false
        case .failed(let message, _):
            boxView.fillColor = StardewTheme.roseBg
            boxView.highlightColor = NSColor(calibratedRed: 0.99, green: 0.91, blue: 0.88, alpha: 1.0)
            boxView.shadeColor = NSColor(calibratedRed: 0.84, green: 0.68, blue: 0.63, alpha: 1.0)
            boxView.borderColor = StardewTheme.roseBorder
            boxView.borderHighlight = NSColor(calibratedRed: 0.92, green: 0.58, blue: 0.52, alpha: 1.0)
            boxView.borderShadow = StardewTheme.roseInk
            messageLabel.textColor = StardewTheme.roseInk
            iconView.image = StardewTheme.PixelIcon.error.image(pixelSize: 1.5, primary: StardewTheme.roseInk)
            messageLabel.stringValue = message
            primaryButton.title = "重试"
            primaryButton.pixelStyle = .primary
            primaryButton.isHidden = false
            secondaryButton.title = "发布页"
            secondaryButton.pixelStyle = .secondary
            secondaryButton.isHidden = false
            dismissButton.isHidden = false
        }

        messageLabel.toolTip = messageLabel.stringValue
        progressTrack.isHidden = !showsProgress
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        guard w > 20, h > 10 else { return }

        boxView.frame = bounds

        var rightCursor = w - 6
        if !dismissButton.isHidden {
            let bw: CGFloat = 18
            dismissButton.frame = NSRect(x: rightCursor - bw, y: floor((h - 18) / 2), width: bw, height: 18)
            rightCursor -= (bw + 3)
        }
        if !secondaryButton.isHidden {
            let bw: CGFloat = 52
            secondaryButton.frame = NSRect(x: rightCursor - bw, y: floor((h - 20) / 2), width: bw, height: 20)
            rightCursor -= (bw + 4)
        }
        if !primaryButton.isHidden {
            let bw: CGFloat = primaryButton.title.count >= 3 ? 52 : 42
            primaryButton.frame = NSRect(x: rightCursor - bw, y: floor((h - 20) / 2), width: bw, height: 20)
            rightCursor -= (bw + 6)
        }

        let iconY: CGFloat = floor((h - 12) / 2)
        iconView.frame = NSRect(x: 8, y: iconY, width: 12, height: 12)

        let labelX: CGFloat = 24
        let labelW = max(20, rightCursor - labelX)
        if showsProgress {
            messageLabel.frame = NSRect(x: labelX, y: 11, width: labelW, height: 15)
            progressTrack.frame = NSRect(x: labelX, y: 4, width: labelW, height: 5)
        } else {
            messageLabel.frame = NSRect(x: labelX, y: floor((h - 15) / 2), width: labelW, height: 15)
        }
    }

    func updateHover(pointInPanel: NSPoint, active: Bool) {
        guard active, !isHidden else {
            primaryButton.setHovered(false)
            secondaryButton.setHovered(false)
            dismissButton.setHovered(false)
            return
        }
        primaryButton.setHovered(!primaryButton.isHidden && primaryButton.bounds.contains(primaryButton.convert(pointInPanel, from: nil)))
        secondaryButton.setHovered(!secondaryButton.isHidden && secondaryButton.bounds.contains(secondaryButton.convert(pointInPanel, from: nil)))
        dismissButton.setHovered(!dismissButton.isHidden && dismissButton.bounds.contains(dismissButton.convert(pointInPanel, from: nil)))
    }

    func resetVisualState() {
        primaryButton.resetVisualState()
        secondaryButton.resetVisualState()
        dismissButton.resetVisualState()
    }

    @objc private func handlePrimary() { onPrimaryAction?() }
    @objc private func handleSecondary() { onSecondaryAction?() }
    @objc private func handleDismiss() { onDismiss?() }
}

/// Chunky stepped pixel progress bar in Stardew warm gold & ink outline.
private final class PixelProgressBar: NSView {
    var progress: Double = 0 { didSet { needsDisplay = true } }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        let w = floor(bounds.width)
        let h = floor(bounds.height)
        guard w >= 4, h >= 4 else {
            ctx.restoreGState()
            return
        }
        ctx.setFillColor(StardewTheme.ink.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(StardewTheme.parchmentLo.cgColor)
        ctx.fill(CGRect(x: 1, y: 1, width: w - 2, height: h - 2))

        let clamped = max(0.0, min(1.0, progress))
        if clamped > 0.001 {
            let fillW = max(1, floor((w - 2) * CGFloat(clamped)))
            ctx.setFillColor(StardewTheme.goldFill.cgColor)
            ctx.fill(CGRect(x: 1, y: 1, width: fillW, height: h - 2))
            if h >= 4 {
                ctx.setFillColor(StardewTheme.goldHi.cgColor)
                ctx.fill(CGRect(x: 1, y: h - 2, width: fillW, height: 1))
            }
        }
        ctx.restoreGState()
    }
}

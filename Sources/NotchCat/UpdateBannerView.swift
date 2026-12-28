import AppKit
import QuartzCore

/// Segmented dark-pixel progress bar (matches the pixel block vocabulary of the volume bar).
private final class PixelSegmentProgressBar: NSView {
    var progress: Double = 0 {
        didSet {
            if abs(progress - oldValue) > 0.001 { needsDisplay = true }
        }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(false)

        let w = floor(bounds.width)
        let h = floor(bounds.height)
        guard w >= 12, h >= 4 else {
            ctx.restoreGState()
            return
        }

        // Dark recessed pixel slot
        ctx.setFillColor(DarkPixelTheme.surfaceBottomLo.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(DarkPixelTheme.border.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: 1))
        ctx.fill(CGRect(x: 0, y: h - 1, width: w, height: 1))

        let innerW = w - 2
        let blockW: CGFloat = 4
        let gap: CGFloat = 1
        let count = max(1, Int((innerW + gap) / (blockW + gap)))
        let filled = Int((max(0, min(1, progress)) * Double(count)).rounded())

        for i in 0..<count {
            let bx = 1 + CGFloat(i) * (blockW + gap)
            guard bx + blockW <= w - 1 else { break }
            if i < filled {
                ctx.setFillColor(DarkPixelTheme.keyPrimaryFill.cgColor)
                ctx.fill(CGRect(x: bx, y: 1, width: blockW, height: max(1, h - 2)))
            } else {
                ctx.setFillColor(DarkPixelTheme.surfaceTopHi.withAlphaComponent(0.5).cgColor)
                ctx.fill(CGRect(x: bx, y: 1, width: blockW, height: max(1, h - 2)))
            }
        }

        ctx.restoreGState()
    }
}

/// Compact dark-pixel update banner embedded inside the expanded notch card.
/// Uses `DarkPixelBoxView`, zero-antialiasing `PixelIconView`, segmented pixel progress bar,
/// and 3D pixel keycap `AnimatedPillButton`s.
final class UpdateBannerView: NSView {
    var onPrimaryAction: (() -> Void)?
    var onSecondaryAction: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let backgroundBox = DarkPixelBoxView()
    private let iconView = PixelIconView()
    private let messageLabel = NSTextField(labelWithString: "")
    private let progressBar = PixelSegmentProgressBar()
    private let primaryButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let secondaryButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let dismissButton = AnimatedPillButton(title: "", target: nil, action: nil)

    private var currentProgress: Double = 0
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
        backgroundBox.pixelRadius = 6
        backgroundBox.showRivets = false

        iconView.pixelSize = 1.5
        iconView.primaryColor = .white

        PixelFont.registerIfNeeded()
        messageLabel.font = PixelFont.ofSize(12)
        messageLabel.textColor = DarkPixelTheme.textPrimary
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.maximumNumberOfLines = 1
        messageLabel.usesSingleLineMode = true
        messageLabel.cell?.truncatesLastVisibleLine = true

        progressBar.isHidden = true

        styleActionButton(primaryButton, primary: true)
        primaryButton.target = self
        primaryButton.action = #selector(handlePrimary)

        styleActionButton(secondaryButton, primary: false)
        secondaryButton.target = self
        secondaryButton.action = #selector(handleSecondary)

        dismissButton.title = ""
        dismissButton.isBordered = false
        dismissButton.wantsLayer = true
        dismissButton.disableDefaultHighlight()
        dismissButton.pixelStyle = .ghost
        dismissButton.pixelIcon = .close
        dismissButton.pixelIconSize = 1.5
        dismissButton.pixelIconColor = DarkPixelTheme.textMuted
        dismissButton.pixelIconHoverColor = .white
        dismissButton.hoverScale = 1.08
        dismissButton.pressScale = 0.90
        dismissButton.target = self
        dismissButton.action = #selector(handleDismiss)

        addSubview(backgroundBox)
        addSubview(iconView)
        addSubview(messageLabel)
        addSubview(progressBar)
        addSubview(primaryButton)
        addSubview(secondaryButton)
        addSubview(dismissButton)
    }

    private func styleActionButton(_ button: AnimatedPillButton, primary: Bool) {
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.font = PixelFont.ofSize(11)
        button.pixelStyle = primary ? .primary : .secondary
        button.hoverScale = 1.04
        button.pressScale = 0.94
        button.hoverLiftY = 0.8
        button.pressDropY = -1.0
    }

    func apply(state: UpdateState, relocateNote: String? = nil) {
        showsProgress = false
        currentProgress = 0
        primaryButton.isHidden = true
        primaryButton.isEnabled = true
        secondaryButton.isHidden = true
        secondaryButton.isEnabled = true
        dismissButton.isHidden = true
        dismissButton.isEnabled = true

        backgroundBox.fillColor = DarkPixelTheme.surface
        backgroundBox.borderColor = DarkPixelTheme.border
        backgroundBox.topHighlightColor = DarkPixelTheme.surfaceTopHi
        backgroundBox.rivetColor = DarkPixelTheme.rivet

        switch state {
        case .idle:
            messageLabel.stringValue = ""
        case .checking(let manual):
            setIcon(.star, color: DarkPixelTheme.textSecondary)
            messageLabel.stringValue = manual ? "正在检查更新…" : ""
        case .upToDate(let version):
            setIcon(.check, color: DarkPixelTheme.okAccent)
            messageLabel.stringValue = "已是最新版本 (v\(version))"
        case .available(let manifest, _):
            setIcon(.download, color: .white)
            backgroundBox.borderColor = DarkPixelTheme.borderActive
            backgroundBox.rivetColor = DarkPixelTheme.rivetActive
            if let note = relocateNote {
                messageLabel.stringValue = "发现 \(manifest.tag) · \(note)"
            } else {
                messageLabel.stringValue = "发现新版本 \(manifest.tag)"
            }
            primaryButton.title = "一键更新"
            styleActionButton(primaryButton, primary: true)
            primaryButton.isHidden = false
            dismissButton.isHidden = false
        case .downloading(let manifest, let progress):
            showsProgress = true
            currentProgress = max(0, min(1, progress))
            progressBar.progress = currentProgress
            let pct = Int((currentProgress * 100.0).rounded())
            setIcon(.download, color: .white)
            backgroundBox.borderColor = DarkPixelTheme.borderActive
            messageLabel.stringValue = "下载 \(manifest.tag) · \(pct)%"
            primaryButton.title = "取消"
            styleActionButton(primaryButton, primary: false)
            primaryButton.isHidden = false
        case .verifying(let manifest):
            setIcon(.check, color: DarkPixelTheme.textSecondary)
            messageLabel.stringValue = "校验 \(manifest.tag) 中…"
            primaryButton.title = "取消"
            styleActionButton(primaryButton, primary: false)
            primaryButton.isHidden = false
        case .installing(let manifest):
            setIcon(.check, color: DarkPixelTheme.okAccent)
            messageLabel.stringValue = "准备重启至 \(manifest.tag)…"
        case .manualRequired(let manifest, let reason):
            setIcon(.warning, color: DarkPixelTheme.warnAccent)
            messageLabel.stringValue = manifest.map { "发现 \($0.tag) · 需手动更新" } ?? reason
            primaryButton.title = "发布页"
            styleActionButton(primaryButton, primary: true)
            primaryButton.isHidden = false
            dismissButton.isHidden = false
        case .failed(let message, _):
            backgroundBox.fillColor = DarkPixelTheme.errorFill
            backgroundBox.borderColor = DarkPixelTheme.errorBorder
            backgroundBox.topHighlightColor = DarkPixelTheme.errorHi
            backgroundBox.rivetColor = DarkPixelTheme.errorBorder
            setIcon(.error, color: DarkPixelTheme.errorAccent)
            messageLabel.stringValue = message
            primaryButton.title = "重试"
            styleActionButton(primaryButton, primary: true)
            primaryButton.isHidden = false
            secondaryButton.title = "发布页"
            styleActionButton(secondaryButton, primary: false)
            secondaryButton.isHidden = false
            dismissButton.isHidden = false
        }

        messageLabel.toolTip = messageLabel.stringValue
        progressBar.isHidden = !showsProgress
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func setIcon(_ icon: StardewTheme.PixelIcon, color: NSColor) {
        iconView.icon = icon
        iconView.primaryColor = color
        iconView.accentColor = color.withAlphaComponent(0.75)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        guard w > 20, h > 10 else { return }

        backgroundBox.frame = bounds

        var rightCursor = w - 6
        if !dismissButton.isHidden {
            let bw: CGFloat = 20
            dismissButton.frame = NSRect(x: rightCursor - bw, y: floor((h - 20) / 2), width: bw, height: 20)
            rightCursor -= (bw + 4)
        }
        if !secondaryButton.isHidden {
            let bw: CGFloat = 46
            secondaryButton.frame = NSRect(x: rightCursor - bw, y: floor((h - 20) / 2), width: bw, height: 20)
            rightCursor -= (bw + 4)
        }
        if !primaryButton.isHidden {
            let bw: CGFloat = primaryButton.title.count <= 2 ? 38 : 58
            primaryButton.frame = NSRect(x: rightCursor - bw, y: floor((h - 20) / 2), width: bw, height: 20)
            rightCursor -= (bw + 6)
        }

        iconView.frame = NSRect(x: 8, y: floor((h - 14) / 2), width: 14, height: 14)
        let textX: CGFloat = 26
        let textW = max(20, rightCursor - textX)
        if showsProgress {
            messageLabel.frame = NSRect(x: textX, y: 12, width: textW, height: 15)
            progressBar.frame = NSRect(x: textX, y: 4, width: textW, height: 5)
            progressBar.progress = currentProgress
        } else {
            messageLabel.frame = NSRect(x: textX, y: floor((h - 15) / 2) - 0.5, width: textW, height: 15)
        }
    }

    func updateHover(pointInPanel: NSPoint, active: Bool) {
        guard active, !isHidden else {
            primaryButton.setHovered(false)
            secondaryButton.setHovered(false)
            dismissButton.setHovered(false)
            return
        }
        for btn in [primaryButton, secondaryButton, dismissButton] {
            if btn.isHidden {
                btn.setHovered(false)
            } else {
                btn.setHovered(btn.bounds.contains(btn.convert(pointInPanel, from: nil)))
            }
        }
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

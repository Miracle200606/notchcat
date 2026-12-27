import AppKit
import QuartzCore

/// Compact pixel-styled update banner embedded inside the expanded notch card.
/// Shares the exact visual vocabulary of `musicBar` (`Fusion Pixel 12px` + `AnimatedPillButton`),
/// and exposes explicit hover/hit-test hooks required by the non-activating `NotchPanel`.
final class UpdateBannerView: NSView {
    var onPrimaryAction: (() -> Void)?
    var onSecondaryAction: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let iconView = NSImageView()
    private let messageLabel = NSTextField(labelWithString: "")
    private let progressTrack = NSView()
    private let progressFill = NSView()
    private let primaryButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let secondaryButton = AnimatedPillButton(title: "", target: nil, action: nil)
    private let dismissButton = AnimatedPillButton(title: "×", target: nil, action: nil)

    private var currentProgress: Double = 0
    private var showsProgress = false

    var interactiveButtons: [NSView] {
        [primaryButton, secondaryButton, dismissButton]
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.09).cgColor
        setupSubviews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupSubviews() {
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = .white

        PixelFont.registerIfNeeded()
        messageLabel.font = PixelFont.ofSize(12)
        messageLabel.textColor = .white
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.maximumNumberOfLines = 1
        messageLabel.usesSingleLineMode = true
        messageLabel.cell?.truncatesLastVisibleLine = true

        progressTrack.wantsLayer = true
        progressTrack.layer?.cornerRadius = 1.5
        progressTrack.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
        progressTrack.isHidden = true

        progressFill.wantsLayer = true
        progressFill.layer?.cornerRadius = 1.5
        progressFill.layer?.backgroundColor = NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor

        styleActionButton(primaryButton, primary: true)
        primaryButton.target = self
        primaryButton.action = #selector(handlePrimary)

        styleActionButton(secondaryButton, primary: false)
        secondaryButton.target = self
        secondaryButton.action = #selector(handleSecondary)

        dismissButton.title = "×"
        dismissButton.isBordered = false
        dismissButton.wantsLayer = true
        dismissButton.disableDefaultHighlight()
        dismissButton.font = PixelFont.ofSize(12)
        dismissButton.contentTintColor = NSColor(calibratedWhite: 0.72, alpha: 1)
        dismissButton.layer?.cornerRadius = 6
        dismissButton.hoverScale = 1.08
        dismissButton.pressScale = 0.90
        dismissButton.baseBgColor = NSColor.clear.cgColor
        dismissButton.hoverBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
        dismissButton.pressBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.28).cgColor
        dismissButton.layer?.backgroundColor = dismissButton.baseBgColor
        dismissButton.target = self
        dismissButton.action = #selector(handleDismiss)

        addSubview(iconView)
        addSubview(messageLabel)
        addSubview(progressTrack)
        progressTrack.addSubview(progressFill)
        addSubview(primaryButton)
        addSubview(secondaryButton)
        addSubview(dismissButton)
    }

    private func styleActionButton(_ button: AnimatedPillButton, primary: Bool) {
        button.isBordered = false
        button.wantsLayer = true
        button.disableDefaultHighlight()
        button.font = PixelFont.ofSize(11)
        button.layer?.cornerRadius = 6
        button.hoverScale = 1.04
        button.pressScale = 0.94
        if primary {
            button.contentTintColor = .black
            button.baseBgColor = NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor
            button.hoverBgColor = NSColor.white.cgColor
            button.pressBgColor = NSColor(calibratedWhite: 0.80, alpha: 1.0).cgColor
        } else {
            button.contentTintColor = NSColor(calibratedWhite: 0.90, alpha: 1.0)
            button.baseBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.15).cgColor
            button.hoverBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.26).cgColor
            button.pressBgColor = NSColor(calibratedWhite: 1.0, alpha: 0.35).cgColor
        }
        button.layer?.backgroundColor = button.baseBgColor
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
        layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.09).cgColor

        switch state {
        case .idle:
            messageLabel.stringValue = ""
        case .checking(let manual):
            setSymbol("arrow.triangle.2.circlepath", tint: NSColor(calibratedWhite: 0.85, alpha: 1))
            messageLabel.stringValue = manual ? "正在检查更新…" : ""
        case .upToDate(let version):
            setSymbol("checkmark.circle.fill", tint: NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.56, alpha: 1))
            messageLabel.stringValue = "已是最新版本 (v\(version))"
        case .available(let manifest, _):
            setSymbol("arrow.down.circle.fill", tint: .white)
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
            let pct = Int((currentProgress * 100.0).rounded())
            setSymbol("arrow.down.circle", tint: .white)
            messageLabel.stringValue = "下载 \(manifest.tag) · \(pct)%"
            primaryButton.title = "取消"
            styleActionButton(primaryButton, primary: false)
            primaryButton.isHidden = false
        case .verifying(let manifest):
            setSymbol("checkmark.shield", tint: NSColor(calibratedWhite: 0.88, alpha: 1))
            messageLabel.stringValue = "校验 \(manifest.tag) 中…"
            primaryButton.title = "取消"
            styleActionButton(primaryButton, primary: false)
            primaryButton.isHidden = false
        case .installing(let manifest):
            setSymbol("arrow.clockwise.circle.fill", tint: NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.56, alpha: 1))
            messageLabel.stringValue = "准备重启至 \(manifest.tag)…"
        case .manualRequired(let manifest, let reason):
            setSymbol("exclamationmark.triangle.fill", tint: NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.34, alpha: 1))
            messageLabel.stringValue = manifest.map { "发现 \($0.tag) · 需手动更新" } ?? reason
            primaryButton.title = "发布页"
            styleActionButton(primaryButton, primary: true)
            primaryButton.isHidden = false
            dismissButton.isHidden = false
        case .failed(let message, let manifest):
            layer?.backgroundColor = NSColor(calibratedRed: 0.92, green: 0.30, blue: 0.28, alpha: 0.20).cgColor
            setSymbol("exclamationmark.circle.fill", tint: NSColor(calibratedRed: 0.98, green: 0.48, blue: 0.45, alpha: 1))
            messageLabel.stringValue = message
            primaryButton.title = "重试"
            styleActionButton(primaryButton, primary: true)
            primaryButton.isHidden = false
            if manifest != nil {
                secondaryButton.title = "发布页"
                styleActionButton(secondaryButton, primary: false)
                secondaryButton.isHidden = false
            }
            dismissButton.isHidden = false
        }

        progressTrack.isHidden = !showsProgress
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func setSymbol(_ name: String, tint: NSColor) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: name, accessibilityDescription: name)?.withSymbolConfiguration(cfg)
        iconView.contentTintColor = tint
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        guard w > 20, h > 10 else { return }

        var rightCursor = w - 6
        if !dismissButton.isHidden {
            let bw: CGFloat = 20
            dismissButton.frame = NSRect(x: rightCursor - bw, y: (h - 20) / 2, width: bw, height: 20)
            rightCursor -= (bw + 4)
        }
        if !secondaryButton.isHidden {
            let bw: CGFloat = 46
            secondaryButton.frame = NSRect(x: rightCursor - bw, y: (h - 20) / 2, width: bw, height: 20)
            rightCursor -= (bw + 4)
        }
        if !primaryButton.isHidden {
            let bw: CGFloat = primaryButton.title.count >= 4 ? 58 : 42
            primaryButton.frame = NSRect(x: rightCursor - bw, y: (h - 20) / 2, width: bw, height: 20)
            rightCursor -= (bw + 6)
        }

        let iconY: CGFloat = showsProgress ? 10 : (h - 14) / 2
        iconView.frame = NSRect(x: 8, y: iconY, width: 14, height: 14)

        let labelX: CGFloat = 26
        let labelW = max(20, rightCursor - labelX)
        let labelY: CGFloat = showsProgress ? 9 : (h - 16) / 2
        messageLabel.frame = NSRect(x: labelX, y: labelY, width: labelW, height: 16)

        if showsProgress {
            let trackW = max(20, rightCursor - labelX)
            progressTrack.frame = NSRect(x: labelX, y: 4, width: trackW, height: 3)
            let fillW = max(2, trackW * CGFloat(currentProgress))
            progressFill.frame = NSRect(x: 0, y: 0, width: fillW, height: 3)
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

    @objc private func handlePrimary() {
        onPrimaryAction?()
    }

    @objc private func handleSecondary() {
        onSecondaryAction?()
    }

    @objc private func handleDismiss() {
        onDismiss?()
    }
}

import Cocoa

/// A compact row: device name (plus room/state) over a single volume slider.
/// This is set as the `view` of an NSMenuItem.
final class DeviceRowView: NSView {

    private(set) var device: Device

    var onVolumeChange: ((Double) -> Void)?
    var onStep: ((Double) -> Void)?
    var onPowerToggle: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let slider = VolumeSlider()
    private let lowButton = NSButton()
    private let highButton = NSButton()
    private let powerButton = NSButton()

    private static let rowWidth: CGFloat = 300
    private static let rowHeight: CGFloat = 68

    init(device: Device) {
        self.device = device
        super.init(frame: NSRect(x: 0, y: 0, width: Self.rowWidth, height: Self.rowHeight))
        buildUI()
        apply(device: device)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.rowWidth, height: Self.rowHeight)
    }

    // MARK: - Layout

    private func buildUI() {
        titleLabel.font = .boldSystemFont(ofSize: 13)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        slider.minValue = 0
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.setAccessibilityRole(.slider)

        configure(lowButton, symbol: "speaker.fill", pointSize: 12,
                  description: "Volume down", action: #selector(lowTapped))
        configure(highButton, symbol: "speaker.wave.3.fill", pointSize: 15,
                  description: "Volume up", action: #selector(highTapped))
        configure(powerButton, symbol: "power", pointSize: 14,
                  description: "Power", action: #selector(powerTapped))

        for v in [titleLabel, statusLabel, lowButton, slider, highButton, powerButton] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),

            statusLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: powerButton.leadingAnchor, constant: -8),

            powerButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            powerButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor, constant: -3),
            powerButton.widthAnchor.constraint(equalToConstant: 22),
            powerButton.heightAnchor.constraint(equalToConstant: 22),

            slider.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            slider.trailingAnchor.constraint(equalTo: highButton.leadingAnchor, constant: -6),
            bottomAnchor.constraint(equalTo: slider.bottomAnchor, constant: 10),

            lowButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            lowButton.centerYAnchor.constraint(equalTo: slider.centerYAnchor),
            lowButton.widthAnchor.constraint(equalToConstant: 20),
            lowButton.heightAnchor.constraint(equalToConstant: 22),

            slider.leadingAnchor.constraint(equalTo: lowButton.trailingAnchor, constant: 6),

            highButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            highButton.centerYAnchor.constraint(equalTo: slider.centerYAnchor),
            highButton.widthAnchor.constraint(equalToConstant: 20),
            highButton.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    private func configure(_ button: NSButton, symbol: String, pointSize: CGFloat,
                           description: String, action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = .secondaryLabelColor
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular))
        button.target = self
        button.action = action
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    // MARK: - State

    func apply(device: Device) {
        self.device = device
        let active = device.isAvailable && device.isOn
        titleLabel.stringValue = device.name
        titleLabel.textColor = active ? .labelColor : .disabledControlTextColor
        var parts = [device.room]
        if !device.isAvailable { parts.append("unavailable") }
        if !device.source.isEmpty { parts.append(device.source) }
        if device.isMuted { parts.append("muted") }
        statusLabel.stringValue = parts.joined(separator: "  ·  ")
        statusLabel.textColor = active ? .secondaryLabelColor : .disabledControlTextColor
        slider.maxValue = device.maxVolume
        slider.doubleValue = device.volume
        slider.isEnabled = device.isAvailable
        slider.alphaValue = active ? 1 : 0.4
        slider.setAccessibilityLabel("Volume for \(device.name)")
        lowButton.isEnabled = device.isAvailable && device.volume > 0
        highButton.isEnabled = device.isAvailable && device.volume < device.maxVolume
        let speakerTint: NSColor = active ? .secondaryLabelColor : .disabledControlTextColor
        lowButton.contentTintColor = speakerTint
        highButton.contentTintColor = speakerTint
        lowButton.alphaValue = active ? (lowButton.isEnabled ? 1 : 0.35) : 1
        highButton.alphaValue = active ? (highButton.isEnabled ? 1 : 0.35) : 1
        powerButton.isEnabled = device.isAvailable
        powerButton.contentTintColor = active ? .labelColor : .disabledControlTextColor
        powerButton.alphaValue = 1
        powerButton.toolTip = device.isOn ? "Turn off \(device.name)" : "Turn on \(device.name)"
        powerButton.setAccessibilityLabel(powerButton.toolTip ?? "Power")
    }

    // MARK: - Actions

    @objc private func sliderMoved(_ sender: VolumeSlider) {
        onVolumeChange?((sender.doubleValue * 2).rounded() / 2)
    }

    @objc private func lowTapped() {
        onStep?(-1)
    }

    @objc private func highTapped() {
        onStep?(1)
    }

    @objc private func powerTapped() {
        onPowerToggle?()
    }
}

/// Accent-tinted slider used inside the menu. `NSSlider` draws an untinted
/// gray track inside menu item views, so this control draws the filled track
/// itself (blue level to the left of the thumb, like System Settings → Sound).
private final class VolumeSlider: NSControl {

    var minValue: Double = 0
    var maxValue: Double = 98
    private var currentValue: Double = 0
    override var doubleValue: Double {
        get { currentValue }
        set {
            currentValue = min(maxValue, max(minValue, newValue))
            needsDisplay = true
        }
    }

    private let knobRadius: CGFloat = 9
    private let trackHeight: CGFloat = 4

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 20)
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        let trackY = bounds.midY - trackHeight / 2
        let trackRect = NSRect(x: 0, y: trackY, width: bounds.width, height: trackHeight)
        NSColor(calibratedWhite: 1, alpha: 0.16).setFill()
        NSBezierPath(roundedRect: trackRect, xRadius: trackHeight / 2, yRadius: trackHeight / 2).fill()

        let span = maxValue - minValue
        let fraction = span > 0 ? CGFloat((doubleValue - minValue) / span) : 0
        let clampedFraction = min(1, max(0, fraction))
        let knobCenterX = knobRadius + clampedFraction * (bounds.width - 2 * knobRadius)

        if knobCenterX > 0 {
            let fillRect = NSRect(x: 0, y: trackY, width: knobCenterX, height: trackHeight)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: fillRect, xRadius: trackHeight / 2, yRadius: trackHeight / 2).fill()
        }

        let knobRect = NSRect(x: knobCenterX - knobRadius, y: bounds.midY - knobRadius,
                              width: knobRadius * 2, height: knobRadius * 2)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knobRect).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        updateValue(with: event, notify: false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        updateValue(with: event, notify: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        updateValue(with: event, notify: true)
    }

    private func updateValue(with event: NSEvent, notify: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        let usableWidth = bounds.width - 2 * knobRadius
        guard usableWidth > 0 else { return }
        let fraction = min(1, max(0, (point.x - knobRadius) / usableWidth))
        let raw = minValue + Double(fraction) * (maxValue - minValue)
        doubleValue = min(maxValue, max(minValue, (raw * 2).rounded() / 2))
        if notify, let action = action {
            _ = sendAction(action, to: target)
        }
    }
}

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
    private let slider = NSSlider()
    private let lowButton = NSButton()
    private let highButton = NSButton()
    private let powerButton = NSButton()

    private static let rowWidth: CGFloat = 300
    private static let rowHeight: CGFloat = 64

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
        slider.isContinuous = false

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
            powerButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor, constant: -1),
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

    @objc private func sliderMoved(_ sender: NSSlider) {
        let newValue = (sender.doubleValue * 2).rounded() / 2
        onVolumeChange?(newValue)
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

import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var devices: [Device] = Device.receivers
    private var rowViews: [String: DeviceRowView] = [:]
    private var refreshTimer: Timer?

    private let refreshItem = NSMenuItem(title: "Refresh", action: #selector(refreshTapped), keyEquivalent: "r")
    private let tokenItem = NSMenuItem(title: "Set Token…", action: #selector(tokenTapped), keyEquivalent: "")
    private let headerItem = NSMenuItem()
    private let headerView = MenuHeaderView()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "speaker.wave.3.fill", accessibilityDescription: "Device volume control")
        }

        menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        headerItem.view = headerView

        refreshItem.target = self
        tokenItem.target = self

        HomeAssistantClient.shared.onDevices = { [weak self] fetched in
            self?.apply(devices: fetched)
        }
        HomeAssistantClient.shared.onStatus = { [weak self] status in
            self?.apply(status: status)
        }
        HomeAssistantClient.shared.onError = { [weak self] message in
            self?.setHeader(status: "error · \(message)")
        }

        setHeader()
        rebuildMenu()
        HomeAssistantClient.shared.start()

        // Safety net alongside the WebSocket state_changed subscription.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.fetchLatest()
        }
    }

    // MARK: - Menu construction

    private func rebuildMenu() {
        menu.removeAllItems()

        menu.addItem(headerItem)
        menu.addItem(.separator())

        rowViews.removeAll()
        for device in devices {
            let row = DeviceRowView(device: device)
            row.onVolumeChange = { [weak self] newValue in
                self?.updateVolume(deviceID: device.id, value: newValue)
            }
            row.onStep = { [weak self] delta in
                self?.stepVolume(deviceID: device.id, delta: delta)
            }
            row.onPowerToggle = { [weak self] in
                self?.togglePower(deviceID: device.id)
            }
            rowViews[device.id] = row

            let item = NSMenuItem()
            item.view = row
            menu.addItem(item)
            menu.addItem(.separator())
        }

        menu.addItem(refreshItem)
        menu.addItem(tokenItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Volume Control", action: #selector(quit), keyEquivalent: "q"))
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        fetchLatest()
    }

    // MARK: - Home Assistant updates

    private func apply(devices fetched: [Device]) {
        devices = fetched
        for device in fetched {
            rowViews[device.id]?.apply(device: device)
        }
        // If the device list itself changed (added/removed zones), rebuild fully.
        if Set(fetched.map(\.id)) != Set(rowViews.keys) {
            rebuildMenu()
        }
        setHeader(status: Self.timeString())
    }

    private func apply(status: HomeAssistantClient.Status) {
        switch status {
        case .noToken, .disconnected, .unauthorized:
            setHeader(status: "disconnected")
        case .connecting:
            setHeader(status: "connecting…")
        case .connected:
            setHeader(status: Self.timeString())
        }
    }

    private func setHeader(status: String? = nil) {
        headerView.setStatus(status)
    }

    private func fetchLatest() {
        HomeAssistantClient.shared.refresh()
    }

    private func updateVolume(deviceID: String, value: Double) {
        if let idx = devices.firstIndex(where: { $0.id == deviceID }) {
            devices[idx].volume = value
        }
        HomeAssistantClient.shared.setVolume(deviceID: deviceID, value: value)
    }

    private func stepVolume(deviceID: String, delta: Double) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        let device = devices[idx]
        let newValue = min(device.maxVolume, max(0, device.volume + delta))
        devices[idx].volume = newValue
        rowViews[deviceID]?.apply(device: devices[idx])
        HomeAssistantClient.shared.setVolume(deviceID: deviceID, value: newValue)
    }

    private func togglePower(deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].isOn.toggle()
        let isOn = devices[idx].isOn
        rowViews[deviceID]?.apply(device: devices[idx])
        if isOn {
            HomeAssistantClient.shared.turnOn(deviceID: deviceID)
        } else {
            HomeAssistantClient.shared.turnOff(deviceID: deviceID)
        }
    }

    // MARK: - Actions

    @objc private func refreshTapped() {
        fetchLatest()
    }

    @objc private func tokenTapped() {
        let alert = NSAlert()
        alert.messageText = "Home Assistant Access Token"
        alert.informativeText = "Paste a long-lived access token from Home Assistant (Profile → Security → Long-lived access tokens)."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = KeychainStore.load() ?? ""
        field.placeholderString = "token"
        alert.accessoryView = field

        if alert.runModal() == .alertFirstButtonReturn {
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                KeychainStore.clear()
            } else {
                KeychainStore.save(value)
            }
            HomeAssistantClient.shared.reconnect()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private static func timeString() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date())
    }
}

/// Non-interactive header label used as an `NSMenuItem` view, so it never
/// gets the menu selection highlight.
private final class MenuHeaderView: NSView {

    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 28))
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setStatus(nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 300, height: 28)
    }

    func setStatus(_ status: String?) {
        let header = NSMutableAttributedString(
            string: "volume control",
            attributes: [
                .font: NSFont.boldSystemFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor
            ]
        )
        if let status = status {
            header.append(NSAttributedString(
                string: "  ·  \(status)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            ))
        }
        label.attributedStringValue = header
    }
}

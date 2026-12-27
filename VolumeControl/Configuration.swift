import Cocoa

struct ReceiverConfig: Codable, Equatable {
    var name: String
    var entityID: String
    var room: String
}

struct AppConfig: Codable, Equatable {
    var websocketURL: String
    var receivers: [ReceiverConfig]
    var volumeMax: Double

    static let `default` = AppConfig(
        websocketURL: "wss://server1.net128.com/lan/ha-01:8124/api/websocket",
        receivers: [
            ReceiverConfig(name: "marantz nr-1509",
                           entityID: "media_player.5_bedroom_2_marantz_nr1509",
                           room: "bedroom 2"),
            ReceiverConfig(name: "denon avr-x1400h",
                           entityID: "media_player.living_room_denon_x1400h",
                           room: "living room")
        ],
        volumeMax: 98
    )
}

enum ConfigStore {
    private static let key = "appConfig"

    static func load() -> AppConfig {
        guard let data = UserDefaults.standard.data(forKey: key),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .default
        }
        return config
    }

    static func save(_ config: AppConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

extension Device {
    static func placeholders(from config: AppConfig) -> [Device] {
        config.receivers.map {
            Device(id: $0.entityID, name: $0.name, room: $0.room, isOn: false, source: "",
                   volume: 0, maxVolume: config.volumeMax, isMuted: false, isAvailable: false)
        }
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ReceiverRowView: NSView {
    let nameField = NSTextField()
    let entityField = NSTextField()
    let roomField = NSTextField()
    var onRemove: (() -> Void)?

    init(receiver: ReceiverConfig) {
        super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 26))
        for field in [nameField, entityField, roomField] {
            field.font = .systemFont(ofSize: 12)
            addSubview(field)
        }
        nameField.frame = NSRect(x: 0, y: 1, width: 130, height: 24)
        entityField.frame = NSRect(x: 138, y: 1, width: 260, height: 24)
        roomField.frame = NSRect(x: 406, y: 1, width: 110, height: 24)
        nameField.placeholderString = "Display name"
        entityField.placeholderString = "media_player.entity_id"
        roomField.placeholderString = "Room"

        nameField.stringValue = receiver.name
        entityField.stringValue = receiver.entityID
        roomField.stringValue = receiver.room

        let removeButton = NSButton(title: "−", target: self, action: #selector(removeTapped))
        removeButton.bezelStyle = .rounded
        removeButton.frame = NSRect(x: 526, y: 0, width: 24, height: 24)
        removeButton.toolTip = "Remove receiver"
        addSubview(removeButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    @objc private func removeTapped() {
        onRemove?()
    }
}

final class ConfigurationController: NSObject, NSWindowDelegate {

    private let window: NSWindow
    private let urlField = NSTextField()
    private let tokenField = NSSecureTextField()
    private let maxVolumeField = NSTextField()
    private let scrollView = NSScrollView()
    private let rowsDocument = FlippedView()
    private let errorLabel = NSTextField(labelWithString: "")
    private var rowViews: [ReceiverRowView] = []
    private let onSave: (AppConfig, String) -> Void

    private static let scrollHeight: CGFloat = 150
    private static let rowHeight: CGFloat = 30

    init(config: AppConfig, token: String, onSave: @escaping (AppConfig, String) -> Void) {
        self.onSave = onSave
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 436),
                          styleMask: [.titled, .closable],
                          backing: .buffered,
                          defer: false)
        super.init()
        window.title = "Volume Control Configuration"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        buildContent(config: config, token: token)
    }

    func runModal() {
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(urlField)
        NSApp.runModal(for: window)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        return false
    }

    private func close() {
        NSApp.stopModal()
        window.orderOut(nil)
    }

    private func buildContent(config: AppConfig, token: String) {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 620, height: 436))
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        urlField.stringValue = config.websocketURL
        tokenField.stringValue = token
        maxVolumeField.stringValue = String(format: "%g", config.volumeMax)

        addLabel("Home Assistant WebSocket URL", to: root, x: 16, y: 18, width: 198)
        place(urlField, in: root, x: 220, y: 14, width: 384, height: 24)
        addLabel("Long-lived access token", to: root, x: 16, y: 50, width: 198)
        place(tokenField, in: root, x: 220, y: 46, width: 384, height: 24)
        addLabel("Volume max (0–100)", to: root, x: 16, y: 82, width: 198)
        place(maxVolumeField, in: root, x: 220, y: 78, width: 70, height: 24)
        addLabel("HA sends volume_level 0–1", to: root, x: 298, y: 84, width: 300,
                 font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

        addSeparator(to: root, y: 112)
        addLabel("Receivers", to: root, x: 16, y: 122, width: 200, font: .boldSystemFont(ofSize: 13))
        let headerFont = NSFont.systemFont(ofSize: 11)
        addLabel("Name", to: root, x: 16, y: 148, width: 130, font: headerFont, color: .secondaryLabelColor)
        addLabel("Entity ID", to: root, x: 154, y: 148, width: 200, font: headerFont, color: .secondaryLabelColor)
        addLabel("Room", to: root, x: 422, y: 148, width: 100, font: headerFont, color: .secondaryLabelColor)

        scrollView.frame = NSRect(x: 16, y: 168, width: 588, height: Self.scrollHeight)
        scrollView.borderType = .bezelBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.documentView = rowsDocument
        root.addSubview(scrollView)

        let addButton = NSButton(title: "Add Receiver", target: self, action: #selector(addReceiverTapped))
        addButton.bezelStyle = .rounded
        addButton.frame = NSRect(x: 16, y: 328, width: 130, height: 26)
        root.addSubview(addButton)
        addLabel("Matched to HA entities by ID, then by name/model", to: root, x: 156, y: 334, width: 420,
                 font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

        addSeparator(to: root, y: 372)

        errorLabel.frame = NSRect(x: 16, y: 392, width: 380, height: 16)
        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.lineBreakMode = .byTruncatingTail
        root.addSubview(errorLabel)

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelTapped))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.frame = NSRect(x: 414, y: 386, width: 90, height: 28)
        root.addSubview(cancelButton)

        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.frame = NSRect(x: 510, y: 386, width: 94, height: 28)
        root.addSubview(saveButton)

        var initialRows = config.receivers
        if initialRows.isEmpty {
            initialRows = [ReceiverConfig(name: "", entityID: "", room: "")]
        }
        for receiver in initialRows {
            appendRow(receiver)
        }
        layoutRows()
    }

    private func addLabel(_ text: String, to root: NSView, x: CGFloat, y: CGFloat, width: CGFloat,
                          font: NSFont = .systemFont(ofSize: 12),
                          color: NSColor = .labelColor) {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: x, y: y, width: width, height: 17)
        root.addSubview(label)
    }

    private func place(_ view: NSView, in root: NSView, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        view.frame = NSRect(x: x, y: y, width: width, height: height)
        root.addSubview(view)
    }

    private func addSeparator(to root: NSView, y: CGFloat) {
        let box = NSBox(frame: NSRect(x: 16, y: y, width: 588, height: 1))
        box.boxType = .separator
        root.addSubview(box)
    }

    private func appendRow(_ receiver: ReceiverConfig) {
        let row = ReceiverRowView(receiver: receiver)
        row.onRemove = { [weak self, weak row] in
            guard let self = self, let row = row,
                  let index = self.rowViews.firstIndex(where: { $0 === row }) else { return }
            self.rowViews.remove(at: index)
            row.removeFromSuperview()
            self.layoutRows()
        }
        rowViews.append(row)
        rowsDocument.addSubview(row)
    }

    private func layoutRows() {
        for (index, row) in rowViews.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * Self.rowHeight, width: 560, height: 26)
        }
        let height = max(CGFloat(rowViews.count) * Self.rowHeight, Self.scrollHeight)
        rowsDocument.frame = NSRect(x: 0, y: 0, width: 560, height: height)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func addReceiverTapped() {
        appendRow(ReceiverConfig(name: "", entityID: "", room: ""))
        layoutRows()
        let offset = max(0, CGFloat(rowViews.count) * Self.rowHeight - Self.scrollHeight)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func cancelTapped() {
        close()
    }

    @objc private func saveTapped() {
        let urlString = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss",
              url.host != nil else {
            errorLabel.stringValue = "Enter a valid ws:// or wss:// WebSocket URL."
            return
        }

        guard let volumeMax = Double(maxVolumeField.stringValue.trimmingCharacters(in: .whitespaces)),
              (1...100).contains(volumeMax) else {
            errorLabel.stringValue = "Volume max must be a number between 1 and 100."
            return
        }

        var receivers: [ReceiverConfig] = []
        for row in rowViews {
            let name = row.nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let entityID = row.entityField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let room = row.roomField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty && entityID.isEmpty && room.isEmpty { continue }
            guard !name.isEmpty, !entityID.isEmpty else {
                errorLabel.stringValue = "Each receiver needs a name and entity ID."
                return
            }
            receivers.append(ReceiverConfig(name: name, entityID: entityID, room: room))
        }
        guard !receivers.isEmpty else {
            errorLabel.stringValue = "Add at least one receiver."
            return
        }

        let token = tokenField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(AppConfig(websocketURL: urlString, receivers: receivers, volumeMax: volumeMax), token)
        close()
    }
}

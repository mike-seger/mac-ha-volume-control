import Foundation

/// One controllable receiver/zone, mirroring a card on the autohome
/// volume dashboard.
struct Device: Identifiable, Equatable {
    var id: String          // Home Assistant entity_id, e.g. "media_player.5_bedroom_2_marantz_nr1509"
    var name: String
    var room: String
    var isOn: Bool
    var source: String
    var volume: Double      // 0...maxVolume, in 0.5 steps
    var maxVolume: Double
    var isMuted: Bool
    var isAvailable: Bool

    static let volumeMax: Double = 98

    static func clampVolume(_ value: Double) -> Double {
        min(volumeMax, max(0, (value * 2).rounded() / 2))
    }
}

extension Device {
    /// The receivers wired up in dashboards/volume.html. Add or rename
    /// entries here if the dashboard's RECEIVERS list changes.
    static let receivers: [Device] = [
        Device(id: "media_player.5_bedroom_2_marantz_nr1509", name: "marantz nr-1509",
               room: "bedroom 2", isOn: false, source: "", volume: 0,
               maxVolume: volumeMax, isMuted: false, isAvailable: false),
        Device(id: "media_player.living_room_denon_x1400h", name: "denon avr-x1400h",
               room: "living room", isOn: false, source: "", volume: 0,
               maxVolume: volumeMax, isMuted: false, isAvailable: false)
    ]

    /// Parse a Home Assistant state object
    /// (`{"entity_id":…,"state":…,"attributes":{…}}`).
    static func from(state: [String: Any], entityID: String, matching template: Device) -> Device {
        var device = template
        let raw = state["state"] as? String ?? "unavailable"
        if raw == "unavailable" || raw == "unknown" {
            device.isAvailable = false
            device.isOn = false
            device.source = ""
            device.volume = 0
            device.isMuted = false
            return device
        }

        let attrs = state["attributes"] as? [String: Any] ?? [:]
        device.isAvailable = true
        device.isOn = raw != "off"
        device.source = attrs["source"] as? String ?? ""
        if let level = (attrs["volume_level"] as? NSNumber)?.doubleValue, level.isFinite {
            device.volume = clampVolume(level * 100)
        }
        device.isMuted = (attrs["is_volume_muted"] as? NSNumber)?.boolValue ?? false
        return device
    }
}

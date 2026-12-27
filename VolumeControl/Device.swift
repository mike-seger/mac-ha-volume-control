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
}

extension Device {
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
            device.volume = min(device.maxVolume, max(0, (level * 100 * 2).rounded() / 2))
        }
        device.isMuted = (attrs["is_volume_muted"] as? NSNumber)?.boolValue ?? false
        return device
    }
}

import Foundation

/// Home Assistant WebSocket client, following the same protocol the
/// autohome volume dashboard (dashboards/volume.html) uses: connect to
/// `/lan/ha-01:8124/api/websocket`, authenticate with a long-lived access
/// token, read states, subscribe to `state_changed` events and control
/// receivers via `call_service`.
final class HomeAssistantClient {

    enum Status: Equatable {
        case noToken
        case connecting
        case connected
        case disconnected
        case unauthorized
    }

    static let shared = HomeAssistantClient()
    private static let reconnectDelay: TimeInterval = 4
    private static let requestTimeout: TimeInterval = 8

    var onDevices: (([Device]) -> Void)?
    var onStatus: ((Status) -> Void)?
    var onError: ((String) -> Void)?

    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var isAuthenticated = false
    private var tokenRejected = false
    private var nextID = 1
    private var pending: [Int: (Result<Any, Error>) -> Void] = [:]
    private var reconnectWorkItem: DispatchWorkItem?
    private var rawStates: [String: [String: Any]] = [:]
    private var entityRegistry: [[String: Any]]?
    private var deviceRegistry: [[String: Any]]?
    private var areaRegistry: [[String: Any]]?
    private var config: AppConfig
    private var currentDevices: [Device]

    private init() {
        let loaded = ConfigStore.load()
        config = loaded
        currentDevices = Device.placeholders(from: loaded)
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = Self.requestTimeout
        session = URLSession(configuration: sessionConfig, delegate: nil, delegateQueue: .main)
    }

    private var token: String? {
        guard let stored = KeychainStore.load(), !stored.isEmpty else { return nil }
        return stored
    }

    func start() {
        guard token != nil else {
            onStatus?(.noToken)
            return
        }
        guard !tokenRejected else {
            onStatus?(.unauthorized)
            return
        }
        connect()
    }

    /// Re-reads configuration and the keychain token, then reconnects.
    func reloadConfiguration() {
        reconnect()
    }

    /// Re-reads the token/config from storage and reconnects.
    func reconnect() {
        tokenRejected = false
        rawStates = [:]
        entityRegistry = nil
        deviceRegistry = nil
        areaRegistry = nil
        config = ConfigStore.load()
        currentDevices = Device.placeholders(from: config)
        publishDevices()
        guard token != nil else {
            cancelReconnect()
            disconnect()
            onStatus?(.noToken)
            return
        }
        connect()
    }

    /// Re-requests states and Home Assistant registries when connected;
    /// starts connecting otherwise.
    func refresh() {
        guard isAuthenticated else {
            if task == nil && !tokenRejected { start() }
            return
        }
        reloadRegistries { [weak self] in
            self?.requestStates()
        }
    }

    func setVolume(deviceID: String, value: Double) {
        let level = min(1, max(0, value) / 100)
        callService("media_player", "volume_set", [
            "entity_id": deviceID,
            "volume_level": level
        ])
    }

    func turnOn(deviceID: String) {
        callService("media_player", "turn_on", ["entity_id": deviceID])
    }

    func turnOff(deviceID: String) {
        callService("media_player", "turn_off", ["entity_id": deviceID])
    }

    // MARK: - Connection lifecycle

    private func connect() {
        cancelReconnect()
        disconnect()
        guard let url = URL(string: config.websocketURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss",
              url.host != nil else {
            onError?("Invalid WebSocket URL in configuration")
            onStatus?(.disconnected)
            return
        }
        onStatus?(.connecting)

        let socket = session.webSocketTask(with: url)
        task = socket
        socket.resume()
        receiveNext(on: socket)
    }

    private func disconnect() {
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        isAuthenticated = false
        pending.removeAll()
    }

    private func handleDisconnect() {
        guard task != nil else { return }
        disconnect()
        onStatus?(.disconnected)
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard reconnectWorkItem == nil, token != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.reconnectWorkItem = nil
            self?.connect()
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reconnectDelay, execute: work)
    }

    private func cancelReconnect() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
    }

    // MARK: - WebSocket plumbing

    private func receiveNext(on socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            guard let self = self, self.task === socket else { return }
            switch result {
            case .success(let message):
                self.handle(message)
                if self.task === socket {
                    self.receiveNext(on: socket)
                }
            case .failure:
                self.handleDisconnect()
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let raw): data = raw
        @unknown default: return
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: Any] else { return }

        switch json["type"] as? String {
        case "auth_required":
            send(["type": "auth", "access_token": token ?? ""])
        case "auth_ok":
            handleAuthenticated()
        case "auth_invalid":
            tokenRejected = true
            cancelReconnect()
            disconnect()
            onStatus?(.unauthorized)
        case "result":
            handleResult(json)
        case "event":
            handleEvent(json["event"] as? [String: Any])
        default:
            break
        }
    }

    private func handleAuthenticated() {
        isAuthenticated = true
        onStatus?(.connected)
        request("subscribe_events", payload: ["event_type": "state_changed"]) { [weak self] result in
            if case .failure(let error) = result {
                self?.onError?(error.localizedDescription)
            }
        }
        refresh()
    }

    private func request(_ type: String, payload: [String: Any] = [:],
                         completion: @escaping (Result<Any, Error>) -> Void) {
        let id = nextRequestID()
        pending[id] = completion
        var message = payload
        message["id"] = id
        message["type"] = type
        send(message)
    }

    /// Reloads the entity/device/area registries so renamed entities and
    /// reassigned rooms are picked up. Failures are ignored; matching then
    /// falls back to states and the static receiver list.
    private func reloadRegistries(completion: @escaping () -> Void) {
        request("config/entity_registry/list") { [weak self] result in
            guard let self = self else { return }
            self.entityRegistry = (try? result.get()) as? [[String: Any]]
            self.request("config/device_registry/list") { deviceResult in
                self.deviceRegistry = (try? deviceResult.get()) as? [[String: Any]]
                self.request("config/area_registry/list") { areaResult in
                    self.areaRegistry = (try? areaResult.get()) as? [[String: Any]]
                    completion()
                }
            }
        }
    }

    private func requestStates() {
        request("get_states") { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let value):
                let states = value as? [[String: Any]] ?? []
                self.rawStates = Dictionary(uniqueKeysWithValues: states.compactMap { state in
                    guard let entityID = state["entity_id"] as? String else { return nil }
                    return (entityID, state)
                })
                self.rebuildDevices()
            case .failure(let error):
                self.onError?(error.localizedDescription)
            }
        }
    }

    private func callService(_ domain: String, _ service: String, _ serviceData: [String: Any]) {
        guard isAuthenticated else { return }
        let id = nextRequestID()
        pending[id] = { [weak self] result in
            if case .failure(let error) = result {
                self?.onError?(error.localizedDescription)
            }
        }
        send([
            "id": id,
            "type": "call_service",
            "domain": domain,
            "service": service,
            "service_data": serviceData
        ])
    }

    private func send(_ payload: [String: Any]) {
        guard let socket = task,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { [weak self] error in
            guard error != nil, let self = self, self.task === socket else { return }
            self.handleDisconnect()
        }
    }

    private func handleResult(_ message: [String: Any]) {
        guard let id = message["id"] as? Int, let callback = pending.removeValue(forKey: id) else { return }
        if message["success"] as? Bool == false {
            let detail = (message["error"] as? [String: Any])?["message"] as? String ?? "request failed"
            callback(.failure(NSError(domain: "HomeAssistant", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: detail])))
        } else {
            callback(.success(message["result"] as Any))
        }
    }

    private func nextRequestID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    // MARK: - State updates

    private func handleEvent(_ event: [String: Any]?) {
        guard let event = event,
              event["event_type"] as? String == "state_changed",
              let data = event["data"] as? [String: Any],
              let entityID = data["entity_id"] as? String,
              entityID.hasPrefix("media_player.") else { return }
        if let newState = data["new_state"] as? [String: Any] {
            rawStates[entityID] = newState
        } else {
            rawStates.removeValue(forKey: entityID)
        }
        rebuildDevices()
    }

    private func rebuildDevices() {
        let entities = Dictionary(uniqueKeysWithValues: (entityRegistry ?? []).compactMap { entity -> (String, [String: Any])? in
            guard let entityID = entity["entity_id"] as? String else { return nil }
            return (entityID, entity)
        })
        let devices = Dictionary(uniqueKeysWithValues: (deviceRegistry ?? []).compactMap { device -> (String, [String: Any])? in
            guard let deviceID = device["id"] as? String else { return nil }
            return (deviceID, device)
        })
        let areas = Dictionary(uniqueKeysWithValues: (areaRegistry ?? []).compactMap { area -> (String, String)? in
            guard let areaID = area["area_id"] as? String, let name = area["name"] as? String else { return nil }
            return (areaID, name)
        })

        currentDevices = Device.placeholders(from: config).map { template in
            let keyword = template.name.split(separator: " ").first.map { $0.lowercased() }
            guard let entityID = resolveEntityID(for: template, keyword: keyword,
                                                 entities: entities, devices: devices) else {
                var unavailable = template
                unavailable.isAvailable = false
                return unavailable
            }
            var device = template
            device.id = entityID

            if let entity = entities[entityID] {
                let deviceEntry = (entity["device_id"] as? String).flatMap { devices[$0] }
                let areaID = (entity["area_id"] as? String) ?? (deviceEntry?["area_id"] as? String)
                if let areaID = areaID, let areaName = areas[areaID] {
                    device.room = areaName
                }
            }

            let state = rawStates[entityID] ?? ["state": "unavailable"]
            return Device.from(state: state, entityID: entityID, matching: device)
        }
        publishDevices()
    }

    /// Matches each configured receiver to its current Home Assistant entity.
    /// Prefers an exact entity id, then a `denonavr` entity whose id/name/model
    /// contains the receiver keyword, then states as a fallback.
    private func resolveEntityID(for template: Device, keyword: String?,
                                 entities: [String: [String: Any]],
                                 devices: [String: [String: Any]]) -> String? {
        if rawStates[template.id] != nil || entities[template.id] != nil {
            return template.id
        }
        guard let keyword = keyword else { return nil }

        var candidates: [[String: Any]] = []
        for entity in entities.values {
            guard let entityID = entity["entity_id"] as? String,
                  entityID.hasPrefix("media_player.") else { continue }
            // The HEOS media players report a separate volume and are not the receivers.
            if let platform = (entity["platform"] as? String)?.lowercased(), platform != "denonavr" {
                continue
            }
            var haystack = [entityID]
            for key in ["name", "original_name"] {
                if let value = entity[key] as? String { haystack.append(value) }
            }
            if let deviceID = entity["device_id"] as? String, let device = devices[deviceID] {
                for key in ["name", "name_by_user", "model"] {
                    if let value = device[key] as? String { haystack.append(value) }
                }
            }
            if haystack.contains(where: { $0.lowercased().contains(keyword) }) {
                candidates.append(entity)
            }
        }
        if let match = preferredCandidate(from: candidates) {
            return match["entity_id"] as? String
        }

        let stateCandidates: [[String: Any]] = rawStates.compactMap { entityID, state in
            guard entityID.hasPrefix("media_player.") else { return nil }
            let attributes = state["attributes"] as? [String: Any] ?? [:]
            let friendlyName = (attributes["friendly_name"] as? String)?.lowercased() ?? ""
            guard entityID.lowercased().contains(keyword) || friendlyName.contains(keyword) else { return nil }
            return ["entity_id": entityID]
        }
        return preferredCandidate(from: stateCandidates)?["entity_id"] as? String
    }

    private func preferredCandidate(from candidates: [[String: Any]]) -> [String: Any]? {
        candidates.sorted { lhs, rhs in
            let left = (lhs["entity_id"] as? String) ?? ""
            let right = (rhs["entity_id"] as? String) ?? ""
            let leftIsZone = left.contains("zone")
            let rightIsZone = right.contains("zone")
            if leftIsZone != rightIsZone { return !leftIsZone }
            return left < right
        }.first
    }

    private func publishDevices() {
        onDevices?(currentDevices)
    }
}

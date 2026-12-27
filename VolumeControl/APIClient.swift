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
    static let websocketURL = URL(string: "wss://server1.net128.com/lan/ha-01:8124/api/websocket")!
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
    private var devicesByID = Dictionary(uniqueKeysWithValues: Device.receivers.map { ($0.id, $0) })

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = Self.requestTimeout
        session = URLSession(configuration: config, delegate: nil, delegateQueue: .main)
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

    /// Re-reads the token from the Keychain and reconnects (after "Set Token…").
    func reconnect() {
        tokenRejected = false
        devicesByID = Dictionary(uniqueKeysWithValues: Device.receivers.map { ($0.id, $0) })
        publishDevices()
        guard token != nil else {
            cancelReconnect()
            disconnect()
            onStatus?(.noToken)
            return
        }
        connect()
    }

    /// Re-requests the current states when connected; starts connecting otherwise.
    func refresh() {
        guard isAuthenticated else {
            if task == nil && !tokenRejected { start() }
            return
        }
        requestStates()
    }

    func setVolume(deviceID: String, value: Double) {
        let level = min(1, Device.clampVolume(value) / 100)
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
        onStatus?(.connecting)

        let socket = session.webSocketTask(with: Self.websocketURL)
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
        requestStates()

        let id = nextRequestID()
        pending[id] = { [weak self] result in
            if case .failure(let error) = result {
                self?.onError?(error.localizedDescription)
            }
        }
        send(["id": id, "type": "subscribe_events", "event_type": "state_changed"])
    }

    private func requestStates() {
        let id = nextRequestID()
        pending[id] = { [weak self] result in
            switch result {
            case .success(let value):
                self?.apply(states: value)
            case .failure(let error):
                self?.onError?(error.localizedDescription)
            }
        }
        send(["id": id, "type": "get_states"])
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

    private func apply(states: Any) {
        guard let states = states as? [[String: Any]] else { return }
        for state in states {
            guard let entityID = state["entity_id"] as? String,
                  let template = devicesByID[entityID] else { continue }
            devicesByID[entityID] = Device.from(state: state, entityID: entityID, matching: template)
        }
        publishDevices()
    }

    private func handleEvent(_ event: [String: Any]?) {
        guard let event = event,
              event["event_type"] as? String == "state_changed",
              let data = event["data"] as? [String: Any],
              let entityID = data["entity_id"] as? String,
              let template = devicesByID[entityID],
              let newState = data["new_state"] as? [String: Any] else { return }
        devicesByID[entityID] = Device.from(state: newState, entityID: entityID, matching: template)
        publishDevices()
    }

    private func publishDevices() {
        onDevices?(Device.receivers.compactMap { devicesByID[$0.id] })
    }
}

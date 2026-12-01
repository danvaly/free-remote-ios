import Foundation

// Types shared by the iPhone app and the Apple Watch app. The watch sends `WatchCommand`s to the
// iPhone, which talks to the TV; the iPhone sends back a `WatchSnapshot` so the watch can show
// what's going on. Both travel through WatchConnectivity as JSON.

/// Keys the watch can send. Raw values are Android key codes, the same as the iPhone's `RemoteKey`.
nonisolated enum WatchKey: Int, Codable, Sendable {
    case home = 3
    case back = 4
    case up = 19
    case down = 20
    case left = 21
    case right = 22
    case select = 23
    case volumeUp = 24
    case volumeDown = 25
    case power = 26
    case playPause = 85
    case mute = 164
    case channelUp = 166
    case channelDown = 167
}

/// A request from the watch to the iPhone.
nonisolated enum WatchCommand: Codable, Equatable, Sendable {
    case key(WatchKey)
    /// Switch to a saved channel, by its id.
    case channel(String)
    /// Open an app shortcut, by its id.
    case launch(String)
    /// Ask the iPhone to send a fresh snapshot.
    case refresh

    private static let payloadKey = "command"

    /// A property list WatchConnectivity can deliver.
    var message: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.payloadKey: data]
    }

    init?(message: [String: Any]) {
        guard let data = message[Self.payloadKey] as? Data,
              let command = try? JSONDecoder().decode(WatchCommand.self, from: data) else { return nil }
        self = command
    }
}

/// What the iPhone tells the watch to show.
nonisolated struct WatchSnapshot: Codable, Equatable, Sendable {
    struct Channel: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let number: String
    }

    struct App: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let symbol: String
    }

    enum Status: String, Codable, Sendable {
        case connected, connecting, disconnected, failed
    }

    var tvName: String?
    var status: Status
    /// 0...100, or nil until the TV has reported its volume.
    var volumePercent: Int?
    var isMuted: Bool
    var channels: [Channel]
    var apps: [App]

    static let empty = WatchSnapshot(tvName: nil, status: .disconnected, volumePercent: nil, isMuted: false, channels: [], apps: [])

    private static let payloadKey = "snapshot"

    var context: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.payloadKey: data]
    }

    init(tvName: String?, status: Status, volumePercent: Int?, isMuted: Bool, channels: [Channel], apps: [App]) {
        self.tvName = tvName
        self.status = status
        self.volumePercent = volumePercent
        self.isMuted = isMuted
        self.channels = channels
        self.apps = apps
    }

    init?(context: [String: Any]) {
        guard let data = context[Self.payloadKey] as? Data,
              let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return nil }
        self = snapshot
    }
}

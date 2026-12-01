import Foundation

/// Keys the remote can send. Raw values are Android `KeyEvent` key codes,
/// which is what the Android TV Remote protocol v2 expects.
nonisolated enum RemoteKey: Int, Sendable {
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
    case enter = 66
    case delete = 67
    case menu = 82
    case info = 165
    case guide = 172
    case playPause = 85
    case stop = 86
    case next = 87
    case previous = 88
    case rewind = 89
    case fastForward = 90
    case mute = 164
    case channelUp = 166
    case channelDown = 167
}

nonisolated extension RemoteKey {
    /// Android key code for a typed character, or nil if the TV has no matching key.
    static func keyCode(for character: Character) -> Int? {
        let lower = Character(character.lowercased())
        guard let ascii = lower.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return 29 + Int(ascii - UInt8(ascii: "a"))
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return 7 + Int(ascii - UInt8(ascii: "0"))
        case UInt8(ascii: " "): return 62
        case UInt8(ascii: "."): return 56
        case UInt8(ascii: ","): return 55
        case UInt8(ascii: "-"): return 69
        case UInt8(ascii: "="): return 70
        case UInt8(ascii: "/"): return 76
        case UInt8(ascii: "@"): return 77
        case UInt8(ascii: "'"): return 75
        case UInt8(ascii: ";"): return 74
        case UInt8(ascii: "+"): return 81
        case UInt8(ascii: "\\"): return 73
        case UInt8(ascii: "\n"): return 66
        default: return nil
        }
    }
}

/// A streaming app that can be launched with a deep link.
nonisolated struct StreamingApp: Identifiable, Sendable {
    let id: String
    let name: String
    let deepLink: String
    let symbol: String
}

nonisolated extension StreamingApp {
    static let defaults: [StreamingApp] = [
        StreamingApp(id: "netflix", name: "Netflix", deepLink: "https://www.netflix.com/title", symbol: "n.square.fill"),
        StreamingApp(id: "youtube", name: "YouTube", deepLink: "https://www.youtube.com", symbol: "play.rectangle.fill"),
        StreamingApp(id: "prime", name: "Prime Video", deepLink: "https://app.primevideo.com", symbol: "play.tv.fill"),
        StreamingApp(id: "disney", name: "Disney+", deepLink: "https://www.disneyplus.com", symbol: "sparkles.tv.fill"),
        StreamingApp(id: "max", name: "Max", deepLink: "https://play.max.com", symbol: "film.fill"),
        StreamingApp(id: "appletv", name: "Apple TV", deepLink: "https://tv.apple.com", symbol: "appletv.fill"),
        StreamingApp(id: "spotify", name: "Spotify", deepLink: "https://open.spotify.com", symbol: "music.note")
    ]
}

/// A TV found on the local network or added manually.
nonisolated struct TVDevice: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String
    var host: String
}

nonisolated enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case failed(String)
}

/// Abstraction over the wire protocol so the UI doesn't depend on it.
nonisolated protocol TVTransport: Sendable {
    func setStateHandler(_ handler: @escaping @Sendable (ConnectionState) -> Void) async
    func connect(to device: TVDevice) async throws
    func disconnect() async
    func sendKey(code: Int) async throws
    func launch(_ app: StreamingApp) async throws
}

/// Remembers paired TVs and which one was used last.
@MainActor
final class DeviceStore {
    private let defaults = UserDefaults.standard
    private let devicesKey = "pairedDevices"
    private let lastKey = "lastDeviceID"

    var pairedDevices: [TVDevice] {
        get {
            guard let data = defaults.data(forKey: devicesKey),
                  let devices = try? JSONDecoder().decode([TVDevice].self, from: data) else { return [] }
            return devices
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: devicesKey) }
    }

    var lastDeviceID: String? {
        get { defaults.string(forKey: lastKey) }
        set { defaults.set(newValue, forKey: lastKey) }
    }

    func save(_ device: TVDevice) {
        var devices = pairedDevices
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        pairedDevices = devices
    }

    func remove(_ device: TVDevice) {
        pairedDevices = pairedDevices.filter { $0.id != device.id }
        if lastDeviceID == device.id { lastDeviceID = nil }
    }
}

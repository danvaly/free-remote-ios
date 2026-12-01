import os

/// Loggers for each stage of the TV connection. View them in Xcode's console or Console.app
/// by filtering on the subsystem `ro.lightpro.FreeRemote`.
nonisolated enum Log {
    static let pairing = Logger(subsystem: "ro.lightpro.FreeRemote", category: "pairing")
    static let remote = Logger(subsystem: "ro.lightpro.FreeRemote", category: "remote")
    static let discovery = Logger(subsystem: "ro.lightpro.FreeRemote", category: "discovery")
}

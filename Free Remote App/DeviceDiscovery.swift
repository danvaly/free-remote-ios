import Foundation
import Network

/// Lets `@Sendable` callbacks reference a main-actor object without retaining it.
nonisolated final class WeakBox<T: AnyObject>: @unchecked Sendable {
    nonisolated(unsafe) weak var value: T?
    init(_ value: T) { self.value = value }
}

/// Thread-safe "run once" guard.
nonisolated final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    /// Returns true only for the first caller.
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

/// Finds Android TV / Google TV devices advertising the remote service over Bonjour.
@MainActor
@Observable
final class DeviceDiscovery {
    private(set) var devices: [TVDevice] = []
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_androidtvremote2._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let services = results.compactMap { result -> (String, NWEndpoint)? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                return (name, result.endpoint)
            }
            Task { @MainActor in
                await self?.resolve(services)
            }
        }
        let box = WeakBox(self)
        browser.stateUpdateHandler = { state in
            // Restart if the browser fails (e.g. Wi-Fi change), so the list never goes stale.
            if case .failed = state {
                Task { @MainActor in box.value?.restart() }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }

    func restart() {
        stop()
        start()
    }

    /// Resolves each Bonjour service to an IPv4 address, in parallel.
    private func resolve(_ services: [(String, NWEndpoint)]) async {
        let resolved = await withTaskGroup(of: TVDevice?.self) { group in
            for (name, endpoint) in services {
                group.addTask { await Self.resolve(name: name, endpoint: endpoint) }
            }
            var found: [TVDevice] = []
            for await device in group {
                if let device { found.append(device) }
            }
            return found
        }
        devices = resolved.sorted { $0.name < $1.name }
    }

    private nonisolated static func resolve(name: String, endpoint: NWEndpoint) async -> TVDevice? {
        await withCheckedContinuation { continuation in
            let parameters = NWParameters.tcp
            if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
                ip.version = .v4
            }
            let connection = NWConnection(to: endpoint, using: parameters)
            let queue = DispatchQueue(label: "FreeRemote.resolve")
            let once = OnceFlag()
            @Sendable func finish(_ device: TVDevice?) {
                guard once.claim() else { return }
                connection.cancel()
                continuation.resume(returning: device)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint {
                        let address = "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)"
                        finish(TVDevice(id: name, name: name, host: address))
                    } else {
                        finish(nil)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 4) { finish(nil) }
        }
    }
}

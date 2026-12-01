import SwiftUI
import WatchConnectivity
import WatchKit

/// The watch's connection to the iPhone app. Button presses go to the iPhone, which relays them to
/// the TV; the iPhone sends back the TV's state so the watch can show it.
@MainActor
@Observable
final class PhoneLink: NSObject {
    private(set) var snapshot = WatchSnapshot.empty
    private(set) var isReachable = false
    /// True when the last attempt to reach the iPhone failed.
    private(set) var sendFailed = false

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends a button press to the iPhone with a tap on the wrist.
    func send(_ command: WatchCommand, haptic: Bool = true) {
        if haptic { WKInterfaceDevice.current().play(.click) }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        session.sendMessage(command.message, replyHandler: nil) { [weak self] _ in
            Task { @MainActor in self?.sendFailed = true }
        }
        sendFailed = false
    }

    func press(_ key: WatchKey) {
        send(.key(key))
    }

    fileprivate func apply(_ snapshot: WatchSnapshot?, reachable: Bool) {
        if let snapshot { self.snapshot = snapshot }
        isReachable = reachable
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let snapshot = WatchSnapshot(context: session.receivedApplicationContext)
        let reachable = session.isReachable
        Task { @MainActor in
            self.apply(snapshot, reachable: reachable)
            // Ask for fresh state in case the iPhone app has changed since the last update.
            self.send(.refresh, haptic: false)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let snapshot = WatchSnapshot(context: applicationContext)
        let reachable = session.isReachable
        Task { @MainActor in self.apply(snapshot, reachable: reachable) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.apply(nil, reachable: reachable) }
    }
}

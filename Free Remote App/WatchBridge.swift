import Foundation
import os
import WatchConnectivity

/// Connects the iPhone app to the Apple Watch app: receives button presses from the watch and
/// publishes the TV's state back to it.
@MainActor
final class WatchBridge: NSObject {
    /// Called on the main actor for every command the watch sends.
    var onCommand: ((WatchCommand) -> Void)?

    private var latest: WatchSnapshot?
    private let logger = Logger(subsystem: "ro.lightpro.FreeRemote", category: "watch")

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends the newest state to the watch. Only the latest snapshot matters, so the system may
    /// coalesce several updates into one.
    func publish(_ snapshot: WatchSnapshot) {
        latest = snapshot
        push()
    }

    private func push() {
        guard WCSession.isSupported(), let latest else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext(latest.context)
        } catch {
            logger.error("Couldn't update the watch: \(error.localizedDescription)")
        }
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching to another paired watch deactivates the session; reactivate for the new one.
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let command = WatchCommand(message: message) else { return }
        Task { @MainActor in self.onCommand?(command) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        replyHandler([:])
        guard let command = WatchCommand(message: message) else { return }
        Task { @MainActor in self.onCommand?(command) }
    }
}

import Foundation
import TaskPulseKit
import WatchConnectivity

/// Sends the pairing record and the latest snapshot to the watch.
/// Uses the application context: only the newest state matters, and the system delivers it
/// the next time the watch app runs even if it is not reachable now.
/// `push` and the stored state are touched on the main queue only.
final class PhoneSession: NSObject, WCSessionDelegate {
    /// Supplies the current payload when the watch asks for it.
    var latest: (@MainActor () -> WatchPayload?)?
    private var pending: WatchPayload?
    private var lastSent: WatchPayload?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func push(_ payload: WatchPayload) {
        guard WCSession.isSupported() else { return }
        // Every poll produces a fresh serverTime; send only when something the watch shows changed.
        if let lastSent, lastSent.pairedMac == payload.pairedMac, lastSent.macOffline == payload.macOffline,
           lastSent.snapshot.map({ s in payload.snapshot.map(s.sameContent(as:)) ?? false }) ?? (payload.snapshot == nil) {
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            pending = payload
            return
        }
        do {
            try session.updateApplicationContext(payload.encoded())
            lastSent = payload
            pending = nil
        } catch {
            pending = payload
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        DispatchQueue.main.async { if let pending = self.pending { self.push(pending) } }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // The user switched to another watch: activate again for the new one.
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.lastSent = nil
            if let pending = self.pending { self.push(pending) }
        }
    }

    /// The watch opened and asks for the current state right away.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            guard let payload = self.latest?(), let reply = try? payload.encoded() else { return replyHandler([:]) }
            replyHandler(reply)
        }
    }
}

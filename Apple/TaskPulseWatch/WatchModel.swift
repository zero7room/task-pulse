import Foundation
import Observation
import TaskPulseKit
import WatchConnectivity

/// Two routes to the Mac's tasks:
/// 1. Direct: the watch asks the Mac itself with the token the iPhone synced (works when the
///    watch, or the iPhone it relays through, can reach the Mac's LAN address).
/// 2. Relayed: the latest snapshot the iPhone pushed through WatchConnectivity.
/// The direct route wins while it works; otherwise the relayed copy is shown with its age.
@Observable @MainActor
final class WatchModel {
    enum Route: Equatable { case none, direct, phone }

    private(set) var paired: PairedMac?
    private(set) var relayed: WatchPayload?
    let direct = PulseFeed(interval: 5, useStream: false)

    @ObservationIgnored private let session = WatchSession()
    @ObservationIgnored private var active = false

    init() {
        session.onPayload = { [weak self] in self?.receive($0) }
        session.activate()
    }

    var route: Route {
        if direct.link == .live, direct.snapshot != nil { return .direct }
        if relayed?.snapshot != nil { return .phone }
        return .none
    }

    var snapshot: WireSnapshot? { route == .direct ? direct.snapshot : relayed?.snapshot }

    var clock: MacClock {
        if route == .direct { return direct.clock }
        guard let s = relayed?.snapshot, let at = relayed?.receivedAt else { return MacClock() }
        return MacClock(serverTime: s.serverTime, receivedAt: at.timeIntervalSince1970)
    }

    /// When the data was taken from the Mac, on the local clock.
    var updatedAt: Date? { route == .direct ? direct.receivedAt : relayed?.receivedAt }

    /// The shown data is old or the pairing broke: dim it and stop the clocks.
    var stale: Bool {
        switch route {
        case .direct: return false
        case .phone: return relayed?.macOffline == true || (updatedAt.map { Date().timeIntervalSince($0) > 30 } ?? true)
        case .none: return false
        }
    }

    var unauthorized: Bool { direct.link == .unauthorized }

    func becameActive() {
        active = true
        session.requestLatest()
        startDirect()
    }

    func resignedActive() {
        active = false
        direct.stop()
    }

    private func receive(_ payload: WatchPayload) {
        relayed = payload
        if payload.pairedMac != paired {
            paired = payload.pairedMac
            direct.reset()
            startDirect()
        }
    }

    private func startDirect() {
        guard active, let client = paired?.client else { return }
        direct.start(client)
    }
}

/// Receives the phone's application context and asks for a fresh one when the app opens.
final class WatchSession: NSObject, WCSessionDelegate {
    var onPayload: (@MainActor (WatchPayload) -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func requestLatest() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["refresh": true], replyHandler: { [weak self] reply in
            self?.deliver(reply)
        }, errorHandler: nil)
    }

    private func deliver(_ context: [String: Any]) {
        guard let payload = WatchPayload.decode(context) else { return }
        Task { @MainActor in self.onPayload?(payload) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // The last context the phone sent survives app restarts.
        deliver(session.receivedApplicationContext)
        requestLatest()
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        deliver(context)
    }
}

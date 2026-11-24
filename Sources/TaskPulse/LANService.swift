import Foundation
import Observation
import TaskPulseCore
import TaskPulseKit
import TaskPulseLAN

/// Owns the LAN server for the iPhone and Apple Watch apps and publishes what the panel shows:
/// the pairing code and whether the service is up. Turn it off with
/// `defaults write local.taskpulse lanEnabled -bool false`.
@Observable final class LANService {
    private(set) var code: String
    private(set) var state: LANServer.State = .stopped
    @ObservationIgnored private let server: LANServer?

    init(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: "lanEnabled") as? Bool ?? true else {
            server = nil
            code = ""
            return
        }
        let port = ProcessInfo.processInfo.environment["TASKPULSE_LAN_PORT"].flatMap(UInt16.init) ?? PulseProtocol.defaultPort
        let name = Host.current().localizedName ?? "Mac"
        let server = LANServer(configuration: .init(name: name, port: port), defaults: defaults)
        self.server = server
        code = server.pairingCode
        server.onState = { [weak self] in self?.state = $0 }
        server.start()
    }

    var enabled: Bool { server != nil }

    func update(_ snapshot: Snapshot?) { server?.update(snapshot) }

    /// New code; the phone and the watch have to pair again.
    func reset() {
        guard let server else { return }
        code = server.resetPairing()
    }
}

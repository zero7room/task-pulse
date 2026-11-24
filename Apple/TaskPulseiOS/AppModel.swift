import Foundation
import Observation
import TaskPulseKit
import UIKit

/// Phone-side state: which Mac we follow, the live feed from it, Bonjour discovery,
/// and forwarding everything the watch needs.
@Observable @MainActor
final class AppModel {
    private(set) var paired: PairedMac?
    let feed = PulseFeed(interval: 2, useStream: true)
    let browser = MacBrowser()
    private(set) var isPairing = false
    var pairingError: String?

    @ObservationIgnored private let store = PairingStore()
    @ObservationIgnored let watch = PhoneSession()
    @ObservationIgnored private var active = false

    init() {
        paired = store.load()
        feed.onChange = { [weak self] _ in self?.pushToWatch() }
        watch.latest = { [weak self] in self?.payload }
        watch.activate()
        pushToWatch()
    }

    // MARK: Lifecycle

    func becameActive() {
        active = true
        browser.start()
        if let client = paired?.client { feed.start(client) }
    }

    func resignedActive() {
        active = false
        feed.stop()
        browser.stop()
        pushToWatch()
    }

    /// Pull-to-refresh: one direct request, then the stream continues.
    func refresh() async {
        guard let client = paired?.client else { return }
        if let next = try? await client.snapshot() { feed.apply(next) }
    }

    // MARK: Pairing

    func pair(with mac: DiscoveredMac, code: String) async {
        await pair(code: code) {
            try await MacBrowser.resolve(mac.endpoint)
        }
    }

    func pair(host: String, port: Int, code: String) async {
        await pair(code: code) { (host.trimmingCharacters(in: .whitespaces), port) }
    }

    private func pair(code: String, address: () async throws -> (host: String, port: Int)) async {
        isPairing = true
        pairingError = nil
        defer { isPairing = false }
        do {
            let (host, port) = try await address()
            guard let base = PulseAddress.baseURL(host: host, port: port) else { throw PulseError.unreachable("bad address") }
            let response = try await PulseClient(baseURL: base).pair(code: code, device: UIDevice.current.name)
            let mac = PairedMac(serverId: response.serverId, name: response.name, host: host, port: port, token: response.token)
            store.save(mac)
            paired = mac
            feed.reset()
            if active, let client = mac.client { feed.start(client) }
            pushToWatch()
        } catch let error as PulseError {
            pairingError = error.message
        } catch {
            pairingError = PulseError.unreachable("").message
        }
    }

    func unpair() {
        store.delete()
        paired = nil
        feed.reset()
        pushToWatch()
    }

    /// The Mac got a new IP (DHCP, another Wi-Fi): Bonjour still knows it by server id.
    func macsChanged() {
        guard let current = paired, let seen = browser.macs.first(where: { $0.id == current.serverId }) else { return }
        Task {
            guard let (host, port) = try? await MacBrowser.resolve(seen.endpoint),
                  host != current.host || port != current.port, var updated = paired else { return }
            updated.host = host
            updated.port = port
            updated.name = seen.name
            store.save(updated)
            paired = updated
            if active, let client = updated.client { feed.start(client) }
            pushToWatch()
        }
    }

    // MARK: Watch

    private var payload: WatchPayload {
        WatchPayload(pairedMac: paired, snapshot: feed.snapshot, receivedAt: feed.receivedAt,
                     macOffline: feed.link == .offline || feed.link == .unauthorized)
    }

    private func pushToWatch() { watch.push(payload) }
}

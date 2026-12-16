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
    @ObservationIgnored private var refreshRevision = 0
    @ObservationIgnored private var discoveryRevision = 0

    init() {
        paired = store.load()
        browser.onChange = { [weak self] in self?.macsChanged() }
        feed.onChange = { [weak self] _ in
            // An intervening feed update, including a rejection, supersedes a pending pull.
            self?.refreshRevision &+= 1
            self?.pushToWatch()
        }
        watch.latest = { [weak self] in self?.payload }
        watch.activate()
        pushToWatch()
    }

    // MARK: Lifecycle

    func becameActive() {
        active = true
        refreshRevision &+= 1
        browser.start()
        if let client = paired?.client { feed.start(client) }
    }

    func resignedActive() {
        active = false
        discoveryRevision &+= 1
        feed.stop()
        browser.stop()
        pushToWatch()
    }

    /// Pull-to-refresh: one direct request, then the stream continues.
    func refresh() async {
        guard active, let current = paired, let client = current.client else { return }
        refreshRevision &+= 1
        let revision = refreshRevision
        guard let next = try? await client.snapshot(), !Task.isCancelled,
              active, revision == refreshRevision, paired == current else { return }
        feed.apply(next)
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
    private func macsChanged() {
        discoveryRevision &+= 1
        let revision = discoveryRevision
        guard active, let current = paired, let seen = browser.macs.first(where: { $0.id == current.serverId }) else { return }
        Task {
            guard active, revision == discoveryRevision, paired == current else { return }
            guard let (host, port) = try? await MacBrowser.resolve(seen.endpoint),
                  active, revision == discoveryRevision, paired == current, browser.macs.contains(seen),
                  host != current.host || port != current.port else { return }
            var updated = current
            updated.host = host
            updated.port = port
            updated.name = seen.name
            store.save(updated)
            paired = updated
            if let client = updated.client { feed.start(client) }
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

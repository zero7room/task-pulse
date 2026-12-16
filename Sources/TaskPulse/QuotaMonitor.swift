import Foundation
import Observation
import TaskPulseCore

private actor QuotaReader {
    private var reader: LocalQuotas

    init(paths: AgentPaths) { reader = LocalQuotas(paths: paths) }

    func read(active: [URL]) -> [ProviderQuota] {
        reader.read(now: Date(), active: active)
    }
}

/// Owned by the Mac monitor across panel openings. Only the mounted panel starts a polling task.
@Observable final class QuotaMonitor {
    @ObservationIgnored private let reader: QuotaReader
    @ObservationIgnored private let socket: String
    @ObservationIgnored private var lastQuery: Date?
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored var activeRollouts: [URL] = []
    private var local: [ProviderQuota] = []
    private var remote: [String: ProviderQuota] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var loading: Set<String> = []
    private(set) var refreshing = false
    private(set) var revision = 0

    init(paths: AgentPaths = AgentPaths(), samples: [ProviderQuota] = []) {
        reader = QuotaReader(paths: paths)
        socket = paths.socket
        local = samples
    }

    func readings(at now: TimeInterval) -> [String: ProviderQuota] {
        ProviderQuota.latest(local + remote.values, now: now)
    }

    func refresh() {
        lastQuery = nil
        revision += 1
    }

    @MainActor func poll(online: Bool) async {
        guard !Task.isCancelled else { return }
        let id = UUID()
        runID = id
        loading.removeAll()
        defer {
            if runID == id {
                refreshing = false
                loading.removeAll()
            }
        }
        if !online {
            remote.removeAll()
            errors.removeAll()
            lastQuery = nil
        }
        while !Task.isCancelled {
            refreshing = true
            let readings = await reader.read(active: activeRollouts)
            guard !Task.isCancelled, runID == id else { return }
            local = readings
            if online && (lastQuery.map { Date().timeIntervalSince($0) >= 300 } ?? true) {
                loading = ["codex", "antigravity"]
                await updateOnline(id: id)
                guard !Task.isCancelled, runID == id else { return }
                lastQuery = Date()
            }
            refreshing = false
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    @MainActor private func updateOnline(id: UUID) async {
        let socket = self.socket
        await withTaskGroup(of: (String, ProviderQuota?, String?).self) { group in
            group.addTask {
                guard !Task.isCancelled else { return ("codex", nil, nil) }
                let value = DaemonClient(path: socket, statusTimeout: 4).quota()
                return ("codex", value, value == nil ? "Codex 守护进程未返回新额度。" : nil)
            }
            group.addTask {
                do {
                    let value = try await AGYQuotaClient.fetch(executable: AGYQuotaClient.installed())
                    return ("antigravity", value, nil)
                } catch {
                    return ("antigravity", nil, ((error as? AGYQuotaClient.Failure) ?? .unavailable).rawValue)
                }
            }
            for await (key, value, error) in group {
                guard runID == id, !Task.isCancelled else { return }
                loading.remove(key)
                errors[key] = error
                if let value { remote[key] = value }
            }
        }
    }
}

import Foundation
import Observation

/// Live view of one Mac's tasks. Prefers the event stream; falls back to polling when the
/// stream cannot be held (watchOS, flaky Wi-Fi). Keeps the last good snapshot when the Mac
/// goes away so the UI can show it as stale instead of blank.
@Observable @MainActor
public final class PulseFeed {
    public enum Link: Equatable, Sendable {
        case idle
        case connecting
        case live
        /// Last request failed; `snapshot` (if any) is stale.
        case offline
        /// The Mac rejected the token. Polling stops until the user pairs again.
        case unauthorized
    }

    public private(set) var snapshot: WireSnapshot?
    /// Local clock when `snapshot` arrived.
    public private(set) var receivedAt: Date?
    public private(set) var clock = MacClock()
    public private(set) var link: Link = .idle
    public private(set) var lastError: PulseError?
    /// Called after every state change, e.g. to forward the state to the watch.
    @ObservationIgnored public var onChange: ((PulseFeed) -> Void)?

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored public let interval: TimeInterval
    @ObservationIgnored public let useStream: Bool

    public init(interval: TimeInterval = 2, useStream: Bool = true) {
        self.interval = interval
        self.useStream = useStream
    }

    /// Mac clock now, for ticking elapsed times between updates.
    public func macNow(_ date: Date = Date()) -> TimeInterval { clock.macNow(local: date.timeIntervalSince1970) }

    public var isRunning: Bool { loop != nil }

    public func start(_ client: PulseClient) {
        start(stream: { client.stream() }, poll: { try await client.snapshot() })
    }

    /// Keep both transports on the same lifecycle, including when a reply is already
    /// queued on the main actor at the time stop() cancels its owner.
    @discardableResult
    package func start(stream: @escaping @MainActor () -> AsyncThrowingStream<WireSnapshot, Error>,
                       poll: @escaping @MainActor () async throws -> WireSnapshot) -> Task<Void, Never> {
        stop()
        link = snapshot == nil ? .connecting : link
        let task = Task { [weak self, interval, useStream] in
            while !Task.isCancelled, self != nil {
                if useStream {
                    do {
                        for try await next in stream() {
                            guard !Task.isCancelled else { return }
                            self?.apply(next)
                        }
                    } catch {
                        guard self?.fail(error) == true else { return }
                    }
                    // A dropped stream may mean the Mac changed address; one plain request tells.
                    if Task.isCancelled { return }
                }
                do {
                    let next = try await poll()
                    guard !Task.isCancelled else { return }
                    self?.apply(next)
                } catch {
                    guard self?.fail(error) == true else { return }
                }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
        loop = task
        return task
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Accepts a snapshot from any route: the Mac directly or the iPhone over WatchConnectivity.
    public func apply(_ next: WireSnapshot, receivedAt: Date = Date(), offline: Bool = false) {
        snapshot = next
        self.receivedAt = receivedAt
        clock = MacClock(serverTime: next.serverTime, receivedAt: receivedAt.timeIntervalSince1970)
        link = offline ? .offline : .live
        lastError = nil
        onChange?(self)
    }

    /// Forget everything, e.g. after unpairing.
    public func reset() {
        stop()
        snapshot = nil
        receivedAt = nil
        clock = MacClock()
        link = .idle
        lastError = nil
        onChange?(self)
    }

    /// Returns false when polling should stop.
    private func fail(_ cause: Error) -> Bool {
        guard !Task.isCancelled else { return false }
        let error = cause as? PulseError ?? .unreachable(cause.localizedDescription)
        lastError = error
        if error == .unauthorized {
            link = .unauthorized
            loop = nil
            onChange?(self)
            return false
        }
        // 503 means the Mac is up and still collecting; anything else means we lost it.
        link = error == .notReady ? .connecting : .offline
        onChange?(self)
        return true
    }
}

import Foundation
import TaskPulseKit

/// Deliver the reply just after cancellation, without relying on wall time or a live Mac.
@MainActor
func checkFeed(_ sample: WireSnapshot) async {
    typealias Events = AsyncThrowingStream<WireSnapshot, Error>
    let received = Date(timeIntervalSince1970: sample.serverTime - 34)
    let outcomes: [Result<WireSnapshot, Error>] = [
        .success(sample), .failure(PulseError.unauthorized), .failure(PulseError.notReady), .failure(CancellationError())
    ]
    for streaming in [false, true] {
        let feed = PulseFeed(useStream: streaming)
        var changes = [PulseFeed.Link]()
        feed.onChange = { changes.append($0.link) }
        var clean = true
        for result in outcomes {
            feed.apply(sample, receivedAt: received)
            changes.removeAll()
            let previous = feed.start(stream: {
                Events(unfolding: {
                    await feed.reset()
                    return try result.get()
                })
            }, poll: {
                feed.reset()
                return try result.get()
            })
            await previous.value
            clean = clean && changes == [.idle] && feed.link == .idle && feed.lastError == nil
                && feed.snapshot == nil && feed.receivedAt == nil && feed.clock == MacClock() && !feed.isRunning
        }
        check("\(streaming ? "事件流" : "轮询")重置只发布空闲状态，迟到的快照和错误均失效", clean)
    }

    let feed = PulseFeed(useStream: false)
    var changes = [PulseFeed.Link]()
    feed.onChange = { changes.append($0.link) }
    feed.apply(sample, receivedAt: received)
    let stopped = feed.start(stream: { Events { $0.finish() } }, poll: {
        feed.stop()
        throw CancellationError()
    })
    await stopped.value
    check("停止轮询保留快照和时钟，不把取消误报为离线",
          changes == [.live] && !feed.isRunning && feed.lastError == nil
              && feed.snapshot == sample && feed.receivedAt == received && feed.clock.offset == 34)

    var replacement: Task<Void, Never>?
    let old = feed.start(stream: { Events { $0.finish() } }, poll: {
        replacement = feed.start(stream: { Events { $0.finish() } }, poll: { sample })
        throw PulseError.unauthorized
    })
    await old.value
    check("旧连接的 401 不会停止新轮询", feed.isRunning && !changes.contains(.unauthorized))
    feed.stop()
    replacement?.cancel()
    await replacement?.value

    let retry = PulseFeed(interval: 0, useStream: false)
    changes.removeAll()
    retry.onChange = { changes.append($0.link) }
    var attempt = 0
    let polling = retry.start(stream: { Events { $0.finish() } }, poll: {
        attempt += 1
        switch attempt {
        case 1: throw PulseError.notReady
        case 2: throw URLError(.timedOut)
        case 3: return sample
        default: throw PulseError.unauthorized
        }
    })
    await polling.value
    check("当前轮询遇到 503 和超时继续重试，收到 401 才停止",
          changes == [.connecting, .offline, .live, .unauthorized] && retry.snapshot == sample && !retry.isRunning)

    let live = PulseFeed()
    changes.removeAll()
    live.onChange = { changes.append($0.link) }
    let streaming = live.start(stream: {
        Events { sender in
            sender.yield(sample)
            sender.finish(throwing: URLError(.networkConnectionLost))
        }
    }, poll: { throw PulseError.unauthorized })
    await streaming.value
    check("当前事件流断开后仍能回退到轮询，保留最后一次快照",
          changes == [.live, .offline, .unauthorized] && live.snapshot == sample && !live.isRunning)
}

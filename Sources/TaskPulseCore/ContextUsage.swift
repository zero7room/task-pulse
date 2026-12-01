import Foundation

/// A provider's latest measurement of the active context window.
package struct ContextUsage: Equatable, Encodable {
    package let usedTokens: Int?
    package let windowTokens: Int?
    package let percent: Int?
    package let estimated: Bool?

    package init(tokens: Int, window: Int? = nil, estimated: Bool = false) {
        usedTokens = tokens
        windowTokens = window
        percent = window.map { Int((100 * Double(min(tokens, $0)) / Double($0)).rounded()) }
        self.estimated = window != nil && estimated ? true : nil
    }

    init(reading: ClaudeContextReading) {
        usedTokens = reading.tokens
        windowTokens = reading.window
        percent = reading.percent
        estimated = nil
    }
}

/// The model and context measurements written by the optional Claude Code status line bridge.
struct ClaudeContextReading: Decodable {
    let observedAt: TimeInterval
    let modelID: String?
    let tokens: Int?
    let window: Int?
    let percent: Int?

    static func read(directory: URL, session: ClaudeSessionRecord, now: TimeInterval) -> Self? {
        let id = session.sessionId.utf8
        guard (1...128).contains(id.count), id.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        let file = directory.appendingPathComponent(session.sessionId + ".json")
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1024), data.count < 1024,
              let reading = try? JSONDecoder().decode(Self.self, from: data),
              reading.observedAt >= session.startedAt / 1000, reading.observedAt <= now + 2,
              reading.tokens.map({ $0 >= 0 }) != false,
              reading.window.map({ $0 > 0 }) != false,
              reading.percent.map({ (0...100).contains($0) }) != false else { return nil }
        return reading
    }
}

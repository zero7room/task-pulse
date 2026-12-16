import Foundation

struct MetadataLine: Decodable {
    let type: String
    let payload: ThreadMetadata
}

struct RolloutRecord: Decodable {
    let event: RolloutEvent
    let timestamp: TimeInterval?
    let turnID: String?

    private enum Key: String, CodingKey { case timestamp, payload, turn_id }

    init(from decoder: Decoder) throws {
        event = try RolloutEvent(from: decoder)
        let fields = try decoder.container(keyedBy: Key.self)
        let payload = try? fields.nestedContainer(keyedBy: Key.self, forKey: .payload)
        turnID = try payload?.decodeIfPresent(String.self, forKey: .turn_id)
        if let text = try? fields.decode(String.self, forKey: .timestamp) {
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
            timestamp = try? format.parse(text).timeIntervalSince1970
        } else {
            let value = try? fields.decode(Double.self, forKey: .timestamp)
            timestamp = value.flatMap { SessionTime.seconds.contains($0) ? $0 : nil }
        }
    }
}

enum RolloutEvent: Decodable {
    case start(String, TimeInterval), end(String)
    case user(String, canonical: Bool), comment(String)
    case call(ToolCall), output(String, summary: String)
    case context(ContextUsage?), ignored

    private enum Key: String, CodingKey {
        case type, payload, turn_id, started_at, message, item, role, phase, content, text
        case name, input, arguments, call_id, output
        case info, last_token_usage, total_tokens, model_context_window
    }
    private typealias Fields = KeyedDecodingContainer<Key>

    init(from decoder: Decoder) throws {
        let envelope = try decoder.container(keyedBy: Key.self)
        let kind = try envelope.decode(String.self, forKey: .type)
        if kind == "compacted" { self = .context(nil); return }
        guard kind == "event_msg" || kind == "response_item" else { self = .ignored; return }
        let fields = try envelope.nestedContainer(keyedBy: Key.self, forKey: .payload)
        let type = try fields.decode(String.self, forKey: .type)
        switch (kind, type) {
        case ("event_msg", "task_started"):
            guard let turn = try fields.decodeIfPresent(String.self, forKey: .turn_id) else { self = .ignored; return }
            // The cold-start scan also decodes this event directly. An unusable start
            // must not hide the last good turn when replaying from the end of the file.
            let start = try fields.decode(Double.self, forKey: .started_at)
            guard SessionTime.seconds.contains(start) else {
                throw DecodingError.dataCorruptedError(forKey: .started_at, in: fields, debugDescription: "Invalid turn start")
            }
            self = .start(turn, start)
        case ("event_msg", "task_complete"), ("event_msg", "turn_aborted"):
            guard let turn = try fields.decodeIfPresent(String.self, forKey: .turn_id) else { self = .ignored; return }
            self = .end(turn)
        case ("event_msg", "token_count"):
            if let info = try? fields.nestedContainer(keyedBy: Key.self, forKey: .info),
               let last = try? info.nestedContainer(keyedBy: Key.self, forKey: .last_token_usage),
               let tokens = try? last.decode(Int.self, forKey: .total_tokens), tokens >= 0 {
                let window = try? info.decode(Int.self, forKey: .model_context_window)
                self = .context(ContextUsage(tokens: tokens, window: window.flatMap { $0 > 0 ? $0 : nil }))
            } else {
                // A rate-limit-only update carries no new context measurement.
                self = .ignored
            }
        case ("event_msg", "context_compacted"):
            self = .context(nil)
        case ("event_msg", "user_message"):
            self = .user(try fields.decode(String.self, forKey: .message), canonical: true)
        case ("event_msg", "agent_message"):
            self = try Self.commentary(fields, textKey: .message)
        case ("event_msg", "item_completed"):
            let item = try fields.nestedContainer(keyedBy: Key.self, forKey: .item)
            switch try item.decode(String.self, forKey: .type) {
            case "UserMessage": self = .user(try Self.content(item), canonical: true)
            case "AgentMessage": self = try Self.commentary(item)
            default: self = .ignored
            }
        case ("response_item", "message"):
            switch try fields.decode(String.self, forKey: .role) {
            case "user": self = .user(try Self.content(fields), canonical: false)
            case "assistant": self = try Self.commentary(fields)
            default: self = .ignored
            }
        case ("response_item", "function_call"), ("response_item", "custom_tool_call"):
            let id = try fields.decode(String.self, forKey: .call_id)
            let name = try fields.decode(String.self, forKey: .name)
            let input = try fields.decodeIfPresent(String.self, forKey: type == "function_call" ? .arguments : .input)
            self = .call(ToolCall(id: id, name: name, input: input ?? ""))
        case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
            let id = try fields.decode(String.self, forKey: .call_id)
            // An output of an unexpected shape still closes the call; it only loses its summary.
            self = .output(id, summary: StepText.resultSummary(Self.outputText(fields)))
        default:
            self = .ignored
        }
    }

    private static func content(_ fields: Fields, allParts: Bool = false) throws -> String {
        var texts = [String]()
        var parts = try fields.nestedUnkeyedContainer(forKey: .content)
        while !parts.isAtEnd {
            let item = try parts.nestedContainer(keyedBy: Key.self)
            if let text = try item.decodeIfPresent(String.self, forKey: .text), !text.isEmpty {
                if !allParts { return text }
                texts.append(text)
            }
        }
        return texts.joined(separator: "\n")
    }

    /// Output text as a plain string, an object with a string `content`, or a list of text parts.
    private static func outputText(_ fields: Fields) -> String? {
        if let text = try? fields.decode(String.self, forKey: .output) { return text }
        if let object = try? fields.nestedContainer(keyedBy: Key.self, forKey: .output) {
            if let text = try? object.decode(String.self, forKey: .content) { return text }
            return try? content(object)
        }
        if var parts = try? fields.nestedUnkeyedContainer(forKey: .output) {
            while !parts.isAtEnd {
                guard let part = try? parts.nestedContainer(keyedBy: Key.self) else { return nil }
                if let text = try? part.decodeIfPresent(String.self, forKey: .text), !text.isEmpty { return text }
            }
        }
        return nil
    }

    private static func commentary(_ fields: Fields, textKey: Key? = nil) throws -> Self {
        guard try fields.decodeIfPresent(String.self, forKey: .phase) == "commentary" else { return .ignored }
        let text = try textKey.map { try fields.decode(String.self, forKey: $0) } ?? content(fields, allParts: true)
        return .comment(text)
    }
}

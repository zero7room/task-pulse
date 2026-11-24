import Foundation

/// A parsed HTTP/1.1 request. Only what the read-only LAN API needs.
package struct HTTPRequest: Equatable {
    package let method: String
    /// Path without the query string.
    package let path: String
    /// Header names lowercased.
    package let headers: [String: String]
    package let body: Data

    package init(method: String, path: String, headers: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

package enum HTTPParse: Equatable {
    case incomplete
    /// The request cannot be served; answer with this status and close.
    case invalid(Int)
    case complete(HTTPRequest)
}

package enum HTTPParser {
    package static let maxHead = 16 * 1024
    package static let maxBody = 4 * 1024

    package static func parse(_ buffer: Data) -> HTTPParse {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = buffer.range(of: separator) else {
            return buffer.count > maxHead ? .invalid(431) : .incomplete
        }
        guard end.lowerBound <= maxHead,
              let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid(431) }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1."), requestLine[1].hasPrefix("/") else { return .invalid(400) }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400) }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty else { return .invalid(400) }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if headers["transfer-encoding"] != nil { return .invalid(411) }
        let length: Int
        if let declared = headers["content-length"] {
            guard let n = Int(declared), n >= 0 else { return .invalid(400) }
            length = n
        } else {
            length = 0
        }
        guard length <= maxBody else { return .invalid(413) }
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return .incomplete }
        let target = requestLine[1]
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        return .complete(HTTPRequest(method: String(requestLine[0]), path: path, headers: headers,
                                     body: Data(buffer[bodyStart..<(bodyStart + length)])))
    }
}

package struct HTTPResponse: Equatable {
    package let status: Int
    package var headers: [(String, String)]
    package let body: Data

    package init(status: Int, headers: [(String, String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.status == rhs.status && lhs.body == rhs.body
            && lhs.headers.map { "\($0.0):\($0.1)" } == rhs.headers.map { "\($0.0):\($0.1)" }
    }

    package static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    package static func json<T: Encodable>(_ status: Int, _ value: T, extra: [(String, String)] = []) -> HTTPResponse {
        let body = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: [("Content-Type", "application/json; charset=utf-8")] + extra, body: body)
    }

    package func header(_ name: String) -> String? {
        headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    /// Full response for a one-shot exchange. The connection closes after it.
    package var serialized: Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// Head for an event stream: no length, the body ends when the connection closes.
    package static let streamHead = Data(("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\n"
                                          + "Cache-Control: no-store\r\nConnection: close\r\nX-Accel-Buffering: no\r\n\r\n").utf8)

    package static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 408: return "Request Timeout"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 429: return "Too Many Requests"
        case 431: return "Request Header Fields Too Large"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }
}

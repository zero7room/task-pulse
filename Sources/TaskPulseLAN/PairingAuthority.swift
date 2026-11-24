import CryptoKit
import Foundation

/// Pairing code, issued tokens and the wrong-code limiter. Not thread-safe: the server
/// touches it only from its own queue.
///
/// - The 6-digit code survives restarts (UserDefaults) so the phone and the watch can pair at any time.
/// - Tokens are 256-bit random values; only their SHA-256 is stored.
/// - Resetting the code also revokes every token: "reset" means "nobody is paired any more".
/// - At most `maxFailures` wrong codes per `window` seconds, counted across all peers so that
///   rotating addresses does not buy more guesses. While limited, the code is not even compared.
package final class PairingAuthority {
    package static let maxFailures = 5
    package static let window: TimeInterval = 60
    package static let maxTokens = 16

    package static let codeKey = "lanPairingCode"
    package static let tokensKey = "lanTokenHashes"

    package enum Outcome: Equatable {
        case paired(token: String)
        case invalid
        case rateLimited(retryAfter: Int)
    }

    private let defaults: UserDefaults
    package private(set) var code: String
    private var tokenHashes: [String]
    private var failures: [TimeInterval] = []

    package init(defaults: UserDefaults) {
        self.defaults = defaults
        tokenHashes = defaults.stringArray(forKey: Self.tokensKey) ?? []
        if let saved = defaults.string(forKey: Self.codeKey), Self.isWellFormed(saved) {
            code = saved
        } else {
            code = Self.newCode()
            defaults.set(code, forKey: Self.codeKey)
        }
    }

    package var pairedCount: Int { tokenHashes.count }

    package func pair(code attempt: String, now: TimeInterval) -> Outcome {
        failures.removeAll { now - $0 >= Self.window }
        if failures.count >= Self.maxFailures, let oldest = failures.first {
            return .rateLimited(retryAfter: max(1, Int((oldest + Self.window - now).rounded(.up))))
        }
        guard Self.isWellFormed(attempt), Self.constantTimeEqual(attempt, code) else {
            failures.append(now)
            return .invalid
        }
        let token = Self.newToken()
        tokenHashes.append(Self.hash(token))
        if tokenHashes.count > Self.maxTokens { tokenHashes.removeFirst(tokenHashes.count - Self.maxTokens) }
        defaults.set(tokenHashes, forKey: Self.tokensKey)
        return .paired(token: token)
    }

    /// Accepts `Bearer <token>` for a token issued since the last reset.
    package func authorize(_ authorization: String?) -> Bool {
        guard let authorization, authorization.hasPrefix("Bearer ") else { return false }
        let token = authorization.dropFirst(7).trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty, token.count <= 128 else { return false }
        return tokenHashes.contains(Self.hash(token))
    }

    /// New code, all paired devices revoked, limiter cleared.
    @discardableResult
    package func reset() -> String {
        var next = Self.newCode()
        while next == code { next = Self.newCode() }
        code = next
        tokenHashes = []
        failures = []
        defaults.set(code, forKey: Self.codeKey)
        defaults.set(tokenHashes, forKey: Self.tokensKey)
        return code
    }

    static func isWellFormed(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func newCode() -> String {
        var rng = SystemRandomNumberGenerator() // arc4random: cryptographically secure on Apple platforms
        return String(format: "%06d", Int.random(in: 0..<1_000_000, using: &rng))
    }

    static func newToken() -> String {
        var rng = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}

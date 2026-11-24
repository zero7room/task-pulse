import Foundation
import Security

/// A Mac this device has paired with. The token is a secret: it lives in the Keychain on the
/// phone and reaches the watch only through WatchConnectivity.
public struct PairedMac: Codable, Equatable, Sendable {
    public let serverId: String
    public var name: String
    /// Last resolved address. Refreshed from Bonjour on the phone when the Mac's IP changes.
    public var host: String
    public var port: Int
    public let token: String
    public let pairedAt: Date

    public init(serverId: String, name: String, host: String, port: Int, token: String, pairedAt: Date = Date()) {
        self.serverId = serverId
        self.name = name
        self.host = host
        self.port = port
        self.token = token
        self.pairedAt = pairedAt
    }

    public var baseURL: URL? { PulseAddress.baseURL(host: host, port: port) }

    public var client: PulseClient? { baseURL.map { PulseClient(baseURL: $0, token: token) } }
}

/// Keychain storage for the one Mac this device follows.
public struct PairingStore: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "local.taskpulse.pairing", account: String = "current") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func load() -> PairedMac? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(PairedMac.self, from: data)
    }

    @discardableResult
    public func save(_ mac: PairedMac) -> Bool {
        guard let data = try? JSONEncoder().encode(mac) else { return false }
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        // Readable after first unlock so a background refresh can still reach the Mac.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// What the iPhone sends to the watch through WatchConnectivity's application context.
/// The latest context replaces the previous one, so it always carries the full state.
public struct WatchPayload: Codable, Equatable, Sendable {
    public let pairedMac: PairedMac?
    public let snapshot: WireSnapshot?
    /// Phone clock when the phone received `snapshot`.
    public let receivedAt: Date?
    /// True when the phone's last request to the Mac failed.
    public let macOffline: Bool

    public init(pairedMac: PairedMac?, snapshot: WireSnapshot?, receivedAt: Date?, macOffline: Bool) {
        self.pairedMac = pairedMac
        self.snapshot = snapshot
        self.receivedAt = receivedAt
        self.macOffline = macOffline
    }

    public static let contextKey = "payload"

    public func encoded() throws -> [String: Any] { [Self.contextKey: try JSONEncoder().encode(self)] }

    public static func decode(_ context: [String: Any]) -> WatchPayload? {
        guard let data = context[contextKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchPayload.self, from: data)
    }
}

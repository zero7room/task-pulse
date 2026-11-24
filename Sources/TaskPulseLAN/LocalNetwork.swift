import Foundation
import Network

/// Which peer addresses may talk to the LAN service: loopback, private IPv4 ranges,
/// IPv4 link-local, IPv6 link-local and unique-local. Everything else is refused,
/// including carrier-grade NAT (100.64/10) and public addresses.
package enum LocalNetwork {
    package static func isLocal(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case .ipv4(let address): return isLocal(ipv4: [UInt8](address.rawValue))
        case .ipv6(let address): return isLocal(ipv6: [UInt8](address.rawValue))
        case .name: return false
        @unknown default: return false
        }
    }

    /// For tests and logs: parses a literal such as "192.168.1.2", "fe80::1%en0" or "::ffff:10.0.0.1".
    package static func isLocal(_ literal: String) -> Bool {
        if let v4 = IPv4Address(literal) { return isLocal(ipv4: [UInt8](v4.rawValue)) }
        if let v6 = IPv6Address(literal) { return isLocal(ipv6: [UInt8](v6.rawValue)) }
        return false
    }

    static func isLocal(ipv4 b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        switch (b[0], b[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): return true
        case (172, let second): return (16...31).contains(second)
        default: return false
        }
    }

    static func isLocal(ipv6 b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }                   // ::1
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {             // ::ffff:a.b.c.d
            return isLocal(ipv4: Array(b[12..<16]))
        }
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }                              // fe80::/10
        if (b[0] & 0xfe) == 0xfc { return true }                                              // fc00::/7
        return false
    }

    /// Printable peer address for logs and the router.
    package static func describe(_ endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address): return "\(address)"
        case .name(let name, _): return name
        @unknown default: return nil
        }
    }
}

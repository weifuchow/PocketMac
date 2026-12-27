import Foundation
import Darwin
import Network
import SystemConfiguration

/// A single physical interface and IPv4 subnet. Never bind INADDR_ANY or a VPN.
struct LAN: Hashable, Identifiable {
    let device: String
    let wifi: Bool
    let address: String
    let mask: UInt32
    var id: String { "\(device)/\(address)/\(mask)" }
    var label: String { (wifi ? "Wi-Fi" : "以太网") + " · " + address }
    var authority: String { "\(address):\(Server.lanPort)" }
    var url: String { "http://" + authority }

    static func number(_ address: String) -> UInt32? {
        var raw = in_addr()
        guard inet_pton(AF_INET, address, &raw) == 1 else { return nil }
        return UInt32(bigEndian: raw.s_addr)
    }
    static func privateAddress(_ ip: UInt32) -> Bool {
        ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8
    }
    func contains(_ remote: String) -> Bool {
        guard let localIP = Self.number(address),
              let peer = Self.number(remote),
              Self.privateAddress(localIP), Self.privateAddress(peer),
              mask >= 0xff000000, (localIP & mask) == (peer & mask) else { return false }
        return true
    }
    func accepts(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host,_) = endpoint, case let .ipv4(ip) = host else { return false }
        return contains(ip.rawValue.map { String($0) }.joined(separator:"."))
    }
    static func available() -> [LAN] {
        var adapters = [String:Bool]()
        for adapter in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
            guard let device = SCNetworkInterfaceGetBSDName(adapter) as String?, device.hasPrefix("en"),
                  let kind = SCNetworkInterfaceGetInterfaceType(adapter) as String?,
                  kind == "IEEE80211" || kind == "Ethernet" else { continue }
            adapters[device] = kind == "IEEE80211"
        }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [] }
        defer { freeifaddrs(first) }
        var result = Set<LAN>()
        for cursor in sequence(first:first, next: { $0.pointee.ifa_next }) {
            let row = cursor.pointee
            let name = String(cString:row.ifa_name)
            guard let wifi = adapters[name], let addr = row.ifa_addr, let netmask = row.ifa_netmask,
                  addr.pointee.sa_family == AF_INET, row.ifa_flags & UInt32(IFF_UP) != 0,
                  row.ifa_flags & UInt32(IFF_RUNNING) != 0 else { continue }
            let ip = addr.withMemoryRebound(to:sockaddr_in.self,capacity:1) { $0.pointee.sin_addr }
            let mask = netmask.withMemoryRebound(to:sockaddr_in.self,capacity:1) { UInt32(bigEndian:$0.pointee.sin_addr.s_addr) }
            let address = withUnsafeBytes(of:ip.s_addr) { $0.map {String($0)}.joined(separator:".") }
            let entry = LAN(device:name,wifi:wifi,address:address,mask:mask)
            if entry.contains(address) { result.insert(entry) }
        }
        return result.sorted { a,b in a.wifi == b.wifi ? a.id < b.id : a.wifi }
    }
}

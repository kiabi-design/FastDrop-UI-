import Foundation
import Darwin

enum NetworkInfo {
    /// Локальные IPv4-адреса (Wi-Fi, точка доступа). Сотовые и VPN-интерфейсы пропускаем.
    static func localIPv4Addresses() -> [String] {
        var result: [String] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = cursor {
            defer { cursor = cur.pointee.ifa_next }

            guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(bitPattern: cur.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }

            let name = String(cString: cur.pointee.ifa_name).lowercased()
            let skip = ["pdp_ip", "utun", "ipsec", "awdl", "llw", "ap1", "gif", "stf"]
            if skip.contains(where: { name.hasPrefix($0) }) { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let rc = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            if rc == 0 {
                let ip = String(cString: host)
                if !result.contains(ip) { result.append(ip) }
            }
        }
        return result
    }
}

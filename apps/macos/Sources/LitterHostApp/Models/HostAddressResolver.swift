import Foundation
import SystemConfiguration

struct HostAddressResolver {
    struct ResolvedAddresses {
        let lanURL: String
        let tailscaleURL: String
    }

    static func resolve(port: UInt16) -> ResolvedAddresses {
        var lanIP: String?
        var tailscaleIP: String?

        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else {
            return ResolvedAddresses(
                lanURL: "ws://localhost:\(port)",
                tailscaleURL: ""
            )
        }
        defer { freeifaddrs(pointer) }

        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = current {
            let interface = entry.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoopback, let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else {
                current = interface.ifa_next
                continue
            }

            let name = String(cString: interface.ifa_name)
            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                address,
                socklen_t(address.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else {
                current = interface.ifa_next
                continue
            }

            let ip = String(cString: hostBuffer)
            if ip.hasPrefix("100.") {
                tailscaleIP = tailscaleIP ?? ip
            } else if isPrivateIPv4(ip) {
                lanIP = preferredLANAddress(current: lanIP, candidate: ip, interfaceName: name)
            }

            current = interface.ifa_next
        }

        return ResolvedAddresses(
            lanURL: "ws://\(lanIP ?? "localhost"):\(port)",
            tailscaleURL: tailscaleIP.map { "ws://\($0):\(port)" } ?? ""
        )
    }

    private static func preferredLANAddress(current: String?, candidate: String, interfaceName: String) -> String {
        guard let current else { return candidate }
        if interfaceName == "en0" || interfaceName == "en1" {
            return candidate
        }
        return current
    }

    private static func isPrivateIPv4(_ ip: String) -> Bool {
        ip.hasPrefix("10.") || ip.hasPrefix("192.168.") || ip.hasPrefix("172.16.") ||
            ip.hasPrefix("172.17.") || ip.hasPrefix("172.18.") || ip.hasPrefix("172.19.") ||
            ip.hasPrefix("172.20.") || ip.hasPrefix("172.21.") || ip.hasPrefix("172.22.") ||
            ip.hasPrefix("172.23.") || ip.hasPrefix("172.24.") || ip.hasPrefix("172.25.") ||
            ip.hasPrefix("172.26.") || ip.hasPrefix("172.27.") || ip.hasPrefix("172.28.") ||
            ip.hasPrefix("172.29.") || ip.hasPrefix("172.30.") || ip.hasPrefix("172.31.")
    }
}

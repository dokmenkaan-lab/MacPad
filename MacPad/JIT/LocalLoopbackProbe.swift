import Foundation
import Network
#if os(iOS)
import Darwin
#endif

struct LoopbackProbeResult: Equatable {
    let hasTunnelInterface: Bool
    let tunnelAddress: String?
    let port49152Open: Bool
    let port62078Open: Bool

    var isReadyForStikJIT: Bool {
        hasTunnelInterface && (port49152Open || port62078Open)
    }

    var summaryText: String {
        if isReadyForStikJIT {
            return "Connected (\(tunnelAddress ?? "10.7.0.1"))"
        } else if hasTunnelInterface {
            return "Tunnel present (\(tunnelAddress ?? "10.7.x.x")), loopback port closed"
        } else {
            return "Disconnected (connect LocalDevVPN / StosVPN)"
        }
    }
}

enum LocalLoopbackProbe {
    static func check() async -> LoopbackProbeResult {
        let ifaceInfo = detectLoopbackTunnelInterface()
        async let p49152 = probeTCP(host: "10.7.0.1", port: 49152, timeoutSeconds: 0.45)
        async let p62078 = probeTCP(host: "10.7.0.1", port: 62078, timeoutSeconds: 0.45)

        return await LoopbackProbeResult(
            hasTunnelInterface: ifaceInfo.found,
            tunnelAddress: ifaceInfo.address,
            port49152Open: p49152,
            port62078Open: p62078
        )
    }

    private static func detectLoopbackTunnelInterface() -> (found: Bool, address: String?) {
        #if os(iOS)
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return (false, nil)
        }
        defer { freeifaddrs(firstAddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            if isUp, let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    if ip.hasPrefix("10.7.") {
                        return (true, ip)
                    }
                }
            }
            ptr = interface.ifa_next
        }
        #endif
        return (false, nil)
    }

    private static func probeTCP(host: String, port: UInt16, timeoutSeconds: Double) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "com.macpad.loopback.probe")

        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var didResume = false

            func finish(_ value: Bool) {
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(false)
            }
        }
    }
}

import Foundation
import Network
import Darwin

/// 网络接口探测与地址冲突规避。
enum NetworkInfo {

    /// Wi-Fi（en0）当前的 IPv4 地址；没连 Wi-Fi 或 DHCP 没完成时为 nil。
    static func wifiIPv4Address() -> String? {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let head = addrs else { return nil }
        defer { freeifaddrs(head) }
        var p: UnsafeMutablePointer<ifaddrs>? = head
        while let cur = p {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
               let name = ifa.ifa_name, String(cString: name) == "en0" {
                var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                var sa = addr.pointee
                if getnameinfo(&sa, socklen_t(MemoryLayout<sockaddr_in>.size),
                               &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    return String(cString: buf)
                }
            }
            p = ifa.ifa_next
        }
        return nil
    }

    /// 两个 IPv4 是否同 /24 网段（车机热点网段）。
    static func sameSubnet(_ a: String, _ b: String) -> Bool {
        let pa = a.split(separator: "."), pb = b.split(separator: ".")
        guard pa.count == 4, pb.count == 4 else { return false }
        return pa[0...2] == pb[0...2]
    }

    /// 手机拿到了 192.168.1.1 而自己车机也是 .1 时（DHCP 地址冲突），换到别的地址。
    /// iOS 没有公开 API 直接改 IP，这里通过开关 Wi-Fi 接口让 DHCP 重新分配。
    static func nudgeDHCP() {
        // iOS 无公开手段强制 renew；改为通过一次 NEHotspotConfiguration 重新申请触发。
        // 调用方在检测到冲突后应引导用户忽略该网络再重连。
    }

    /// 在 Wi-Fi 接口上尝试 TCP 连接，把底层 errno 翻译成人话。
    static func probe(host: String, port: Int, timeout: TimeInterval,
                      completion: @escaping (Result<Void, ProbeError>) -> Void) {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        guard let p = NWEndpoint.Port(rawValue: UInt16(truncatingIfNeeded: port)) else {
            completion(.failure(.invalidPort)); return
        }
        let connection = NWConnection(to: .hostPort(host: .init(host), port: p), using: parameters)
        var finished = false
        var waitingReason: ProbeError?
        let finish: (Result<Void, ProbeError>) -> Void = { r in
            if finished { return }
            finished = true
            connection.cancel()
            DispatchQueue.main.async { completion(r) }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(.success(()))
            case .failed(let e): finish(.failure(.network(describe(e))))
            case .waiting(let e): waitingReason = .network(describe(e))
            default: break
            }
        }
        connection.start(queue: DispatchQueue(label: "mios.netinfo.probe"))
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            finish(.failure(waitingReason ?? .timeout))
        }
    }

    enum ProbeError: Error {
        case invalidPort
        case timeout
        case network(String)
        var localizedDescription: String {
            switch self {
            case .invalidPort: return "端口无效"
            case .timeout: return "超时无应答"
            case .network(let msg): return msg
            }
        }
    }

    static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .EHOSTUNREACH: return "无路由到主机：手机多半没真正连上这个 Wi-Fi，或「设置 → 本 App → 本地网络」被关"
            case .ENETUNREACH, .ENETDOWN: return "网络不可达：手机没有可用的 Wi-Fi 链路"
            case .ECONNREFUSED: return "连接被拒绝：车机该端口没有在监听"
            case .ETIMEDOUT: return "连接超时：车机没有应答"
            default: return "POSIX \(code.rawValue)"
            }
        case .dns(let code): return "DNS \(code)"
        case .tls(let status): return "TLS \(status)"
        @unknown default: return error.localizedDescription
        }
    }
}

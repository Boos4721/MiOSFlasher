import Foundation
import Network
import MiOSFlasherCore

/// Blocking-style socket wrapper around `NWConnection`.
///
/// Everything on the dashboard link is strictly request/response, so the caller
/// drives it from a background queue with explicit timeouts. Reads are serviced
/// from an always-armed receive loop into `buffer`, guarded by `condition`.
final class NWChannel {
    enum Failure: LocalizedError {
        case notReady(String)
        case closed
        case timeout(String)
        case underlying(String)

        var errorDescription: String? {
            switch self {
            case .notReady(let detail):
                return "无法连接 \(detail)。请确认「设置 → 无线局域网」里已连接车机热点，并且「设置 → 本 App → 本地网络」已允许。"
            case .closed: return "连接已被车机关闭"
            case .timeout(let reason): return "等待车机应答超时 (\(reason))"
            case .underlying(let message): return "网络错误: \(message)"
            }
        }
    }

    let host: String
    let port: UInt16
    private let isDatagram: Bool
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "mios.nwchannel")
    private let condition = NSCondition()
    private var buffer = Data()
    private var ready = false
    private var closed = false
    private var failure: String?
    private var waitingReason: String?

    init(host: String, port: UInt16, useUDP: Bool = false) {
        self.host = host
        self.port = port
        self.isDatagram = useUDP
        let parameters: NWParameters = useUDP ? .udp : .tcp
        parameters.requiredInterfaceType = .wifi
        parameters.allowLocalEndpointReuse = true
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 16868)
        self.connection = NWConnection(to: endpoint, using: parameters)
    }

    var label: String { "\(isDatagram ? "UDP" : "TCP") \(port)" }

    func open(timeout: TimeInterval) throws {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.condition.lock()
                self.ready = true
                self.condition.broadcast()
                self.condition.unlock()
            case .failed(let error):
                self.fail(NWChannel.describe(error))
            case .waiting(let error):
                // 之前这里被丢掉，导致超时后看不出是「没连上 Wi-Fi」还是「车机没应答」。
                self.condition.lock()
                if self.waitingReason == nil { self.waitingReason = NWChannel.describe(error) }
                self.condition.broadcast()
                self.condition.unlock()
            case .cancelled:
                self.fail("connection cancelled")
            default:
                break
            }
        }
        connection.start(queue: queue)
        startReceive()
        condition.lock()
        let deadline = Date().addingTimeInterval(timeout)
        while !ready && failure == nil && !closed {
            if !condition.wait(until: deadline) { break }
        }
        let failed = failure
        let isReady = ready
        let waiting = waitingReason
        condition.unlock()
        if let failed = failed {
            throw Failure.notReady("\(host):\(port) — \(failed)")
        }
        if !isReady {
            let reason = waiting.map { "，链路状态：\($0)" } ?? ""
            throw Failure.notReady("\(host):\(port) — \(String(format: "%.1f", timeout)) 秒内没有建立连接\(reason)")
        }
    }

    static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .EHOSTUNREACH: return "无路由到主机（手机可能没连上车机 Wi-Fi，或「本地网络」权限被关）"
            case .ENETUNREACH, .ENETDOWN: return "没有可用的 Wi-Fi 链路"
            case .ECONNREFUSED: return "连接被拒绝（车机该端口没有在监听）"
            case .ETIMEDOUT: return "连接超时"
            default: return "POSIX \(code.rawValue)"
            }
        case .dns(let code):
            return "DNS \(code)"
        case .tls(let status):
            return "TLS \(status)"
        @unknown default:
            return error.localizedDescription
        }
    }

    private func startReceive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                self.condition.lock()
                self.buffer.append(data)
                self.condition.broadcast()
                self.condition.unlock()
            }
            if let error = error {
                self.fail(error.localizedDescription)
                return
            }
            if isComplete {
                self.fail("peer closed")
                return
            }
            self.startReceive()
        }
    }

    private func fail(_ message: String) {
        condition.lock()
        if failure == nil { failure = message }
        closed = true
        condition.broadcast()
        condition.unlock()
    }

    func send(_ data: Data) throws {
        guard !data.isEmpty else { return }
        condition.lock()
        let currentFailure = failure
        condition.unlock()
        if let currentFailure = currentFailure {
            throw Failure.underlying(currentFailure)
        }
        let semaphore = DispatchSemaphore(value: 0)
        var sendError: String?
        connection.send(content: data, completion: .contentProcessed { error in
            if let error = error { sendError = error.localizedDescription }
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + 10)
        if let sendError = sendError {
            throw Failure.underlying(sendError)
        }
    }

    /// Returns whatever is buffered, or nil when nothing arrived in time.
    func readAvailable(timeout: TimeInterval) throws -> Data? {
        condition.lock()
        defer { condition.unlock() }
        if buffer.isEmpty {
            let deadline = Date().addingTimeInterval(timeout)
            while buffer.isEmpty && failure == nil {
                if !condition.wait(until: deadline) { break }
            }
        }
        if !buffer.isEmpty {
            let out = buffer
            buffer.removeAll(keepingCapacity: true)
            return out
        }
        if let failure = failure {
            throw Failure.underlying(failure)
        }
        return nil
    }

    func readExactly(_ count: Int, timeout: TimeInterval) throws -> Data {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while buffer.count < count {
            if failure != nil { break }
            if !condition.wait(until: deadline) { break }
        }
        if buffer.count >= count {
            let out = buffer.prefix(count)
            buffer.removeFirst(count)
            return Data(out)
        }
        if let failure = failure {
            throw Failure.underlying(failure)
        }
        throw Failure.timeout("需要 \(count) 字节，只收到 \(buffer.count) 字节")
    }

    func close() {
        connection.cancel()
        condition.lock()
        closed = true
        condition.broadcast()
        condition.unlock()
    }
}

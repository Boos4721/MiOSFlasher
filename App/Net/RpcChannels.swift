import Foundation
import MiOSFlasherCore

/// MTH1 over TCP 16869: 4-byte little-endian length prefix + packet.
final class TcpRpcChannel: RpcChannel {
    private let channel: NWChannel

    var label: String { "TCP \(channel.port)" }

    init(host: String, port: UInt16 = UInt16(MthClient.defaultPort)) {
        channel = NWChannel(host: host, port: port)
    }

    func open(timeout: TimeInterval = 4.5) throws {
        try channel.open(timeout: timeout)
    }

    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        var framed = Data()
        let length = UInt32(packet.count)
        framed.append(UInt8(length & 0xFF))
        framed.append(UInt8((length >> 8) & 0xFF))
        framed.append(UInt8((length >> 16) & 0xFF))
        framed.append(UInt8((length >> 24) & 0xFF))
        framed.append(contentsOf: packet)
        try channel.send(framed)

        let header = try channel.readExactly(4, timeout: timeout)
        let bytes = [UInt8](header)
        let responseLength = Int(bytes.u32le(at: 0))
        guard responseLength >= 24 && responseLength <= 4096 else {
            throw NinebotError.transport("TCP 16869 返回帧长度异常: \(responseLength)")
        }
        let body = try channel.readExactly(responseLength, timeout: timeout)
        return [UInt8](body)
    }

    func close() {
        channel.close()
    }
}

/// MTH1 over UDP 16869 (the dashboard's fallback transport; the firmware
/// defaults to it, so the theme service tries it first).
final class UdpRpcChannel: RpcChannel {
    private let channel: NWChannel
    private let attempts: Int

    var label: String { "UDP \(channel.port)" }

    init(host: String, port: UInt16 = UInt16(MthClient.defaultPort), attempts: Int = 5) {
        channel = NWChannel(host: host, port: port, useUDP: true)
        self.attempts = attempts
    }

    func open(timeout: TimeInterval = 2.0) throws {
        try channel.open(timeout: timeout)
    }

    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        var lastError: Error?
        for _ in 0..<attempts {
            do {
                try channel.send(Data(packet))
                let deadline = Date().addingTimeInterval(timeout)
                while Date() < deadline {
                    let remaining = max(0.05, deadline.timeIntervalSinceNow)
                    guard let response = try channel.readAvailable(timeout: remaining) else { break }
                    let bytes = [UInt8](response)
                    if bytes.count >= 24, bytes.u32le(at: 0) == MthClient.magic {
                        return bytes
                    }
                }
                lastError = NWChannel.Failure.timeout("UDP 16869")
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NinebotError.transport("UDP 16869 通信失败")
    }

    func close() {
        channel.close()
    }
}

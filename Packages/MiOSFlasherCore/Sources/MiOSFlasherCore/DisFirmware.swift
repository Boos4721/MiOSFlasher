import Foundation

/// M3 DIS (board 0x01) firmware container validation and IAP packet planning.
/// Protocol facts (BEGIN=size only, 128B WRITE packets acked one by one,
/// status=5 retransmit, CRC = one's-complement byte sum, RESET) follow the
/// public NinebotDebug-iOS reference (MIT); no code or firmware is bundled.
public struct DisFirmwareInfo: Equatable, Sendable {
    public let size: Int
    public let plainSize: Int
    public let label: String
    public let versionLabel: String?
    public let crc32: UInt32
    public let iapChecksum: UInt32
    public let packetCount: Int
    public let isExtendedLength: Bool
}

public enum DisFirmwareValidator {
    /// M3 DIS 582 stock/modified packages, plus the +400B state-machine variant.
    public static let acceptedSizes: Set<Int> = [437_568, 437_968]
    public static let packetLength = 128

    public static func validate(_ data: [UInt8]) throws -> DisFirmwareInfo {
        guard acceptedSizes.contains(data.count) else {
            throw NinebotError.validation(
                "DIS 包长度不符：\(data.count) B。M3 DIS 582 只接受 437568 B（状态机版 437968 B），已拦截，未发送任何数据。")
        }
        let plain = try NinebotTea.decrypt(data)
        guard plain.count == data.count - 4 else {
            throw NinebotError.validation("DIS 包解密长度异常，已拦截。")
        }
        guard contains(plain, Array("D2X2FCT".utf8)) else {
            throw NinebotError.validation("DIS 包内未找到 D2X2FCT 标签，可能不是 M3 DIS 固件，已拦截。")
        }
        return DisFirmwareInfo(
            size: data.count,
            plainSize: plain.count,
            label: "D2X2FCT",
            versionLabel: versionLabel(in: plain),
            crc32: CRC32.checksum(data),
            iapChecksum: UInt32(bitPattern: Int32(truncatingIfNeeded: NinebotFrame.iapCrc(data))),
            packetCount: (data.count + packetLength - 1) / packetLength,
            isExtendedLength: data.count == 437_968)
    }

    /// 128B packets; the final short packet is zero-padded to 128B.
    /// BEGIN size and IAP checksum always use the original unpadded bytes.
    public static func packet(_ data: [UInt8], index: Int) -> [UInt8] {
        let start = index * packetLength
        guard start < data.count else { return [] }
        var chunk = Array(data[start..<min(data.count, start + packetLength)])
        if chunk.count < packetLength {
            chunk.append(contentsOf: repeatElement(0, count: packetLength - chunk.count))
        }
        return chunk
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }

    private static func versionLabel(in plain: [UInt8]) -> String? {
        let marker = Array("Release-D2X".utf8)
        guard let start = firstIndex(of: marker, in: plain) else { return nil }
        var end = start
        while end < plain.count, plain[end] >= 0x20, plain[end] < 0x7F, end - start < 64 { end += 1 }
        return String(bytes: plain[start..<end], encoding: .ascii)
    }

    private static func firstIndex(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        for start in 0...(haystack.count - needle.count)
        where Array(haystack[start..<(start + needle.count)]) == needle { return start }
        return nil
    }
}

/// NinebotTea container cipher (TEA variant, CBC-like chaining, key rolling
/// every 1024B, trailing folded checksum). Decrypt-only validation use here;
/// encrypt exists for round-trip tests.
public enum NinebotTea {
    private static let defaultKey: [UInt8] = [
        0xFE, 0x80, 0x1C, 0xB2, 0xD1, 0xEF, 0x41, 0xA6,
        0xA4, 0x17, 0x31, 0xF5, 0xA0, 0x68, 0x24, 0xF0,
    ]
    private static let delta: UInt32 = 0x9E37_79B9
    private static let rounds = 32

    public static func decrypt(_ input: [UInt8]) throws -> [UInt8] {
        guard !input.isEmpty, input.count % 8 == 0 else {
            throw NinebotError.validation("DIS 加密包大小必须是 8 的倍数，已拦截。")
        }
        var plain = [UInt8](repeating: 0, count: input.count)
        var key = initialKey()
        var previous: (UInt32, UInt32) = (0, 0)
        var processed = 0
        var offset = 0
        while offset < input.count {
            if processed == 1024 { key = updateKey(key); processed = 0 }
            var y = readU32(input, offset)
            var z = readU32(input, offset + 4)
            var sum = delta &* UInt32(rounds)
            for _ in 0..<rounds {
                z = z &- (((y << 4) &+ key[2]) ^ (y &+ sum) ^ ((y >> 5) &+ key[3]))
                y = y &- (((z << 4) &+ key[0]) ^ (z &+ sum) ^ ((z >> 5) &+ key[1]))
                sum = sum &- delta
            }
            writeU32(&plain, offset, y ^ previous.0)
            writeU32(&plain, offset + 4, z ^ previous.1)
            previous = (readU32(input, offset), readU32(input, offset + 4))
            processed += 8
            offset += 8
        }
        let expected = readU32(plain, plain.count - 4)
        guard expected == checksum(plain, length: plain.count - 4) else {
            throw NinebotError.validation("DIS 包 TEA 尾部校验和不匹配，包已损坏或不是 NinebotTea 容器，已拦截。")
        }
        return Array(plain[0..<(plain.count - 4)])
    }

    public static func encrypt(_ input: [UInt8]) -> [UInt8] {
        var aligned = (input.count + 3) & ~3
        if aligned & 7 == 0 { aligned += 4 }
        var padded = [UInt8](repeating: 0, count: aligned)
        padded.replaceSubrange(0..<input.count, with: input)
        let value = checksum(padded, length: padded.count)
        padded.append(contentsOf: le32(value))
        var output = [UInt8](repeating: 0, count: padded.count)
        var key = initialKey()
        var previous: (UInt32, UInt32) = (0, 0)
        var processed = 0
        var offset = 0
        while offset + 8 <= padded.count {
            if processed == 1024 { key = updateKey(key); processed = 0 }
            var y = readU32(padded, offset) ^ previous.0
            var z = readU32(padded, offset + 4) ^ previous.1
            var sum: UInt32 = 0
            for _ in 0..<rounds {
                sum = sum &+ delta
                y = y &+ (((z << 4) &+ key[0]) ^ (z &+ sum) ^ ((z >> 5) &+ key[1]))
                z = z &+ (((y << 4) &+ key[2]) ^ (y &+ sum) ^ ((y >> 5) &+ key[3]))
            }
            writeU32(&output, offset, y)
            writeU32(&output, offset + 4, z)
            previous = (y, z)
            processed += 8
            offset += 8
        }
        return output
    }

    public static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF),
         UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private static func checksum(_ data: [UInt8], length: Int) -> UInt32 {
        var sum: UInt32 = 0
        var offset = 0
        while offset + 4 <= length {
            sum = sum &+ readU32(data, offset)
            offset += 4
        }
        let folded = ((sum >> 16) & 0xFFFF) | ((sum & 0xFFFF) << 16)
        return ~folded
    }

    private static func initialKey() -> [UInt32] { (0..<4).map { readU32(defaultKey, $0 * 4) } }

    private static func updateKey(_ key: [UInt32]) -> [UInt32] {
        (0..<4).map { index in
            var updated: UInt32 = 0
            for byteIndex in 0..<4 {
                let source = (key[index] >> UInt32(byteIndex * 8)) & 0xFF
                updated |= ((source &+ UInt32(index * 4 + byteIndex)) & 0xFF) << UInt32(byteIndex * 8)
            }
            return updated
        }
    }

    private static func readU32(_ data: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    private static func writeU32(_ data: inout [UInt8], _ offset: Int, _ value: UInt32) {
        guard offset >= 0, offset + 4 <= data.count else { return }
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }
}

import Foundation

/// Generic DIS (board 0x01) firmware container validation and IAP planning.
/// Accepts any plausible NinebotTea DIS package (not one hard-coded size):
/// the RAW header, code-length field and header CRC32 must all agree, and
/// the label/version identify the model line for risk grading. Protocol
/// facts (BEGIN=size only, 128B WRITE packets acked one by one, status=5
/// retransmit, CRC = one's-complement byte sum, RESET) follow the public
/// NinebotDebug-iOS reference (MIT); no code or firmware is bundled.
public enum DisRiskLevel: String, Equatable, Sendable {
    /// Known label at its stock size (still inherently high risk).
    case standard
    /// Known label but non-stock length (appended-code variant).
    case extended
    /// Recognised other model line, or unknown label / packaging variant:
    /// flashing needs an extra mismatch confirmation.
    case crossModel
}

public struct DisFirmwareInfo: Equatable, Sendable {
    public let size: Int
    public let plainSize: Int
    public let label: String
    public let modelHint: String
    public let versionLabel: String?
    public let crc32: UInt32
    public let headerCrc32: UInt32
    public let iapChecksum: UInt32
    public let packetCount: Int
    public let teaChecksumValid: Bool
    public let riskLevel: DisRiskLevel
    public let warnings: [String]

    public var isExtendedLength: Bool { riskLevel == .extended }
    public var requiresMismatchConfirm: Bool { riskLevel == .crossModel }
}

public enum DisFirmwareValidator {
    public static let packetLength = 128
    /// Plausible DIS container range; outside it the file is not a DIS
    /// package (TFT firmware, carplay images and r55-class blobs land far
    /// above this). Known samples: Mz3 line 418104/418576, M3 437568/437968.
    public static let sizeRange = 65_536...1_048_576
    /// Label -> (model hint, stock sizes). Unknown labels still validate
    /// structurally but grade crossModel.
    static let knownLabels: [String: (hint: String, stockSizes: Set<Int>)] = [
        "D2X2FCT": ("D2X_VCU 线（电摩 M3 / MMAX 同代）", [437_568]),
        "95PROVC1": ("95PRO/Mz3 线", [418_104]),
    ]

    public static func validate(_ data: [UInt8]) throws -> DisFirmwareInfo {
        guard sizeRange.contains(data.count), data.count % 8 == 0 else {
            throw NinebotError.validation(
                "DIS 包大小不合理：\(data.count) B。通用 DIS 包应在 64 KiB–1 MiB 且为 8 的倍数，已拦截，未发送任何数据。")
        }
        let decoded = try NinebotTea.decryptUnchecked(data)
        let plain = decoded.plain
        guard plain.count > 0x400 + 8,
              Array(plain[0..<4]) == Array("RAW ".utf8) else {
            throw NinebotError.validation("DIS 包头不是 RAW 容器，可能不是 DIS 固件，已拦截。")
        }
        let labelBytes = plain[4..<12].prefix { $0 != 0 }
        guard !labelBytes.isEmpty,
              labelBytes.allSatisfy({ $0 >= 0x21 && $0 < 0x7F }),
              let label = String(bytes: labelBytes, encoding: .ascii) else {
            throw NinebotError.validation("DIS 包标签无法识别，已拦截。")
        }
        let codeLength = Int(readU32(plain, 0x0C))
        let headerCrc = readU32(plain, 0x10)
        let codeStart = Int(readU32(plain, 0x18))
        guard codeStart == 0x400, codeLength == plain.count - codeStart else {
            throw NinebotError.validation(
                "DIS 包头长度字段不一致（代码长 \(codeLength)，明文 \(plain.count) B），包已损坏或非标准容器，已拦截。")
        }
        guard CRC32.checksum(plain[codeStart...]) == headerCrc else {
            throw NinebotError.validation("DIS 包头 CRC32 与代码区不匹配，包已损坏，已拦截。")
        }
        var warnings: [String] = []
        let known = knownLabels[label]
        let risk: DisRiskLevel
        if let known {
            if known.stockSizes.contains(data.count) {
                risk = .standard
            } else {
                risk = .extended
                warnings.append("长度 \(data.count) B 不是该标签的原厂长度（\(known.stockSizes.sorted().map(String.init).joined(separator: "/")) B），可能是追加代码变体，车机 BEGIN 可能拒绝超长包。")
            }
        } else {
            risk = .crossModel
            warnings.append("未知 DIS 标签 \(label)，无法确认车型线，刷错可能整车无法上电。")
        }
        var finalRisk = risk
        if !decoded.checksumValid, risk == .standard {
            // A stock-length package must carry the standard tail checksum;
            // mismatch there means corruption, not a packaging variant.
            throw NinebotError.validation("DIS 包 TEA 尾部校验和不匹配，包已损坏，已拦截。")
        }
        if !decoded.checksumValid {
            warnings.append("TEA 尾部校验和与标准口径不符（包头 CRC 仍自洽），属封装变体，需额外确认。")
            if finalRisk == .standard { finalRisk = .extended }
        }
        if known != nil, label != "D2X2FCT" {
            warnings.append("这是\(known!.hint)包，与电摩 M3 不是同一车型线；刷到不匹配车辆可能丢 P 档、开坐桶与灯光。")
            finalRisk = .crossModel
        }
        return DisFirmwareInfo(
            size: data.count,
            plainSize: plain.count,
            label: label,
            modelHint: known?.hint ?? "未知车型线",
            versionLabel: versionLabel(in: plain),
            crc32: CRC32.checksum(data[...]),
            headerCrc32: headerCrc,
            iapChecksum: UInt32(bitPattern: Int32(truncatingIfNeeded: NinebotFrame.iapCrc(data))),
            packetCount: (data.count + packetLength - 1) / packetLength,
            teaChecksumValid: decoded.checksumValid,
            riskLevel: finalRisk,
            warnings: warnings)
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

    private static func readU32(_ data: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    /// Version strings look like `5.70.9048((Release-D2X_VCU)6fa46363d)` or
    /// `2.37.8412((Release-Mz3)7625d545)`; surface the whole printable run.
    private static func versionLabel(in plain: [UInt8]) -> String? {
        let marker = Array("((Release-".utf8)
        guard let hit = firstIndex(of: marker, in: plain) else { return nil }
        var start = hit
        while start > 0, plain[start - 1] >= 0x20, plain[start - 1] < 0x7F,
              hit - start < 24 { start -= 1 }
        var end = hit
        while end < plain.count, plain[end] >= 0x20, plain[end] < 0x7F,
              end - start < 72 { end += 1 }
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
        let decoded = try decryptUnchecked(input)
        guard decoded.checksumValid else {
            throw NinebotError.validation("DIS 包 TEA 尾部校验和不匹配，包已损坏或不是 NinebotTea 容器，已拦截。")
        }
        return decoded.plain
    }

    /// Decrypt without rejecting on the trailing folded checksum; some
    /// appended-code packages use a different tail convention while their
    /// RAW header CRC still validates. Callers must grade that risk.
    public static func decryptUnchecked(_ input: [UInt8]) throws
        -> (plain: [UInt8], checksumValid: Bool) {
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
        let valid = expected == checksum(plain, length: plain.count - 4)
        return (Array(plain[0..<(plain.count - 4)]), valid)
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

import Foundation

/// Theme service (MTH1) on TCP/UDP 16869: catalog listing, `.ntm` upload,
/// slot activation and slot deletion.
public final class MthClient {
    public static let magic: UInt32 = 0x3148_544D   // "MTH1"
    public static let maxSlots = 8
    public static let chunkBytes = 384
    public static let builtinSlot = 255
    public static let defaultPort = 16869

    public enum Op: UInt8 {
        case hello = 1
        case list = 2
        case begin = 16
        case data = 17
        case commit = 18
        case abort = 19
        case select = 32
        case delete = 33
    }

    public struct SlotInfo: Identifiable {
        public let slot: Int
        public let used: Bool
        public let flags: Int
        public let size: Int
        public let crc32: UInt32
        public let slug: String
        public let title: String
        public var id: Int { slot }
        public var isBuiltin: Bool { slot == MthClient.builtinSlot }
    }

    public struct Catalog {
        public let activeSlot: Int
        public let activeState: Int
        public let seq: UInt32
        public let maxThemeBytes: Int
        public let slots: [SlotInfo]
    }

    public struct SelectResult {
        public let activeSlot: Int
        public let seq: UInt32
    }

    public typealias ProgressHandler = (_ offset: Int, _ total: Int, _ message: String) -> Void

    private let channel: RpcChannel
    private var reqSeq: UInt32

    public init(channel: RpcChannel) {
        self.channel = channel
        let seed = UInt32.random(in: 1000...50_000)
        self.reqSeq = seed
    }

    public var transportLabel: String { channel.label }

    public func close() { channel.close() }

    // MARK: - packets

    public func buildPacket(op: Op,
                            slot: Int,
                            reqId: UInt32,
                            offset: Int,
                            length: Int,
                            crc32: UInt32,
                            payload: [UInt8]) -> [UInt8] {
        var packet = LE.u32(Int(MthClient.magic))
        packet.append(1)                      // version
        packet.append(op.rawValue)
        packet.append(UInt8(slot & 0xFF))
        packet.append(0)                      // status (requests always 0)
        packet.append(contentsOf: LE.u32(Int(reqId)))
        packet.append(contentsOf: LE.u32(offset))
        packet.append(contentsOf: LE.u32(length))
        packet.append(contentsOf: LE.u32(Int(crc32)))
        packet.append(contentsOf: payload)
        return packet
    }

    private func nextReqId() -> UInt32 {
        reqSeq &+= 1
        return reqSeq
    }

    @discardableResult
    private func rpc(_ op: Op,
                     slot: Int,
                     offset: Int = 0,
                     length: Int = 0,
                     crc32: UInt32 = 0,
                     payload: [UInt8] = [],
                     timeout: TimeInterval? = nil) throws -> [UInt8] {
        let reqId = nextReqId()
        let packet = buildPacket(op: op, slot: slot, reqId: reqId, offset: offset, length: length, crc32: crc32, payload: payload)
        let isFlash = op == .commit || op == .select || op == .delete
        let effectiveTimeout = timeout ?? (isFlash ? 14.0 : 3.0)
        var lastError: Error?
        for attempt in 0..<2 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.15) }
            do {
                let response = try channel.exchange(packet, timeout: effectiveTimeout)
                return try validate(response, op: op, reqId: reqId)
            } catch let error as MthStatusError {
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NinebotError.transport("MTH1 \(op) 通信失败")
    }

    private func validate(_ response: [UInt8], op: Op, reqId: UInt32) throws -> [UInt8] {
        guard response.count >= 24 else {
            throw NinebotError.transport("响应长度不足 (\(response.count) B)")
        }
        let magic = response.u32le(at: 0)
        let version = Int(response[4])
        let responseOp = Int(response[5])
        let status = Int(response[7])
        let responseReqId = response.u32le(at: 8)
        guard magic == MthClient.magic, version == 1, responseOp == (Int(op.rawValue) | 0x80), responseReqId == reqId else {
            throw NinebotError.transport(String(format: "响应包头校验不匹配 (magic=0x%08X, ver=%d, op=0x%02X, st=%d, req=%u/%u)",
                                                magic, version, responseOp, status, responseReqId, reqId))
        }
        if status != 0 {
            throw MthStatusError(status: status,
                                 responseSlot: Int(response[6]),
                                 responseOffset: Int(response.i32le(at: 12)))
        }
        return response
    }

    // MARK: - operations

    public struct Hello {
        public let maxThemeBytes: Int
        public let abiVersion: Int
    }

    public func hello() throws -> Hello {
        let response = try rpc(.hello, slot: 0)
        return Hello(maxThemeBytes: Int(response.i32le(at: 12)), abiVersion: Int(response.i32le(at: 16)))
    }

    public func catalog() throws -> Catalog {
        let helloInfo = try hello()
        let listResponse = try listResponse()
        guard listResponse.count >= 536, Int(listResponse.i32le(at: 16)) >= 512 else {
            throw NinebotError.transport("车机目录返回长度异常 (\(listResponse.count) B)")
        }
        let activeSlot = Int(listResponse[6])
        let activeState = Int(listResponse.i32le(at: 12)) & 0xFF
        let seq = listResponse.u32le(at: 20)
        var slots = [SlotInfo]()
        for index in 0..<MthClient.maxSlots {
            let base = index * 64 + 24
            let used = Int(listResponse[base]) != 0
            let flags = Int(listResponse[base + 1])
            let size = Int(listResponse.i32le(at: base + 4))
            let crc = listResponse.u32le(at: base + 8)
            let slug = MthClient.boundedCString(listResponse.slice((base + 12)..<(base + 32))) ?? ""
            let titleRaw = MthClient.boundedCString(listResponse.slice((base + 32)..<(base + 64)))
            let title = (titleRaw == nil || titleRaw!.isEmpty) ? "slot_\(index)" : titleRaw!
            slots.append(SlotInfo(slot: index, used: used, flags: flags, size: size, crc32: crc, slug: slug, title: title))
        }
        return Catalog(activeSlot: activeSlot, activeState: activeState, seq: seq, maxThemeBytes: helloInfo.maxThemeBytes, slots: slots)
    }

    /// UDP transports only carry 256-byte catalog pages, so mirror the Android
    /// paging/merge behaviour.
    private func listResponse() throws -> [UInt8] {
        if channel.label.hasPrefix("TCP") {
            return try rpc(.list, slot: 0)
        }
        let page0 = try rpc(.list, slot: 0, offset: 0, length: 4)
        if page0.count >= 536 && Int(page0.i32le(at: 16)) >= 512 {
            return page0
        }
        let page1 = try rpc(.list, slot: 0, offset: 4, length: 4)
        guard page0.count >= 280, page1.count >= 280,
              Int(page0.i32le(at: 16)) == 256, Int(page1.i32le(at: 16)) == 256 else {
            throw NinebotError.transport("UDP 分页目录返回长度异常 (\(page0.count)/\(page1.count) B)")
        }
        var merged = [UInt8](repeating: 0, count: 536)
        for index in 0..<24 { merged[index] = page1[index] }
        for index in 0..<4 { merged[16 + index] = LE.u32(512)[index] }
        merged.replaceSubrange(24..<280, with: page0[24..<280])
        merged.replaceSubrange(280..<536, with: page1[24..<280])
        return merged
    }

    /// Uploads a validated `.ntm` package; returns the slot the dashboard
    /// committed. Mirrors the Android BEGIN/DATA…/COMMIT sequence with an
    /// ABORT on failure so the dashboard never keeps a half-written slot.
    public func upload(_ package: NtmPackage,
                       data: [UInt8],
                       autoActivate: Bool,
                       progress: ProgressHandler? = nil) throws -> Int {
        let helloInfo = try hello()
        guard helloInfo.abiVersion == 1 else {
            throw NinebotError.transport("车机 NTM ABI 版本不兼容: \(helloInfo.abiVersion)")
        }
        if helloInfo.maxThemeBytes > 0 && package.totalBytes > helloInfo.maxThemeBytes {
            throw NinebotError.validation("主题大小 (\(package.totalBytes) B) 超过车机上限 (\(helloInfo.maxThemeBytes) B)")
        }

        var slot = -1
        do {
            let beginResponse = try rpc(.begin,
                                        slot: autoActivate ? 1 : 0,
                                        offset: 0,
                                        length: package.totalBytes,
                                        crc32: package.fullCrc32,
                                        payload: package.slugBytes20)
            slot = Int(beginResponse[6])
            guard slot >= 0 && slot < MthClient.maxSlots else {
                throw NinebotError.transport("车机分配槽位异常: slot=\(slot)")
            }
            progress?(0, package.totalBytes, "车机分配槽位 #\(slot)，开始上传...")

            var offset = 0
            var crcRetries = 0
            while offset < package.totalBytes {
                let length = Swift.min(MthClient.chunkBytes, package.totalBytes - offset)
                let chunk = Array(data[offset..<(offset + length)])
                let chunkCrc = CRC32.checksum(chunk)
                do {
                    let response = try rpc(.data,
                                           slot: slot,
                                           offset: offset,
                                           length: length,
                                           crc32: chunkCrc,
                                           payload: chunk)
                    let responseSlot = Int(response[6])
                    guard responseSlot == slot else {
                        throw NinebotError.transport("车机数据应答槽位不一致 (期望 \(slot), 实际 \(responseSlot))")
                    }
                    let nextOffset = Int(response.i32le(at: 12))
                    guard nextOffset >= offset + length, nextOffset <= package.totalBytes else {
                        throw NinebotError.transport("车机数据应答偏移异常 (\(nextOffset)/\(package.totalBytes))")
                    }
                    offset = nextOffset
                    crcRetries = 0
                    progress?(offset, package.totalBytes, "已上传 \(offset)/\(package.totalBytes) B")
                } catch let status as MthStatusError where status.mthStatus == .crc {
                    crcRetries += 1
                    if crcRetries > 5 { throw status }
                    progress?(offset, package.totalBytes, "分块 CRC 重试 (\(crcRetries)/5)...")
                }
            }

            progress?(package.totalBytes, package.totalBytes, "传输完成，正在提交槽位...")
            let commitResponse = try rpc(.commit,
                                         slot: slot,
                                         offset: 0,
                                         length: 0,
                                         crc32: package.fullCrc32)
            let installed = Int(commitResponse.i32le(at: 12))
            let active = Int(commitResponse[6])
            guard installed == slot else {
                throw NinebotError.transport("车机提交槽位不一致 (期望=\(slot), installed=\(installed), active=\(active))")
            }
            if autoActivate && active != slot {
                throw NinebotError.transport("槽位已写入但未激活 (active=\(active))")
            }
            progress?(package.totalBytes, package.totalBytes, "槽位 #\(slot) 提交成功")
            return slot
        } catch {
            sendAbort(slot: Swift.max(0, slot))
            throw error
        }
    }

    public func select(slot: Int, expectedSeq: UInt32, expectedCrc: UInt32, enforceIdentity: Bool) throws -> SelectResult {
        let response = try rpc(.select,
                               slot: slot,
                               offset: enforceIdentity ? Int(expectedSeq) : 0,
                               length: enforceIdentity ? 1 : 0,
                               crc32: enforceIdentity ? expectedCrc : 0)
        return SelectResult(activeSlot: Int(response[6]), seq: response.u32le(at: 20))
    }

    public func delete(slot: Int, expectedSeq: UInt32, expectedCrc: UInt32, enforceIdentity: Bool) throws {
        _ = try rpc(.delete,
                    slot: slot,
                    offset: enforceIdentity ? Int(expectedSeq) : 0,
                    length: enforceIdentity ? 1 : 0,
                    crc32: enforceIdentity ? expectedCrc : 0)
    }

    public func sendAbort(slot: Int) {
        let packet = buildPacket(op: .abort, slot: slot, reqId: nextReqId(), offset: 0, length: 0, crc32: 0, payload: [])
        _ = try? channel.exchange(packet, timeout: 1.0)
    }

    private static func boundedCString(_ bytes: [UInt8]) -> String? {
        guard let end = bytes.firstIndex(of: 0) else { return nil }
        return String(decoding: bytes[0..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import Foundation

/// Theme service (MTH1) on TCP/UDP 16869: catalog listing, `.ntm` upload,slot activation and slot deletion.
public final class MthClient {
    public static let magic: UInt32 = 0x3148_544D   // "MTH1"
    public static let maxSlots = 8
    public static let chunkBytes = 384
    public static let builtinSlot = 255
    public static let defaultPort = 16869
    /// Retry budgets mirrored from the Android implementation.
    public static let maxChunkCrcRetries = 5     // 分片校验重试
    public static let maxLinkAttempts = 6        // 链路波动断点续传
    public static let maxReconcileAttempts = 2   // 重新对齐上传会话
    public static let maxFullCrcAttempts = 2     // 整包 CRC 重试（整包重传）
    public static let maxCatalogAttempts = 3     // UDP 分页目录尝试次数
    public static let maxCommitRecoveryReconnects = 3  // 提交断链后重连核对轮次
    public static let maxCommitReuploads = 2           // 核对未写入后整包重传次数

    /// 提交断链后目录核对的总预算（车机写 Flash 可能需数秒，留足余量）。
    public var commitConfirmBudget: TimeInterval = 24
    /// 目录核对轮询间隔。
    public var commitPollInterval: TimeInterval = 1.0

    public enum Op: UInt8 {
        case hello = 1
        case list = 2
        case begin = 16
        case data = 17
        case commit = 18
        case abort = 19
        case select = 32
        case delete = 33
        // /data 文件管理（上游 miosflasher 同协议）
        case fsStat = 48
        case fsList = 49
        case fsDelete = 50
        // 智能续航 v2（16869）
        case rangeGet = 64
        case rangeSet = 65
    }

    /// FS_DELETE 删除系统路径的令牌（slot 字段）；普通 /data/mios 路径传 0。
    public static let fsDeleteSystemToken = 165

    public struct SlotInfo: Identifiable, Sendable {
        public let slot: Int
        public let used: Bool
        public let flags: Int
        public let size: Int
        public let crc32: UInt32
        public let slug: String
        public let title: String
        public var id: Int { slot }
    }

    public struct Catalog: Sendable {
        public let activeSlot: Int
        public let activeState: Int
        public let seq: UInt32
        public let maxThemeBytes: Int
        public let slots: [SlotInfo]
    }

    /// /data 分区容量统计（FS_STAT）。旧固件不支持时 rpc 抛 MthStatusError。
    public struct FsStat: Sendable, Equatable {
        public let totalBytes: Int
        public let freeBytes: Int
        public let usedBytes: Int
        public let miosBytes: Int
        public let orphanBytes: Int
        public let blockSize: Int
        public let miosFiles: Int
        public let orphanFiles: Int
        /// cleanOrphans=true 时本次回收的字节/文件数，否则 0。
        public let reclaimedBytes: Int
        public let reclaimedFiles: Int
        public var usedFraction: Double {
            totalBytes > 0 ? min(1, max(0, Double(usedBytes) / Double(totalBytes))) : 0
        }
        public init(totalBytes: Int, freeBytes: Int, usedBytes: Int, miosBytes: Int,
                    orphanBytes: Int, blockSize: Int, miosFiles: Int, orphanFiles: Int,
                    reclaimedBytes: Int, reclaimedFiles: Int) {
            self.totalBytes = totalBytes; self.freeBytes = freeBytes
            self.usedBytes = usedBytes; self.miosBytes = miosBytes
            self.orphanBytes = orphanBytes; self.blockSize = blockSize
            self.miosFiles = miosFiles; self.orphanFiles = orphanFiles
            self.reclaimedBytes = reclaimedBytes; self.reclaimedFiles = reclaimedFiles
        }
    }

    /// /data 目录项（FS_LIST）。tag 为车机标记字节，原样透传。
    public struct FsEntry: Identifiable, Sendable, Equatable {
        public let name: String
        public let path: String
        public let size: Int
        public let isDirectory: Bool
        public let tag: Int
        public var id: String { path }
        public init(name: String, path: String, size: Int, isDirectory: Bool, tag: Int = 0) {
            self.name = name; self.path = path; self.size = size
            self.isDirectory = isDirectory; self.tag = tag
        }
    }

    /// 智能续航 v2 状态（0x40 查询 / 0x41 配置应答，payload 32 B）。
    public struct SmartRangeStatus: Sendable, Equatable {
        public let capacityDah: Int
        public let state: Int
        public let flags: Int
        public let qEff01mAh: Int
        public let cEffDah: Int
        public let fullRangeDkm: Int
        public let dispRangeDkm: Int
        public let targetRangeDkm: Int
        public let stockRangeDkm: Int
        public let learnedMaturityDkm: Int
        public let ambientTempC: Int
        public let lifetimeKm: UInt32
        public let liveVoltCv: Int
        public let reservePctX4: Int
        public let coldWeightPct: Int
        public let seq: UInt32
        public var isEnabled: Bool { capacityDah >= 100 && state > 0 }
        public var isProxyPv: Bool { flags & 1 != 0 }
        public var isTempValid: Bool { flags & 2 != 0 && ambientTempC > -1000 }
        public var isLiveVoltOk: Bool { flags & 4 != 0 }
        public var isLiveCurrOk: Bool { flags & 8 != 0 }
        public var isCharging: Bool { flags & 16 != 0 }
    }

    public struct SelectResult: Sendable {
        public let activeSlot: Int
        public let seq: UInt32
    }

    public typealias ProgressHandler = (_ offset: Int, _ total: Int, _ message: String) -> Void

    /// Structured write-ahead events for operation journaling (build72).
    /// Events fire *before* the matching dashboard command is sent, except
    /// `beginAssigned` / `committed`, which report the dashboard's answer.
    public enum UploadEvent: Equatable, Sendable {
        case switchingToBuiltin
        case uploading
        case beginAssigned(slot: Int)
        case committing(slot: Int)
        case committed(slot: Int)
        case activating(slot: Int)
        case verifying
    }
    public typealias UploadEventHandler = (UploadEvent) -> Void

    private var channel: RpcChannel
    private var reqSeq: UInt32

    /// Opens a fresh transport (UDP first, TCP fallback) when the link drops mid-upload, so `upload` can resume inste…
    public var channelFactory: (() throws -> RpcChannel)?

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
        let effectiveTimeout = timeout ?? (MthHeader.isFlashOp(op.rawValue) ? 14.0 : 3.0)
        // 通道负责丢弃不匹配包并在截止时间内重试（UDP 5 次 / TCP 排空错位帧），与 Android 的 udpExchangeWithReqId 行为一致；这里不再整体重发，否则会在车机已处理请求时制造重复包并加剧流错…
        let response = try channel.exchange(packet, timeout: effectiveTimeout, expectingOp: op.rawValue, reqId: reqId)
        return try validate(response, op: op, reqId: reqId)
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

    public struct Hello: Sendable {
        public let maxThemeBytes: Int
        public let abiVersion: Int
    }

    /// `timeout` is the overall budget handed to the transport; the probe in `openSession` passes a short value so an…
    public func hello(timeout: TimeInterval? = nil) throws -> Hello {
        let response = try rpc(.hello, slot: 0, timeout: timeout)
        return Hello(maxThemeBytes: Int(response.u32le(at: 12)), abiVersion: Int(response.i32le(at: 16)))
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

    /// UDP transports only carry 256-byte catalog pages, so mirror the Android paging/merge behaviour (3 attempts, th…
    private func listResponse() throws -> [UInt8] {
        if !channel.usesDatagram {
            return try rpc(.list, slot: 0)
        }
        var lastError: Error?
        for _ in 0..<MthClient.maxCatalogAttempts {
            do {
                return try pagedListResponse()
            } catch {
                lastError = error
            }
        }
        if let factory = channelFactory {
            let fallback = try factory()
            defer { fallback.close() }
            let packet = buildPacket(op: .list, slot: 0, reqId: nextReqId(), offset: 0, length: 0, crc32: 0, payload: [])
            let reqId = packet.u32le(at: 8)
            let response = try fallback.exchange(packet, timeout: 8.0, expectingOp: MthClient.Op.list.rawValue, reqId: reqId)
            return try validate(response, op: .list, reqId: reqId)
        }
        throw lastError ?? NinebotError.transport("读取车机目录失败")
    }

    private func pagedListResponse() throws -> [UInt8] {
        let page0 = try rpc(.list, slot: 0, offset: 0, length: 4)
        if page0.count >= 536, Int(page0.i32le(at: 16)) >= 512 {
            return page0
        }
        let page1 = try rpc(.list, slot: 0, offset: 4, length: 4)
        guard page0.count >= 280, page1.count >= 280,
              Int(page0.i32le(at: 16)) == 256, Int(page1.i32le(at: 16)) == 256,
              page0.u32le(at: 20) == page1.u32le(at: 20),
              page0[6] == page1[6],
              page0.i32le(at: 12) == page1.i32le(at: 12) else {
            throw NinebotError.transport("UDP 分页目录返回长度异常 (\(page0.count)/\(page1.count) B)")
        }
        var merged = [UInt8](repeating: 0, count: 536)
        for index in 0..<24 { merged[index] = page1[index] }
        let length512 = LE.u32(512)
        for index in 0..<4 { merged[16 + index] = length512[index] }
        merged.replaceSubrange(24..<280, with: page0[24..<280])
        merged.replaceSubrange(280..<536, with: page1[24..<280])
        return merged
    }

    /// Uploads a validated `.ntm` package; returns the slot the dashboard committed.
    public func upload(_ package: NtmPackage,
                       data: [UInt8],
                       autoActivate: Bool,
                       progress: ProgressHandler? = nil,
                       eventHandler: UploadEventHandler? = nil) throws -> Int {
        let helloInfo = try hello()
        guard helloInfo.abiVersion == 1 else {
            throw NinebotError.transport("车机 NTM ABI 版本不兼容: \(helloInfo.abiVersion)")
        }
        if helloInfo.maxThemeBytes > 0 && package.totalBytes > helloInfo.maxThemeBytes {
            throw NinebotError.validation("主题大小 (\(package.totalBytes) B) 超过车机上限 (\(helloInfo.maxThemeBytes) B)")
        }

        var fullCrcAttempts = 0
        var commitReuploads = 0
        while true {
            var slot = -1
            var offset = 0
            var linkAttempts = 0
            var reconcileAttempts = 0
            var crcRetries = 0

            func begin() throws -> Int {
                eventHandler?(.uploading)
                let response = try rpc(.begin,
                                       slot: autoActivate ? 1 : 0,
                                       offset: 0,
                                       length: package.totalBytes,
                                       crc32: package.fullCrc32,
                                       payload: package.slugBytes20)
                let assigned = Int(response[6])
                guard assigned >= 0 && assigned < MthClient.maxSlots else {
                    throw NinebotError.transport("车机分配槽位异常: slot=\(assigned)")
                }
                eventHandler?(.beginAssigned(slot: assigned))
                return assigned
            }

            func reconnect(_ reason: String) throws {
                guard let factory = channelFactory else {
                    throw NinebotError.transport(reason)
                }
                channel.close()
                channel = try factory()
                linkAttempts += 1
                progress?(offset, package.totalBytes, "链路波动，自动断点续传 (\(linkAttempts)/\(MthClient.maxLinkAttempts))...")
            }

            do {
                slot = try begin()
                progress?(0, package.totalBytes, "车机分配槽位 #\(slot)，开始上传...")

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
                        guard nextOffset == offset + length else {
                            throw NinebotError.transport("分片确认偏移不一致 (\(nextOffset) != \(offset + length))")
                        }
                        offset = nextOffset
                        crcRetries = 0
                        progress?(offset, package.totalBytes, "已上传 \(offset)/\(package.totalBytes) B")
                    } catch let status as MthStatusError where status.mthStatus == .crc {
                        crcRetries += 1
                        guard crcRetries <= MthClient.maxChunkCrcRetries else { throw status }
                        progress?(offset, package.totalBytes, "分片校验重试 (\(crcRetries)/\(MthClient.maxChunkCrcRetries))...")
                    } catch let status as MthStatusError {
                        if status.mthStatus.isFatal { throw status }
                        guard reconcileAttempts < MthClient.maxReconcileAttempts else { throw status }
                        reconcileAttempts += 1
                        progress?(0, package.totalBytes, "重新对齐上传会话 (\(reconcileAttempts)/\(MthClient.maxReconcileAttempts))...")
                        slot = try begin()
                        offset = 0
                        crcRetries = 0
                    } catch {
                        guard linkAttempts < MthClient.maxLinkAttempts else { throw error }
                        try reconnect(error.localizedDescription)
                    }
                }

                progress?(package.totalBytes, package.totalBytes, "写入 Flash 并执行整包 CRC32 校验...")
                eventHandler?(.committing(slot: slot))
                _ = try? hello()
                let commitResponse: [UInt8]
                do {
                    commitResponse = try rpc(.commit,
                                             slot: slot,
                                             offset: 0,
                                             length: 0,
                                             crc32: package.fullCrc32,
                                             timeout: 20)
                } catch let status as MthStatusError where status.mthStatus == .crc {
                    guard fullCrcAttempts < MthClient.maxFullCrcAttempts else { throw status }
                    fullCrcAttempts += 1
                    if slot >= 0 { sendAbort(slot: slot) }
                    progress?(0, package.totalBytes, "整包 CRC 校验重试，重新上传 (\(fullCrcAttempts)/\(MthClient.maxFullCrcAttempts))...")
                    continue
                } catch let status as MthStatusError {
                    throw status
                } catch {
                    // 链路在 COMMIT 期间断开：槽位可能已写入 Flash，不能再发 ABORT。
                    switch recoverCommit(slot: slot, package: package, autoActivate: autoActivate, progress: progress) {
                    case .written:
                        eventHandler?(.committed(slot: slot))
                        return slot
                    case .writtenPendingActivate:
                        throw MthCommitOutcomeError(slot: slot, outcome: .writtenPendingActivate)
                    case .notWritten:
                        guard commitReuploads < MthClient.maxCommitReuploads else {
                            throw MthCommitOutcomeError(slot: slot, outcome: .notWritten)
                        }
                        commitReuploads += 1
                        progress?(0, package.totalBytes, "核对确认槽位 #\(slot) 未写入，重新上传 (\(commitReuploads)/\(MthClient.maxCommitReuploads))...")
                        continue
                    case .unknown:
                        throw MthIndeterminateCommitError(slot: slot)
                    }
                }

                let installed = Int(commitResponse.i32le(at: 12))
                let active = Int(commitResponse[6])
                guard installed == slot else {
                    throw NinebotError.transport("车机提交槽位不一致 (期望=\(slot), installed=\(installed), active=\(active))")
                }
                eventHandler?(.committed(slot: slot))
                if autoActivate && active != slot {
                    eventHandler?(.activating(slot: slot))
                    do {
                        _ = try selectWithRecovery(slot: slot, expectedCrc: package.fullCrc32)
                    } catch {
                        throw MthCommitOutcomeError(slot: slot, outcome: .writtenPendingActivate)
                    }
                }
                progress?(package.totalBytes, package.totalBytes, "槽位 #\(slot) 提交成功")
                return slot
            } catch let error as MthIndeterminateCommitError {
                throw error
            } catch let error as MthCommitOutcomeError {
                throw error
            } catch {
                if slot >= 0 { sendAbort(slot: slot) }
                throw error
            }
        }
    }

    // MARK: - commit / select recovery

    private enum CommitRecoveryResult {
        case written
        case writtenPendingActivate
        case notWritten
        case unknown
    }

    /// 目录中的槽位是否正是刚上传的包（名称 slug / 体积 / 整包 CRC 三者一致）。
    private func slotMatchesPackage(_ info: SlotInfo, package: NtmPackage) -> Bool {
        guard info.used, info.size == package.totalBytes, info.crc32 == package.fullCrc32 else { return false }
        let expectedSlug = MthClient.boundedCString(package.slugBytes20) ?? package.slug
        return info.slug.isEmpty || info.slug == expectedSlug
    }

    /// 断链后重开通道（无工厂时返回 false，继续在原通道上重试）。
    @discardableResult
    private func reconnectChannel() -> Bool {
        guard let factory = channelFactory, let fresh = try? factory() else { return false }
        channel.close()
        channel = fresh
        return true
    }

    /// 读取目录，传输失败时重连重试一次（状态错误不重试）。
    public func catalogWithRecovery() throws -> Catalog {
        do {
            return try catalog()
        } catch let status as MthStatusError {
            throw status
        } catch {
            guard reconnectChannel() else { throw error }
            return try catalog()
        }
    }

    /// 启用槽位，传输失败时重连核对：已激活则视为成功，否则以最新 seq 重试一次。
    public func selectWithRecovery(slot: Int, expectedCrc: UInt32) throws -> SelectResult {
        let before = try catalogWithRecovery()
        do {
            return try select(slot: slot, expectedSeq: before.seq, expectedCrc: expectedCrc, enforceIdentity: true)
        } catch let status as MthStatusError {
            throw status
        } catch {
            reconnectChannel()
            let after = try catalog()
            if after.activeSlot == slot {
                return SelectResult(activeSlot: slot, seq: after.seq)
            }
            return try select(slot: slot, expectedSeq: after.seq, expectedCrc: expectedCrc, enforceIdentity: true)
        }
    }

    /// COMMIT 期间链路断开后的自动恢复：重连并轮询目录核对目标槽位。
    private func recoverCommit(slot: Int,
                               package: NtmPackage,
                               autoActivate: Bool,
                               progress: ProgressHandler?) -> CommitRecoveryResult {
        progress?(package.totalBytes, package.totalBytes, "提交时链路中断/Poll timed out，正在自动回查目录对账槽位 #\(slot)...")
        let deadline = Date().addingTimeInterval(commitConfirmBudget)
        var reconnects = 0
        var lastCatalogAt: Date?
        while true {
            do {
                let snapshot = try catalog()
                lastCatalogAt = Date()
                if let info = snapshot.slots.first(where: { $0.slot == slot }),
                   slotMatchesPackage(info, package: package) {
                    if autoActivate && snapshot.activeSlot != slot {
                        do {
                            _ = try select(slot: slot, expectedSeq: snapshot.seq, expectedCrc: info.crc32, enforceIdentity: true)
                            progress?(package.totalBytes, package.totalBytes, "已确认槽位 #\(slot) 写入并启用")
                            return .written
                        } catch {
                            if let again = try? catalog(), again.activeSlot == slot {
                                return .written
                            }
                            return .writtenPendingActivate
                        }
                    }
                    progress?(package.totalBytes, package.totalBytes, "已确认槽位 #\(slot) 写入 Flash")
                    return .written
                }
            } catch {
                if reconnects < MthClient.maxCommitRecoveryReconnects {
                    reconnects += 1
                    if reconnectChannel() {
                        progress?(package.totalBytes, package.totalBytes, "已重连车机，继续核对槽位 #\(slot) (\(reconnects)/\(MthClient.maxCommitRecoveryReconnects))...")
                    }
                }
            }
            let now = Date()
            if now >= deadline { break }
            Thread.sleep(forTimeInterval: min(commitPollInterval, max(0, deadline.timeIntervalSince(now))))
        }
        if let last = lastCatalogAt, deadline.timeIntervalSince(last) <= max(2 * commitPollInterval, 2) {
            return .notWritten
        }
        return .unknown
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


    // MARK: - /data file management 

    /// 规范化 /data 路径：必须位于 /data 下，拒绝 .. 与空段；返回 nil 表示非法。
    public static func normalizeDataPath(_ raw: String) -> String? {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        guard path == "/data" || path.hasPrefix("/data/") else { return nil }
        let parts = path.split(separator: "/")
        guard parts.allSatisfy({ $0 != ".." && $0 != "." }) else { return nil }
        return path
    }

    /// 查询 /data 容量；cleanOrphans=true 时车机先回收旧 A/B 主题与 stage.tmp 残留，回收量在 reclaimedBytes/reclaimedFiles。
    public func fsStat(cleanOrphans: Bool = false) throws -> FsStat {
        let response = try rpc(.fsStat, slot: cleanOrphans ? 1 : 0)
        return try MthClient.parseFsStat(response, cleaned: cleanOrphans)
    }

    public static func parseFsStat(_ response: [UInt8], cleaned: Bool) throws -> FsStat {
        let payloadLength = response.count >= 20 ? Int(response.i32le(at: 16)) : 0
        guard payloadLength >= 24, response.count >= 48 else {
            throw NinebotError.transport("/data 分区统计返回长度异常 (\(response.count) B)")
        }
        return FsStat(
            totalBytes: Int(response.u32le(at: 24)),
            freeBytes: Int(response.u32le(at: 28)),
            usedBytes: Int(response.u32le(at: 32)),
            miosBytes: Int(response.u32le(at: 36)),
            orphanBytes: Int(response.u32le(at: 40)),
            blockSize: Int(response[44]) | (Int(response[45]) << 8),
            miosFiles: Int(response[46]),
            orphanFiles: Int(response[47]),
            reclaimedBytes: cleaned ? Int(response.u32le(at: 12)) : 0,
            reclaimedFiles: cleaned ? Int(response[6]) : 0)
    }

    /// 列 /data 下目录（分页，每页 4 项，最多 64 页）。只读。
    public func fsList(path rawPath: String) throws -> [FsEntry] {
        guard let path = MthClient.normalizeDataPath(rawPath) else {
            throw NinebotError.transport("仅允许访问 /data 分区下的合法路径: \(rawPath)")
        }
        let payload = Array(path.utf8) + [0]
        var entries: [FsEntry] = []
        var startIndex = 0
        for _ in 0..<64 {
            let response = try rpc(.fsList, slot: 0, offset: startIndex, length: 4, payload: payload)
            let page = try MthClient.parseFsListPage(response, directory: path)
            entries.append(contentsOf: page.entries)
            if page.count == 0 || !page.hasMore { break }
            startIndex += page.count
        }
        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public static func parseFsListPage(_ response: [UInt8], directory: String)
        throws -> (entries: [FsEntry], count: Int, hasMore: Bool) {
        guard response.count >= 24 else {
            throw NinebotError.transport("目录分页返回异常 (len=\(response.count))")
        }
        let hasMore = response[6] != 0
        let count = Int(response.i32le(at: 12))
        let payloadLength = Int(response.i32le(at: 16))
        guard count >= 0, count <= 4, payloadLength >= count * 72,
              response.count >= 24 + count * 72 else {
            throw NinebotError.transport("目录分页返回异常 (cnt=\(count), len=\(response.count))")
        }
        var entries: [FsEntry] = []
        for index in 0..<count {
            let base = 24 + index * 72
            let size = Int(response.u32le(at: base))
            let isDirectory = response[base + 4] != 0
            let tag = Int(response[base + 5])
            let nameBytes = response.slice((base + 8)..<(base + 72))
            let name = boundedCString(nameBytes) ?? ""
            if name.isEmpty || name == "." || name == ".." { continue }
            let childPath = directory == "/data" ? "/data/\(name)" : "\(directory)/\(name)"
            entries.append(FsEntry(name: name, path: childPath, size: size,
                                   isDirectory: isDirectory, tag: tag))
        }
        return (entries, count, hasMore)
    }

    /// 删除 /data 下文件/空目录，返回释放字节。
    @discardableResult
    public func fsDelete(path rawPath: String, allowSystemDanger: Bool = false) throws -> Int {
        guard let path = MthClient.normalizeDataPath(rawPath) else {
            throw NinebotError.transport("仅允许访问 /data 分区下的合法路径: \(rawPath)")
        }
        guard path != "/data", path != "/data/mios" else {
            throw NinebotError.transport("禁止删除 \(path) 根目录")
        }
        let response = try rpc(.fsDelete,
                               slot: allowSystemDanger ? MthClient.fsDeleteSystemToken : 0,
                               payload: Array(path.utf8) + [0])
        return response.count >= 16 ? Int(response.u32le(at: 12)) : 0
    }

    // MARK: - 智能续航 v2 (0x40/0x41)

    /// 查询智能续航状态；旧固件不支持时抛 MthStatusError。
    public func smartRangeStatus() throws -> SmartRangeStatus {
        try MthClient.parseSmartRange(try rpc(.rangeGet, slot: 0))
    }

    /// 写入容量（deci-Ah，0=关闭恢复原厂，100...2500=10.0...250.0 Ah）；
    /// reset=true 时重置学习记录。slot 字段为重置标志，offset 为容量。
    public func configureSmartRange(capacityDah: Int, reset: Bool) throws -> SmartRangeStatus {
        guard capacityDah == 0 || (100...2500).contains(capacityDah) else {
            throw NinebotError.validation("电池容量需在 10.0 ~ 250.0 Ah 之间（0 为关闭）")
        }
        return try MthClient.parseSmartRange(
            try rpc(.rangeSet, slot: reset ? 1 : 0, offset: capacityDah))
    }

    public static func parseSmartRange(_ response: [UInt8]) throws -> SmartRangeStatus {
        let payloadLength = response.count >= 20 ? Int(response.i32le(at: 16)) : 0
        guard payloadLength >= 32, response.count >= 56 else {
            throw NinebotError.transport("智能续航状态返回长度异常 (\(response.count) B)")
        }
        func u16(_ off: Int) -> Int { Int(response[24 + off]) | (Int(response[25 + off]) << 8) }
        func i16(_ off: Int) -> Int { let v = u16(off); return v >= 0x8000 ? v - 0x10000 : v }
        return SmartRangeStatus(
            capacityDah: u16(0), state: Int(response[26]), flags: Int(response[27]),
            qEff01mAh: u16(4), cEffDah: u16(6), fullRangeDkm: u16(8),
            dispRangeDkm: u16(10), targetRangeDkm: u16(12), stockRangeDkm: u16(14),
            learnedMaturityDkm: u16(16), ambientTempC: i16(18),
            lifetimeKm: response.u32le(at: 44), liveVoltCv: u16(24),
            reservePctX4: Int(response[50]), coldWeightPct: Int(response[51]),
            seq: response.u32le(at: 52))
    }

    public func sendAbort(slot: Int) {
        guard slot >= 0 else { return }
        let packet = buildPacket(op: .abort, slot: slot, reqId: nextReqId(), offset: 0, length: 0, crc32: 0, payload: [])
        _ = try? channel.exchange(packet, timeout: 1.0)
    }

    private static func boundedCString(_ bytes: [UInt8]) -> String? {
        guard let end = bytes.firstIndex(of: 0) else { return nil }
        return String(decoding: bytes[0..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

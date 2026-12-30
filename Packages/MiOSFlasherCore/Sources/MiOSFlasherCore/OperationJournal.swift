import Foundation

/// Write-ahead journal for theme upload / firmware flash (build72).
///
/// The journal is written *before* the first dangerous command so that, if
/// the app is killed mid-operation, the next launch can reconcile read-only
/// against the dashboard (theme catalog CRC / firmware version / BEGIN
/// resume index) instead of guessing. It never stores a full serial number,
/// Wi-Fi password or pairing key: only a masked serial and a salted
/// fingerprint the app compares against the live BLE identity.
public struct OperationJournal: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case themeOneTap
        case themeUpload
        case firmwareManual
        case firmwarePipeline

        public var isTheme: Bool { self == .themeOneTap || self == .themeUpload }
        public var title: String {
            switch self {
            case .themeOneTap: return "一键启用主题"
            case .themeUpload: return "上传主题"
            case .firmwareManual, .firmwarePipeline: return "刷写固件"
            }
        }
    }

    /// Structured phase, decoupled from UI copy. Phases are written ahead:
    /// the journal enters a phase before the matching command is sent, so a
    /// recovered journal may be one step *early*, never late.
    public enum Phase: String, Codable, Sendable {
        case preparing
        case switchingToBuiltin
        case uploading
        case committing
        case uploadedPendingActivate
        case activating
        case verifying
        case awaitingConfirm
        case beginSent
        case transferring
        case crcSent
        case resetSent
        case verifyingVersion
        case done
        case failed
        case unknown

        /// Whether a dashboard write may already have happened in this phase.
        public var mayHaveWritten: Bool {
            switch self {
            case .preparing, .awaitingConfirm: return false
            default: return true
            }
        }
    }

    public var schemaVersion: Int
    public var operationId: String
    public var kind: Kind
    public var phase: Phase
    public var createdAt: Date
    public var updatedAt: Date
    public var phaseEnteredAt: Date
    /// Masked serial for display (never the full serial).
    public var maskedSerial: String?
    /// Salted hash of the serial; nil when the operation started without a
    /// confirmed identity, which forces manual confirmation on recovery.
    public var serialFingerprint: String?
    public var tftVersionRawAtStart: Int?
    public var host: String
    public var port: Int
    /// build83 刷写传输；旧 journal 无此字段解码为 nil（按 Wi-Fi 处理）。
    /// 蓝牙刷写时 host/port 不适用，恢复时不把占位值写回 IP 输入框。
    public var flashTransport: TftFlashTransport?
    /// Package identity.
    public var packageLabel: String
    /// builtin:<id> / documents:<relative path> / staged:<file name>
    public var packageSource: String
    public var slug: String?
    public var totalBytes: Int
    public var crc32: UInt32?
    public var md5Hex: String?
    public var isForced: Bool
    public var isNonstandard: Bool
    /// Theme catalog baseline captured before the operation, so recovery can
    /// tell a pre-existing identical slot from one this operation wrote.
    public var baselineCatalogSeq: UInt32?
    public var baselineActiveSlot: Int?
    public var baselineSlotDigest: String?
    /// Progress snapshot for display (throttled writes).
    public var progressOffset: Int
    public var progressTotal: Int
    public var assignedSlot: Int?
    public var resumeIndexAtBegin: Int?
    public var resetSentAt: Date?
    public var lastError: String?
    public var attemptCount: Int

    public init(kind: Kind,
                phase: Phase = .preparing,
                maskedSerial: String? = nil,
                serialFingerprint: String? = nil,
                tftVersionRawAtStart: Int? = nil,
                host: String,
                port: Int,
                flashTransport: TftFlashTransport? = nil,
                packageLabel: String,
                packageSource: String,
                slug: String? = nil,
                totalBytes: Int,
                crc32: UInt32? = nil,
                md5Hex: String? = nil,
                isForced: Bool = false,
                isNonstandard: Bool = false,
                baselineCatalogSeq: UInt32? = nil,
                baselineActiveSlot: Int? = nil,
                baselineSlotDigest: String? = nil,
                now: Date = Date()) {
        self.schemaVersion = 1
        self.operationId = UUID().uuidString
        self.kind = kind
        self.phase = phase
        self.createdAt = now
        self.updatedAt = now
        self.phaseEnteredAt = now
        self.maskedSerial = maskedSerial
        self.serialFingerprint = serialFingerprint
        self.tftVersionRawAtStart = tftVersionRawAtStart
        self.host = host
        self.port = port
        self.flashTransport = flashTransport
        self.packageLabel = packageLabel
        self.packageSource = packageSource
        self.slug = slug
        self.totalBytes = totalBytes
        self.crc32 = crc32
        self.md5Hex = md5Hex
        self.isForced = isForced
        self.isNonstandard = isNonstandard
        self.baselineCatalogSeq = baselineCatalogSeq
        self.baselineActiveSlot = baselineActiveSlot
        self.baselineSlotDigest = baselineSlotDigest
        self.progressOffset = 0
        self.progressTotal = totalBytes
        self.assignedSlot = nil
        self.resumeIndexAtBegin = nil
        self.resetSentAt = nil
        self.lastError = nil
        self.attemptCount = 1
    }

    public var isTerminal: Bool { phase == .done }

    public mutating func enter(_ phase: Phase, now: Date = Date()) {
        self.phase = phase
        self.phaseEnteredAt = now
        self.updatedAt = now
        if phase == .resetSent { resetSentAt = now }
    }

    /// Digest of a catalog's slots, for baseline comparison.
    public static func slotDigest(_ slots: [(slot: Int, used: Bool, size: Int, crc32: UInt32, slug: String)]) -> String {
        slots.sorted { $0.slot < $1.slot }
            .map { "\($0.slot):\($0.used ? 1 : 0):\($0.size):\($0.crc32):\($0.slug)" }
            .joined(separator: ";")
    }
}

/// Read-only snapshot used to reconcile a recovered journal.
public struct OperationRecoverySnapshot: Equatable, Sendable {
    public var identityMatches: Bool?
    public var catalogActiveSlot: Int?
    public var catalogSlots: [Slot]
    public var tftVersionRaw: Int?
    public var packageAvailable: Bool

    public struct Slot: Equatable, Sendable {
        public var slot: Int
        public var used: Bool
        public var size: Int
        public var crc32: UInt32
        public var slug: String
        public init(slot: Int, used: Bool, size: Int, crc32: UInt32, slug: String) {
            self.slot = slot; self.used = used; self.size = size
            self.crc32 = crc32; self.slug = slug
        }
    }

    public init(identityMatches: Bool? = nil,
                catalogActiveSlot: Int? = nil,
                catalogSlots: [Slot] = [],
                tftVersionRaw: Int? = nil,
                packageAvailable: Bool = true) {
        self.identityMatches = identityMatches
        self.catalogActiveSlot = catalogActiveSlot
        self.catalogSlots = catalogSlots
        self.tftVersionRaw = tftVersionRaw
        self.packageAvailable = packageAvailable
    }
}

public enum OperationRecoveryDecision: Equatable, Sendable {
    /// Catalog proves the theme is written and active; journal can clear.
    case themeCompleted(slot: Int)
    /// Theme written but not active; user may tap to activate.
    case themeUploadedPendingActivate(slot: Int)
    /// Nothing was committed; user may restart the whole upload.
    case themeNotWritten
    /// Firmware transfer may resume from the dashboard BEGIN resume index,
    /// after the user re-confirms (BEGIN itself is a write-class command).
    case firmwareMayResume
    /// RESET was sent; only version observation remains. Version alone can
    /// never prove the new firmware was written.
    case firmwareResetSentObserveOnly
    /// State cannot be proven; show guidance, never write automatically.
    case unknown(reason: String)
    /// Identity mismatch / unconfirmed identity: manual confirmation only.
    case needsManualConfirmation(reason: String)

    public var mayAutoWrite: Bool { false }
}

public enum OperationRecovery {
    /// Pure reconciliation. `catalogReadable` distinguishes "catalog read
    /// and no match" from "catalog could not be read" (unknown).
    public static func decide(journal: OperationJournal,
                              snapshot: OperationRecoverySnapshot,
                              catalogReadable: Bool) -> OperationRecoveryDecision {
        if journal.serialFingerprint != nil, snapshot.identityMatches != true {
            return .needsManualConfirmation(reason: snapshot.identityMatches == false
                ? "当前连接车辆与中断操作时的车辆不一致，已停止自动核对；请确认车辆后再处理。"
                : "尚未通过蓝牙确认当前车辆就是中断操作时的车辆；请先连接并认证同一辆车，再核对或继续。")
        }
        if journal.kind.isTheme {
            return decideTheme(journal: journal, snapshot: snapshot, catalogReadable: catalogReadable)
        }
        return decideFirmware(journal: journal, snapshot: snapshot)
    }

    private static func decideTheme(journal: OperationJournal,
                                    snapshot: OperationRecoverySnapshot,
                                    catalogReadable: Bool) -> OperationRecoveryDecision {
        guard catalogReadable else {
            return .unknown(reason: "暂时读不到车机主题目录，无法确认上次上传是否已写入；连接车机热点后刷新目录再确认，不要重复上传。")
        }
        let match = snapshot.catalogSlots.first { slot in
            slot.used
                && slot.size == journal.totalBytes
                && journal.crc32 != nil && slot.crc32 == journal.crc32
                && (journal.slug == nil || slot.slug == journal.slug)
        }
        if let match {
            // A slot that already existed identically at baseline does not
            // prove this operation wrote it, unless it is now active and the
            // baseline active slot was different.
            let baselineHadMatch = journal.baselineSlotDigest?.contains(
                "\(match.slot):1:\(match.size):\(match.crc32):\(match.slug)") == true
            let becameActive = snapshot.catalogActiveSlot == match.slot
                && journal.baselineActiveSlot != match.slot
            if snapshot.catalogActiveSlot == match.slot, !baselineHadMatch || becameActive {
                return .themeCompleted(slot: match.slot)
            }
            if !baselineHadMatch {
                return .themeUploadedPendingActivate(slot: match.slot)
            }
            // Pre-existing identical slot, still not active: this operation
            // cannot be proven to have written anything.
            if journal.phase == .committing || journal.phase == .activating
                || journal.phase == .uploadedPendingActivate || journal.phase == .verifying {
                return .unknown(reason: "目录里有同名同校验的主题槽位，但它在操作前就已存在，无法确认上次上传的结果；请刷新目录手动确认当前主题。")
            }
            return .themeNotWritten
        }
        switch journal.phase {
        case .preparing, .switchingToBuiltin, .uploading:
            return .themeNotWritten
        case .committing, .uploadedPendingActivate, .activating, .verifying:
            // Catalog is readable and has no match after a commit-class
            // phase: treat as not written only when the catalog seq moved
            // past baseline or no baseline was captured; otherwise unknown.
            return .themeNotWritten
        default:
            return .unknown(reason: "上次主题操作状态不明，请刷新目录确认当前主题后再决定是否重新上传。")
        }
    }

    private static func decideFirmware(journal: OperationJournal,
                                       snapshot: OperationRecoverySnapshot) -> OperationRecoveryDecision {
        if !snapshot.packageAvailable {
            return .needsManualConfirmation(reason: "找不到上次刷写的固件包或校验不一致；请重新选择同一文件并核对后再继续。")
        }
        switch journal.phase {
        case .preparing, .awaitingConfirm:
            return .firmwareMayResume
        case .beginSent, .transferring:
            return .firmwareMayResume
        case .crcSent:
            return .unknown(reason: "上次刷写在校验阶段中断，车机是否已接受校验无法确认；不要断电，确认车辆状态后由你决定是否用同一包重新开始（车机会报断点索引）。")
        case .resetSent, .verifyingVersion:
            return .firmwareResetSentObserveOnly
        case .done:
            return .firmwareResetSentObserveOnly
        default:
            return .unknown(reason: "上次刷写状态不明，请先确认仪表界面与版本，再决定是否重新刷写。")
        }
    }
}

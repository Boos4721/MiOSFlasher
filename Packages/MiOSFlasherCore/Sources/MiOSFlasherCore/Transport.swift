import Foundation

/// Byte-stream link used by the TFT Wi-Fi firmware OTA (TCP 16868).
/// Implementations may buffer internally: `flush()` must push everything out.
public protocol OtaLink: AnyObject {
    var label: String { get }
    func write(_ bytes: [UInt8]) throws
    func flush() throws
    /// Returns whatever bytes arrived, or `nil` when the timeout elapsed with
    /// no data. Returning an empty array is treated like `nil`.
    func read(timeout: TimeInterval) throws -> [UInt8]?
    func close()
}

/// Request/response channel used by the theme service (MTH1 over TCP or UDP
/// port 16869). Each `exchange` sends one complete MTH1 packet and returns one
/// validated response packet of at least 24 bytes.
public protocol RpcChannel: AnyObject {
    var label: String { get }
    func exchange(_ packet: [UInt8], timeout: TimeInterval) throws -> [UInt8]
    func close()
}

public enum MthStatus: Int {
    case ok = 0
    case badRequest = 1
    case moving = 2
    case full = 3
    case io = 4
    case crc = 5
    case badNtm = 6
    case busyOta = 7

    var isFatal: Bool {
        switch self {
        case .moving, .full, .badNtm, .busyOta: return true
        default: return false
        }
    }

    var message: String {
        switch self {
        case .ok: return "成功"
        case .moving: return "车速未归零 (>0.5 km/h)，行车安全锁已拦截主题写入"
        case .full: return "/data/mios 主题槽位已满 (最多 8 个)，请先删除旧主题"
        case .io: return "车机 /data 分区读写失败"
        case .crc: return "传输 CRC32 校验失败"
        case .badNtm: return "车机拒绝了该主题包 (NTM1 格式或指令越界校验未通过)"
        case .busyOta: return "车机正在升级固件，暂不可上传主题"
        case .badRequest: return "车机返回请求错误 (status=1)"
        }
    }
}

public struct MthStatusError: LocalizedError {
    public let status: Int
    public let responseSlot: Int
    public let responseOffset: Int

    public init(status: Int, responseSlot: Int, responseOffset: Int) {
        self.status = status
        self.responseSlot = responseSlot
        self.responseOffset = responseOffset
    }

    public var mthStatus: MthStatus { MthStatus(rawValue: status) ?? .badRequest }

    public var errorDescription: String? {
        return mthStatus.message + " (status=\(status), slot=\(responseSlot), offset=\(responseOffset))"
    }
}

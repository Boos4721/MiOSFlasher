import Foundation
import MiOSFlasherCore

/// `OtaLink` for TFT firmware IAP over the BLE Encryption2 channel
/// (board 0x23, build83 preview). Bridges the synchronous
/// `TftOtaSession` (running on a detached thread) to `VehicleSession`'s
/// stream mode: writes are encrypted and queued on the GATT write queue,
/// decrypted plain frames arrive through the stream handler, and a
/// disconnect fails the pending read immediately so the session reports
/// an interruption (journal kept for BEGIN resume) instead of success.
final class BleTftOtaLink: OtaLink, @unchecked Sendable {
    let label = "BLE TFT IAP (0x23)"

    private let session: VehicleSession
    private let isCancelled: () -> Bool
    private var token: UUID?

    private let condition = NSCondition()
    private var buffer = [UInt8]()
    private var failure: String?
    private var closed = false

    init(session: VehicleSession, isCancelled: @escaping () -> Bool) {
        self.session = session
        self.isCancelled = isCancelled
    }

    func open() throws {
        token = try session.beginTftBleStream(
            handler: { [weak self] frame in self?.append(frame) },
            failure: { [weak self] message in self?.fail(message) })
    }

    func write(_ bytes: [UInt8]) throws {
        if let failure = currentFailure() {
            throw NinebotError.transport(failure)
        }
        try session.sendStreamFrame(bytes)
    }

    /// Waits for the GATT write queue to drain, in slices so cancel and
    /// disconnect are honoured promptly even mid-batch.
    func flush() throws {
        let deadline = Date().addingTimeInterval(180)
        while true {
            if let failure = currentFailure() {
                throw NinebotError.transport(failure)
            }
            if isCancelled() {
                throw NinebotError.transport("用户取消了刷机")
            }
            if session.waitForWritesDrained(timeout: 0.25) {
                return
            }
            if Date() > deadline {
                throw NinebotError.timeout("蓝牙写队列长时间未排空，已中止刷写；保持通电，重新连接后重新开始（支持断点续传）")
            }
        }
    }

    func read(timeout: TimeInterval) throws -> [UInt8]? {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while buffer.isEmpty {
            if let failure {
                throw NinebotError.transport(failure)
            }
            if closed {
                throw NinebotError.transport("蓝牙通道已关闭，刷写中断")
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                return nil
            }
            _ = condition.wait(until: Date().addingTimeInterval(min(remaining, 0.5)))
        }
        let out = buffer
        buffer = []
        return out
    }

    func close() {
        condition.lock()
        closed = true
        condition.broadcast()
        condition.unlock()
        if let token {
            session.endTftBleStream(token: token)
            self.token = nil
        }
    }

    private func append(_ frame: [UInt8]) {
        condition.lock()
        buffer.append(contentsOf: frame)
        condition.signal()
        condition.unlock()
    }

    private func fail(_ message: String) {
        condition.lock()
        if failure == nil {
            failure = "蓝牙刷写中断（\(message)），未确认完成。保持车辆通电，重新连接认证后重新开始刷机，车机会以 BEGIN 断点索引续传；不要以为已刷完。"
        }
        condition.broadcast()
        condition.unlock()
    }

    private func currentFailure() -> String? {
        condition.lock()
        defer { condition.unlock() }
        return failure
    }
}

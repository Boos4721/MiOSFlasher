import XCTest
@testable import MiOSFlasherCore

final class ConnectRecoveryPolicyTests: XCTestCase {

    // MARK: - 策略决策

    func testStalePeripheralOnFirstAttemptRediscovers() {
        XCTAssertEqual(ConnectRecoveryPolicy.action(after: .stalePeripheral, attempt: 1),
                       .rediscoverAndRetry)
    }

    func testConnectFailedAndTimeoutOnFirstAttemptRediscover() {
        XCTAssertEqual(ConnectRecoveryPolicy.action(after: .connectFailed, attempt: 1),
                       .rediscoverAndRetry)
        XCTAssertEqual(ConnectRecoveryPolicy.action(after: .connectTimeout, attempt: 1),
                       .rediscoverAndRetry)
    }

    func testSecondAttemptFailureIsFinal() {
        for kind in [ConnectFailureKind.stalePeripheral, .connectFailed, .connectTimeout] {
            XCTAssertEqual(ConnectRecoveryPolicy.action(after: kind, attempt: 2), .fail,
                           "\(kind) 第二次失败不应再重试")
        }
    }

    func testBluetoothUnavailableAndCancelledNeverRetry() {
        for attempt in [1, 2] {
            XCTAssertEqual(ConnectRecoveryPolicy.action(after: .bluetoothUnavailable, attempt: attempt), .fail)
            XCTAssertEqual(ConnectRecoveryPolicy.action(after: .cancelled, attempt: attempt), .fail)
        }
    }

    func testTimeoutsMatchWatchdogs() {
        XCTAssertEqual(ConnectRecoveryPolicy.timeout(forAttempt: 1), 10)
        XCTAssertEqual(ConnectRecoveryPolicy.timeout(forAttempt: 2), 12)
        XCTAssertEqual(ConnectRecoveryPolicy.timeoutMessage(attempt: 1), "GATT 连接超时（10 秒）")
        XCTAssertEqual(ConnectRecoveryPolicy.timeoutMessage(attempt: 2), "GATT 连接超时（12 秒）")
    }

    // MARK: - 重发现匹配

    func testRediscoveryMatchesByIdentifier() {
        let id = UUID()
        XCTAssertTrue(ConnectRecoveryPolicy.matchesRediscovery(
            targetID: id, targetName: "23DGB2632J1016",
            discoveredID: id, discoveredName: ""))
    }

    func testRediscoveryMatchesByNameWhenIdentifierChanged() {
        XCTAssertTrue(ConnectRecoveryPolicy.matchesRediscovery(
            targetID: UUID(), targetName: "23DGB2632J1016",
            discoveredID: UUID(), discoveredName: "23DGB2632J1016"))
    }

    func testRediscoveryRejectsOtherVehicle() {
        XCTAssertFalse(ConnectRecoveryPolicy.matchesRediscovery(
            targetID: UUID(), targetName: "23DGB2632J1016",
            discoveredID: UUID(), discoveredName: "23DGB9999J0001"))
    }

    func testRediscoveryRejectsEmptyNames() {
        XCTAssertFalse(ConnectRecoveryPolicy.matchesRediscovery(
            targetID: UUID(), targetName: "",
            discoveredID: UUID(), discoveredName: ""))
        XCTAssertFalse(ConnectRecoveryPolicy.matchesRediscovery(
            targetID: UUID(), targetName: "  ",
            discoveredID: UUID(), discoveredName: "23DGB2632J1016"))
    }

    // MARK: - 场景模拟（与 VehicleSession 相同的状态机走向）

    /// 模拟连接状态机：attempt 建连 → 失败按策略决策 → 重发现 → 重试。
    /// 返回最终结果与走过的阶段序列，用于断言两类真机场景。
    private enum SimOutcome: Equatable {
        case connected(attempt: Int)
        case failedNotFound
        case failed(kind: ConnectFailureKind, attempt: Int)
    }

    private func simulate(firstFailure: ConnectFailureKind?,
                          rediscoveryFindsVehicle: Bool,
                          secondFailure: ConnectFailureKind?) -> (SimOutcome, [String]) {
        var stages: [String] = []
        stages.append("attempt1")
        guard let firstFailure else { return (.connected(attempt: 1), stages) }
        switch ConnectRecoveryPolicy.action(after: firstFailure, attempt: 1) {
        case .fail:
            return (.failed(kind: firstFailure, attempt: 1), stages)
        case .rediscoverAndRetry:
            stages.append("rediscover")
            guard rediscoveryFindsVehicle else { return (.failedNotFound, stages) }
            stages.append("attempt2")
            guard let secondFailure else { return (.connected(attempt: 2), stages) }
            XCTAssertEqual(ConnectRecoveryPolicy.action(after: secondFailure, attempt: 2), .fail)
            return (.failed(kind: secondFailure, attempt: 2), stages)
        }
    }

    /// 场景 A（Pure 实机反馈）：缓存状态过期 → 点连接报错；自动重发现后连上。
    func testStaleCacheScenarioRecoversViaRediscovery() {
        for firstFailure in [ConnectFailureKind.stalePeripheral, .connectTimeout, .connectFailed] {
            let (outcome, stages) = simulate(firstFailure: firstFailure,
                                             rediscoveryFindsVehicle: true,
                                             secondFailure: nil)
            XCTAssertEqual(outcome, .connected(attempt: 2), "\(firstFailure) 应经重发现恢复")
            XCTAssertEqual(stages, ["attempt1", "rediscover", "attempt2"])
        }
    }

    /// 场景 B（真不可达）：车辆不在场，重发现窗口内无广播 → 有界失败并给出准确文案。
    func testUnreachableVehicleFailsAfterRediscoveryWindow() {
        let (outcome, stages) = simulate(firstFailure: .connectTimeout,
                                         rediscoveryFindsVehicle: false,
                                         secondFailure: nil)
        XCTAssertEqual(outcome, .failedNotFound)
        XCTAssertEqual(stages, ["attempt1", "rediscover"])
        XCTAssertEqual(ConnectRecoveryPolicy.notFoundMessage,
                       "未发现车辆广播，请确认仪表已上电、靠近仪表后重试")
    }

    /// 场景 C：重发现到了但第二次建连仍失败 → 报告第二次的真实失败，不再循环。
    func testSecondAttemptFailureReportedWithoutLoop() {
        let (outcome, stages) = simulate(firstFailure: .stalePeripheral,
                                         rediscoveryFindsVehicle: true,
                                         secondFailure: .connectFailed)
        XCTAssertEqual(outcome, .failed(kind: .connectFailed, attempt: 2))
        XCTAssertEqual(stages, ["attempt1", "rediscover", "attempt2"])
    }

    /// 场景 D：蓝牙未开 → 立即失败，不进入重发现（扫描同样不可用）。
    func testBluetoothOffFailsImmediately() {
        let (outcome, stages) = simulate(firstFailure: .bluetoothUnavailable,
                                         rediscoveryFindsVehicle: true,
                                         secondFailure: nil)
        XCTAssertEqual(outcome, .failed(kind: .bluetoothUnavailable, attempt: 1))
        XCTAssertEqual(stages, ["attempt1"])
    }

    /// 场景 E：缓存有效时首次建连直接成功，不触发任何恢复。
    func testFreshCacheConnectsDirectly() {
        let (outcome, stages) = simulate(firstFailure: nil,
                                         rediscoveryFindsVehicle: false,
                                         secondFailure: nil)
        XCTAssertEqual(outcome, .connected(attempt: 1))
        XCTAssertEqual(stages, ["attempt1"])
    }
}

import Foundation
import CoreBluetooth
import MiOSFlasherCore

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int

    var modelName: String? { VehicleModelCatalog.displayName(serial: name) }
    var looksLikeNinebot: Bool { VehicleModelCatalog.looksLikeNinebotName(name) }
    var displayLabel: String {
        var label = name.isEmpty ? "(无名称)" : name
        if let model = modelName { label += " [\(model)]" }
        return label + "  \(rssi) dBm"
    }
}

/// BLE link + Ninebot Encryption2 session with the dashboard.All state lives on a private serial queue; delegate…
final class VehicleSession: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    static let serviceNordic = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let txNordic = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    static let rxNordic = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
    static let serviceNinebot = CBUUID(string: "6E400001-0000-0000-006E-696E65626F74")
    static let txNinebot = CBUUID(string: "6E400002-0000-0000-006E-696E65626F74")
    static let rxNinebot = CBUUID(string: "6E400003-0000-0000-006E-696E65626F74")

    /// 认证/配对帧的目标板地址。
    static let authBoard: UInt8 = 0x04

    var onLog: ((String) -> Void)?
    var onDevices: (([DiscoveredDevice]) -> Void)?
    var onStatus: ((String) -> Void)?
    var onIdentity: ((VehicleIdentity) -> Void)?
    var onAuthenticated: (() -> Void)?
    var onDisconnected: ((String) -> Void)?
    var onBluetoothState: ((CBManagerState) -> Void)?
    /// 扫描停止（含 12 秒自动停止，build61）：AppModel 据此清 scanning。
    var onScanStopped: (() -> Void)?

    private let queue = DispatchQueue(label: "mios.vehicle.session")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var encryption: NinebotEncryption2?
    private var counter = 2
    private var highestReceived = -1
    private var rxBuffer = [UInt8]()
    private var deviceName = ""
    private var discoveryWatchdog: DispatchWorkItem?
    private var discoveryAttempts = 0
    private var maxWriteLength = 180
    private var scanWanted = false
    private var scanStopWork: DispatchWorkItem?
    private var deviceFlushWork: DispatchWorkItem?
    private var devices: [UUID: DiscoveredDevice] = [:]

    private struct PendingRequest {
        let predicate: @Sendable ([UInt8]) -> Bool
        let initial: Bool
        let failSafeAuth: Bool
        let disconnectOnTimeout: Bool
        let interim: (@Sendable ([UInt8]) -> Void)?
        let continuation: CheckedContinuation<[UInt8], Error>
        var timeoutItem: DispatchWorkItem?
    }

    private struct GattWriteJob {
        let chunks: [[UInt8]]
        let peripheral: CBPeripheral
        let tx: CBCharacteristic
        var chunkIndex: Int
        var attempt: Int
    }

    private var pending: PendingRequest?
    /// build83 蓝牙刷 TFT 流模式：批量 WRITE 期间 ack 不是一问一答，
    /// 解密后的 plain 帧直接投递给流处理器；与 pending 请求互斥。
    private var streamToken: UUID?
    private var streamHandler: (@Sendable ([UInt8]) -> Void)?
    private var streamFailureHandler: (@Sendable (String) -> Void)?
    private struct WriteDrainWaiter {
        let id: UUID
        let semaphore: DispatchSemaphore
    }
    private var writeDrainWaiters: [WriteDrainWaiter] = []
    private var writeCompletion: ((Error?) -> Void)?
    private var writeQueue: [GattWriteJob] = []
    private var activeWrite: GattWriteJob?
    private var writeAwaitingReady = false
    private var writeAwaitingCompletion = false
    private var writeStepScheduled = false
    /// 一次「连接车辆」请求的状态：attempt 1 用缓存外设建连，失败且属缓存过期类时转入 rediscovering（自动重扫描发现）再重试 attempt 2。
    private struct ConnectRequest {
        let device: DiscoveredDevice
        let continuation: CheckedContinuation<Void, Error>
        var attempt: Int
        var rediscovering: Bool
    }

    private var connectRequest: ConnectRequest?
    private var connectWatchdog: DispatchWorkItem?
    private var rediscoveryWork: DispatchWorkItem?
    /// attemptConnect 主动取消挂起的 .connecting 外设后，其 didDisconnect回调应被忽略一次，不能误判为建连途中被断。
    private var ignoreDisconnectFor: ObjectIdentifier?
    private var rssiContinuation: CheckedContinuation<Int?, Never>?
    private var rssiTimeoutWork: DispatchWorkItem?
    private var rssiGeneration = 0

    private(set) var isAuthenticated = false
    private(set) var identity: VehicleIdentity?

    /// 在私有串行队列上执行状态读写并返回结果，确保 encryption/counter/highestReceived/peripheral 等字段永远只在 `queue` 上被访问。
    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try body())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Lifecycle

    func start() {
        queue.async {
            guard self.central == nil else { return }
            self.central = CBCentralManager(delegate: self, queue: self.queue, options: [CBCentralManagerOptionShowPowerAlertKey: true])
        }
    }

    func startScan() {
        queue.async {
            self.scanWanted = true
            self.deviceFlushWork?.cancel()
            self.deviceFlushWork = nil
            self.devices.removeAll()
            self.onDevices?([])
            self.beginScanIfPossible()
            self.scanStopWork?.cancel()
            let stop = DispatchWorkItem { [weak self] in self?.stopScan() }
            self.scanStopWork = stop
            self.queue.asyncAfter(deadline: .now() + 12, execute: stop)
        }
    }

    func stopScan() {
        queue.async {
            self.scanWanted = false
            self.central?.stopScan()
            self.deviceFlushWork?.cancel()
            self.deviceFlushWork = nil
            let sorted = self.devices.values.sorted { $0.rssi > $1.rssi }
            self.onDevices?(sorted)
            self.onScanStopped?()
            self.onLog?("BLE 扫描已停止，共发现 \(self.devices.count) 台设备")
        }
    }

    private func beginScanIfPossible() {
        guard let central = central, central.state == .poweredOn, scanWanted else { return }
        if central.isScanning { return }
        onStatus?("正在扫描附近九号车辆...")
        onLog?("开始 BLE 扫描...")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func disconnect() {
        queue.async {
            self.connectWatchdog?.cancel()
            self.connectWatchdog = nil
            self.rediscoveryWork?.cancel()
            self.rediscoveryWork = nil
            if let request = self.connectRequest {
                self.connectRequest = nil
                self.stopInternalScanIfNeeded()
                request.continuation.resume(throwing: NinebotError.transport("已取消连接"))
            }
            self.failPending(NinebotError.transport("蓝牙连接已断开"))
            if let peripheral = self.peripheral {
                self.central?.cancelPeripheralConnection(peripheral)
            }
            self.resetLink()
            self.onDisconnected?("已断开车辆连接")
        }
    }

    private func resetLink() {
        disarmDiscoveryWatchdog()
        ignoreDisconnectFor = nil
        peripheral?.delegate = nil
        peripheral = nil
        tx = nil
        rx = nil
        rxBuffer.removeAll()
        isAuthenticated = false
        identity = nil
        encryption = nil
        counter = 2
        highestReceived = -1
        writeCompletion = nil
        streamToken = nil
        streamHandler = nil
        streamFailureHandler = nil
        signalWriteDrainWaiters()
        writeQueue.removeAll()
        activeWrite = nil
        writeAwaitingReady = false
        writeAwaitingCompletion = false
        writeStepScheduled = false
        rssiGeneration += 1
        rssiTimeoutWork?.cancel()
        rssiTimeoutWork = nil
        if let pending = rssiContinuation {
            rssiContinuation = nil
            pending.resume(returning: nil)
        }
    }

    /// Read the live BLE link RSSI (read-only).
    func readRSSI(timeout: TimeInterval = 1.5) async -> Int? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            queue.async {
                guard let peripheral = self.peripheral else {
                    continuation.resume(returning: nil)
                    return
                }
                if let existing = self.rssiContinuation {
                    self.rssiContinuation = nil
                    self.rssiTimeoutWork?.cancel()
                    self.rssiTimeoutWork = nil
                    existing.resume(returning: nil)
                }
                self.rssiGeneration += 1
                let generation = self.rssiGeneration
                self.rssiContinuation = continuation
                peripheral.readRSSI()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.rssiGeneration == generation, let pending = self.rssiContinuation else { return }
                    self.rssiContinuation = nil
                    self.rssiTimeoutWork = nil
                    pending.resume(returning: nil)
                }
                self.rssiTimeoutWork = work
                self.queue.asyncAfter(deadline: .now() + timeout, execute: work)
            }
        }
    }

    /// Remaining Encryption2 frame counters before the 16-bit counter space is exhausted (read-only).
    func encryptionCounterHeadroom() async -> Int {
        (try? await onQueue { 65536 - self.counter }) ?? 0
    }

    /// 同步版 headroom（蓝牙刷 TFT 的同步会话线程调用）。
    func encryptionCounterHeadroomSync() -> Int {
        queue.sync { 65536 - counter }
    }

    // MARK: - BLE TFT IAP stream (build83 preview)

    /// 进入流模式：此后解密的 plain 帧投递给 handler，断连/写失败走
    /// failure。流模式与一问一答 pending 请求互斥，认证后才能进入。
    func beginTftBleStream(handler: @escaping @Sendable ([UInt8]) -> Void,
                           failure: @escaping @Sendable (String) -> Void) throws -> UUID {
        var result: Result<UUID, Error>!
        queue.sync {
            if streamToken != nil || pending != nil {
                result = .failure(NinebotError.transport("蓝牙通道正忙，无法开始蓝牙刷写"))
            } else if !isAuthenticated {
                result = .failure(NinebotError.transport("请先完成蓝牙连接与认证，再用蓝牙刷 TFT"))
            } else {
                let token = UUID()
                streamToken = token
                streamHandler = handler
                streamFailureHandler = failure
                onLog?("[BLE-TFT] 进入蓝牙 IAP 流模式 (counter headroom=\(65536 - counter))")
                result = .success(token)
            }
        }
        return try result.get()
    }

    func endTftBleStream(token: UUID) {
        queue.sync {
            guard streamToken == token else { return }
            streamToken = nil
            streamHandler = nil
            streamFailureHandler = nil
            onLog?("[BLE-TFT] 退出蓝牙 IAP 流模式")
        }
    }

    /// 流模式发送一帧 plain 帧（同步入队加密；GATT 写队列串行排空）。
    /// WRITE 包不逐包打日志，避免 3 万余行日志淹没日志页与主线程。
    func sendStreamFrame(_ plain: [UInt8]) throws {
        var result: Result<Void, Error>!
        queue.sync {
            guard streamToken != nil else {
                result = .failure(NinebotError.transport("蓝牙通道已断开，刷写中断"))
                return
            }
            guard isAuthenticated else {
                result = .failure(NinebotError.transport("车辆蓝牙认证已失效，刷写中断"))
                return
            }
            do {
                try sendEncryptedRequest(plain, logPayload: false)
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        try result.get()
    }

    /// 等待 GATT 写队列排空（flush 语义）；超时返回 false 供调用方
    /// 分片等待并检查取消/断连。
    func waitForWritesDrained(timeout: TimeInterval) -> Bool {
        let waiter = WriteDrainWaiter(id: UUID(), semaphore: DispatchSemaphore(value: 0))
        queue.sync {
            if activeWrite == nil && writeQueue.isEmpty {
                waiter.semaphore.signal()
            } else {
                writeDrainWaiters.append(waiter)
            }
        }
        if waiter.semaphore.wait(timeout: .now() + timeout) == .success {
            return true
        }
        queue.sync { writeDrainWaiters.removeAll { $0.id == waiter.id } }
        return false
    }

    private func signalWriteDrainWaiters() {
        guard !writeDrainWaiters.isEmpty else { return }
        let waiters = writeDrainWaiters
        writeDrainWaiters = []
        for waiter in waiters { waiter.semaphore.signal() }
    }

    private func signalWriteDrainWaitersIfDrained() {
        guard activeWrite == nil, writeQueue.isEmpty else { return }
        signalWriteDrainWaiters()
    }

    // MARK: - Connect

    /// Establishes the GATT link; the vehicle identity is delivered through onIdentity once the Encryption2 handshake…
    func connect(_ device: DiscoveredDevice) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let central = self.central else {
                    continuation.resume(throwing: NinebotError.transport("蓝牙尚未初始化"))
                    return
                }
                guard central.state == .poweredOn else {
                    continuation.resume(throwing: NinebotError.transport("请先打开手机蓝牙"))
                    return
                }
                if let previous = self.connectRequest {
                    self.connectRequest = nil
                    self.connectWatchdog?.cancel()
                    self.connectWatchdog = nil
                    self.rediscoveryWork?.cancel()
                    self.rediscoveryWork = nil
                    self.stopInternalScanIfNeeded()
                    previous.continuation.resume(throwing: NinebotError.transport("连接请求已被新的连接替代"))
                }
                self.scanWanted = false
                central.stopScan()
                self.connectRequest = ConnectRequest(device: device, continuation: continuation,
                                                     attempt: 1, rediscovering: false)
                self.deviceName = device.name
                self.onLog?("selected=\(device.name) id=\(device.id.uuidString.prefix(8))")
                if let peripheral = central.retrievePeripherals(withIdentifiers: [device.id]).first {
                    self.attemptConnect(peripheral, discoveredName: device.name)
                } else {
                    self.onLog?("[WARN] 缓存外设已不可见，自动重新搜索车辆")
                    self.beginRediscovery(reason: "设备已不可见")
                }
            }
        }
    }

    /// 对指定外设发起一次建连（attempt 由 connectRequest 记录）。
    private func attemptConnect(_ peripheral: CBPeripheral, discoveredName: String) {
        guard let request = connectRequest, let central = central else { return }
        if let old = self.peripheral, old !== peripheral {
            central.cancelPeripheralConnection(old)
            old.delegate = nil
        }
        self.peripheral = peripheral
        peripheral.delegate = self
        rxBuffer.removeAll()
        counter = 2
        highestReceived = -1
        isAuthenticated = false
        let name = discoveredName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { deviceName = name }
        if peripheral.state == .connected {
            onLog?("外设已处于连接状态，直接进入服务发现")
            handleGattConnected(peripheral)
            return
        }
        if peripheral.state == .connecting {
            // 清掉挂起的旧连接尝试，避免与本次 connect 互相干扰；这次主动取消触发的 didDisconnect 忽略一次。
            ignoreDisconnectFor = ObjectIdentifier(peripheral)
            central.cancelPeripheralConnection(peripheral)
        }
        onStatus?(request.attempt <= 1 ? "正在建立 BLE 连接..." : ConnectRecoveryPolicy.retryingStatus)
        // CoreBluetooth 的 connect 没有超时回调：设备休眠/离开范围时会一直挂着。
        connectWatchdog?.cancel()
        let attempt = request.attempt
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self,
                  let current = self.connectRequest,
                  current.attempt == attempt, !current.rediscovering else { return }
            self.connectWatchdog = nil
            self.onLog?("[ERR] \(ConnectRecoveryPolicy.timeoutMessage(attempt: attempt))，已取消等待")
            self.handleConnectFailure(.connectTimeout,
                                      error: NinebotError.timeout(ConnectRecoveryPolicy.timeoutMessage(attempt: attempt)),
                                      disconnectedReason: "蓝牙连接超时：请靠近车辆、确认车辆开机后重试")
        }
        connectWatchdog = watchdog
        queue.asyncAfter(deadline: .now() + ConnectRecoveryPolicy.timeout(forAttempt: attempt), execute: watchdog)
        central.connect(peripheral, options: nil)
    }

    /// 建连失败分流：缓存过期类失败自动重发现重试，真失败才收尾报错。
    private func handleConnectFailure(_ kind: ConnectFailureKind, error: Error, disconnectedReason: String) {
        guard let request = connectRequest else { return }
        connectWatchdog?.cancel()
        connectWatchdog = nil
        switch ConnectRecoveryPolicy.action(after: kind, attempt: request.attempt) {
        case .rediscoverAndRetry:
            beginRediscovery(reason: FriendlyError.message(for: error, context: "蓝牙连接"))
        case .fail:
            finishConnectFailure(error, disconnectedReason: disconnectedReason)
        }
    }

    /// 自动重新扫描发现目标车辆；命中后用新外设对象重试建连。
    private func beginRediscovery(reason: String) {
        guard var request = connectRequest, let central = central else { return }
        request.rediscovering = true
        request.attempt += 1
        connectRequest = request
        if let peripheral = self.peripheral {
            central.cancelPeripheralConnection(peripheral)
            peripheral.delegate = nil
        }
        resetLink()
        onStatus?(ConnectRecoveryPolicy.rediscoveringStatus)
        onLog?("[WARN] 建连未响应（\(reason)），自动重新搜索车辆...")
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        rediscoveryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  let current = self.connectRequest, current.rediscovering else { return }
            self.rediscoveryWork = nil
            self.onLog?("[ERR] 重发现窗口内未找到车辆广播")
            self.finishConnectFailure(NinebotError.transport(ConnectRecoveryPolicy.notFoundMessage),
                                      disconnectedReason: ConnectRecoveryPolicy.notFoundMessage)
        }
        rediscoveryWork = work
        queue.asyncAfter(deadline: .now() + ConnectRecoveryPolicy.rediscoveryWindow, execute: work)
    }

    /// 连接请求最终失败：清理状态、恢复 continuation 并通知上层断开。
    private func finishConnectFailure(_ error: Error, disconnectedReason: String) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        rediscoveryWork?.cancel()
        rediscoveryWork = nil
        stopInternalScanIfNeeded()
        let request = connectRequest
        connectRequest = nil
        onLog?("[ERR] \(error.localizedDescription)")
        failPending(error)
        if let peripheral = self.peripheral {
            central?.cancelPeripheralConnection(peripheral)
            peripheral.delegate = nil
        }
        resetLink()
        request?.continuation.resume(throwing: error)
        onDisconnected?(disconnectedReason)
    }

    /// 停掉连接恢复用的内部扫描；用户自己的扫描（scanWanted）不受影响。
    private func stopInternalScanIfNeeded() {
        guard !scanWanted else { return }
        central?.stopScan()
    }

    /// GATT 已连接（didConnect 或外设本就处于连接状态）：发现服务并恢复连接请求。
    private func handleGattConnected(_ peripheral: CBPeripheral) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        rediscoveryWork?.cancel()
        rediscoveryWork = nil
        stopInternalScanIfNeeded()
        onStatus?("蓝牙已连接，正在识别车辆服务...")
        maxWriteLength = Swift.max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        onLog?("GATT connected, maxWrite=\(maxWriteLength)")
        discoveryAttempts = 0
        peripheral.discoverServices(nil)
        armDiscoveryWatchdog(stage: "发现服务") { [weak peripheral] in
            peripheral?.discoverServices(nil)
        }
        if let request = connectRequest {
            connectRequest = nil
            request.continuation.resume()
        }
    }

    // MARK: - Handshake

    private func startHandshake() {
        guard !deviceName.isEmpty else {
            fail("蓝牙广播名称为空，无法派生 Encryption2 初始密钥")
            return
        }
        encryption = NinebotEncryption2(bluetoothName: deviceName)
        onStatus?("通道就绪，正在读取车辆 SN 与身份...")
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let identity = try await self.precomm()
                self.queue.async {
                    self.identity = identity
                    self.onIdentity?(identity)
                    self.onLog?("识别车辆 SN=\(identity.serial) savedKey=\(identity.savedKeyOnVehicle)")
                }
            } catch {
                self.queue.async {
                    self.fail(FriendlyError.message(for: error, context: "蓝牙连接"))
                }
            }
        }
    }

    /// 0x5B 握手：最多 3 次。
    func precomm() async throws -> VehicleIdentity {
        var lastError: Error = NinebotError.timeout("BLE 握手超时")
        for attempt in 1...3 {
            do {
                let frame = try await perform(timeout: 6, initial: true, failSafeAuth: true,
                                              predicate: { $0.count >= 23 && $0[3] == 4 && $0[5] == 91 },
                                              interim: nil) {
                    try self.sendInitial(Hex.decode("5AA5003E045B00"))
                }
                onLog?("[0x5B] 第 \(attempt) 次应答 \(frame.count) B: \(Hex.encode(frame))")
                let name = try await onQueue { self.deviceName }
                let made = try VehicleIdentity.make(savedKeyOnVehicle: frame[6] != 0,
                                                    authParameter: Array(frame[7..<23]),
                                                    responseFrame: frame,
                                                    deviceName: name)
                onLog?("SN=\(made.identity.serial) 来源=\(made.source) savedKey=\(made.identity.savedKeyOnVehicle)")
                return made.identity
            } catch {
                lastError = error
                onLog?("[WARN] 握手第 \(attempt)/3 次失败: \(error.localizedDescription)")
                if attempt < 3 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        throw lastError
    }

    func login(identity: VehicleIdentity, key: [UInt8]) async throws {
        guard identity.savedKeyOnVehicle else {
            throw NinebotError.transport("车辆未保存 BLE 密钥，请先点击「临时配对」")
        }
        try await onQueue {
            guard let encryption = self.encryption else { throw NinebotError.transport("还没和车辆建立安全连接：请先在刷机页连接车辆并完成配对，再重试") }
            self.onStatus?("正在使用本机已存密钥认证...")
            try encryption.establish(password16: key, auth16: identity.authParameter)
            self.counter = 2
            self.highestReceived = -1
        }
        try await authenticate(identity: identity, isAutoLogin: true)
    }

    /// 手动「使用本机密钥登录」：与自动登录同一条 0x5D 认证路径（不按车把键、不换密钥），
    /// 区别仅在失败后隔 500ms 重试一次（超时/未知错误；密钥明确无效或蓝牙已断不重试，
    /// 直接抛回上层导向临时配对）。自动登录仍只试一次，时序不变。
    func loginWithSavedKey(identity: VehicleIdentity, key: [UInt8]) async throws {
        do {
            try await login(identity: identity, key: key)
        } catch {
            guard PairingMethodPolicy.shouldRetryManualSavedKeyLogin(after: error) else {
                throw error
            }
            onLog?("[AUTH] 本机密钥登录首次未通过 (\(error.localizedDescription))，\(PairingMethodPolicy.manualRetryDelayMilliseconds)ms 后重试一次")
            onStatus?("本机密钥登录未通过，正在重试一次...")
            try await sleep(milliseconds: PairingMethodPolicy.manualRetryDelayMilliseconds)
            try await login(identity: identity, key: key)
        }
    }

    func pair(identity: VehicleIdentity) async throws -> [UInt8] {
        var secret = NinebotEncryption2.randomBytes(32)
        let pairingKey = Array(secret[0..<16])

        try await onQueue {
            guard let encryption = self.encryption else { throw NinebotError.transport("还没和车辆建立安全连接：请先在刷机页连接车辆并完成配对，再重试") }
            self.counter = 2
            self.highestReceived = -1
            if identity.savedKeyOnVehicle {
                try encryption.establish(password16: pairingKey, auth16: identity.authParameter)
                self.onStatus?("正在准备临时配对...")
                self.onLog?("[PAIR] 车辆已有密钥记录，按原流程发送 3 次 0x5D 预认证")
            } else {
                // 新车还没有这个随机密钥，先用它做 0x5D 会产生无效 MAC；部分新固件会立刻断开 BLE。
                self.onLog?("[PAIR] 车辆未保存密钥，跳过 0x5D 预认证，直接发送 0x5C 配对请求")
            }
        }

        if identity.savedKeyOnVehicle {
            for _ in 0..<3 {
                let frame = try NinebotFrame.buildPlain(dst: VehicleSession.authBoard,
                                                        cmd: 0x5D,
                                                        index: 0x00,
                                                        payload: identity.serialBytes)
                try await onQueue {
                    try self.sendEncryptedNoWait(frame)
                }
                try await sleep(milliseconds: 510)
            }
        }

        try await onQueue {
            guard let encryption = self.encryption else { throw NinebotError.transport("还没和车辆建立安全连接：请先在刷机页连接车辆并完成配对，再重试") }
            try encryption.establishPairing(auth16: identity.authParameter)
            self.highestReceived = -1
        }
        let pairingSecret = secret
        let reply = try await perform(timeout: 60, initial: false, failSafeAuth: false, disconnectOnTimeout: true,
                                      predicate: { $0.count >= 7 && $0[3] == 4 && $0[5] == 92 && $0[6] != 0 },
                                      interim: { frame in
            self.onLog?("[PAIR] 收到中间帧 len=\(frame.count) status=\(frame[6])，仍在等车把按键确认")
            if frame[6] == 0 {
                self.onStatus?("请在实车车把按键上确认配对（60 秒内）...")
            }
        }) {
            let plain = try NinebotFrame.buildPlain(dst: VehicleSession.authBoard, cmd: 0x5C, index: 0x00, payload: pairingSecret)
            try self.sendEncryptedRequest(plain)
            self.onStatus?("已发送配对请求，请按一下车把按键确认...")
        }
        onLog?("[PAIR] 0x5C 应答 \(reply.count) B status=\(reply[6])")
        guard reply[6] == 1 else {
            throw NinebotError.rejected("车辆拒绝临时配对")
        }
        let key = pairingKey
        secret.removeAll()
        try await onQueue {
            guard let encryption = self.encryption else { throw NinebotError.transport("还没和车辆建立安全连接：请先在刷机页连接车辆并完成配对，再重试") }
            try encryption.establish(password16: key, auth16: identity.authParameter)
            self.highestReceived = -1
        }
        try await authenticate(identity: identity, isAutoLogin: false)
        return key
    }

    private func authenticate(identity: VehicleIdentity, isAutoLogin: Bool) async throws {
        let frame = try await perform(timeout: isAutoLogin ? 3.5 : 6, initial: false,
                                      failSafeAuth: isAutoLogin,
                                      disconnectOnTimeout: !isAutoLogin,
                                      predicate: { $0.count >= 7 && $0[3] == 4 && $0[5] == 93 },
                                      interim: nil) {
            try self.sendEncryptedRequest(try NinebotFrame.buildPlain(dst: VehicleSession.authBoard,
                                                                      cmd: 0x5D,
                                                                      index: 0x00,
                                                                      payload: identity.serialBytes))
        }
        onLog?("[AUTH] 0x5D 应答 \(frame.count) B status=\(frame[6])")
        guard frame[6] == 1 else {
            let message = isAutoLogin ? "本机已存密钥已过期（MAC 不匹配）" : "车辆拒绝密钥认证"
            throw NinebotError.rejected(message)
        }
        try await onQueue {
            self.isAuthenticated = true
            self.onAuthenticated?()
        }
    }

    // MARK: - Register access

    func readRegister(board: UInt8, register: UInt8, length: Int, timeout: TimeInterval) async throws -> [UInt8] {
        let frame = try await perform(timeout: timeout, initial: false, failSafeAuth: false,
                                      predicate: { frame in
            frame.count >= 7 && frame[3] == board && frame[4] == NinebotFrame.srcApp
                && frame[5] == 4 && frame[6] == register
        }, interim: nil) {
            guard self.isAuthenticated else { throw NinebotError.transport("车辆尚未完成认证") }
            try self.sendEncryptedRequest(try NinebotFrame.buildPlain(dst: board,
                                                                      cmd: 1,
                                                                      index: register,
                                                                      payload: [UInt8(length & 0xFF)]))
        }
        return frame.count > 7 ? Array(frame[7...]) : []
    }

    func readTftWifiInfo() async throws -> TftWifiInfo {
        let allowed = try await onQueue { self.isAuthenticated }
        guard allowed else { throw NinebotError.transport("请先完成蓝牙连接与认证") }
        let ssid = NinebotText.trimNullAscii(try await readRegister(board: NinebotFrame.boardTft, register: 227, length: 16, timeout: 3.5))
        var password = ""
        if let raw = try? await readRegister(board: NinebotFrame.boardTft, register: 235, length: 8, timeout: 2.5) {
            password = NinebotText.trimNullAscii(raw)
        }
        var ip = "192.168.1.1"
        if let raw = try? await readRegister(board: NinebotFrame.boardTft, register: 239, length: 4, timeout: 3),
           let parsed = NinebotText.parseIPv4(raw), parsed != "0.0.0.0" {
            ip = parsed
        }
        var port = 16868
        if let raw = try? await readRegister(board: NinebotFrame.boardTft, register: 243, length: 4, timeout: 2.5), raw.count >= 4 {
            let value = Int(raw.u32le(at: 0))
            if value > 0 && value <= 65535 { port = value }
        }
        return TftWifiInfo(ssid: ssid, password: password, ip: ip, otaPort: port)
    }

    func probeVersions() async -> (tft: Int?, dis: Int?) {
        var tft: Int?
        var dis: Int?
        if let raw = try? await readRegister(board: NinebotFrame.boardTft, register: 1, length: 2, timeout: 2.5), raw.count >= 2 {
            tft = raw.u16le(at: 0)
        } else if let raw = try? await readRegister(board: NinebotFrame.boardTft, register: 26, length: 2, timeout: 1.8), raw.count >= 2 {
            tft = raw.u16le(at: 0)
        }
        if let raw = try? await readRegister(board: NinebotFrame.boardDis, register: 26, length: 2, timeout: 1.8), raw.count >= 2 {
            dis = raw.u16le(at: 0)
        }
        return (tft, dis)
    }

    // MARK: - Hidden DIS IAP (build74 preview)
    // Protocol reference: huajiaoshu520/NinebotDebug-iOS (MIT) DIS writeDIS:
    // board 0x01, BEGIN payload = u32le size only, 128B WRITE packets acked
    // one by one (index = packet & 0xFF), status=5 retransmit (max 3),
    // CRC payload = u32le one's-complement byte sum, then RESET no-wait.
    // No firmware is bundled; caller validates the container beforehand.
    func writeDisFirmware(_ data: [UInt8], info: DisFirmwareInfo,
                          onStage: @escaping @Sendable (String) -> Void,
                          onProgress: @escaping @Sendable (Int, Int) -> Void) async throws {
        let allowed = try await onQueue { self.isAuthenticated }
        guard allowed else { throw NinebotError.transport("请先完成蓝牙连接与认证，再刷 DIS") }
        func iap(cmd: UInt8, index: UInt8, payload: [UInt8], timeout: TimeInterval) async throws -> [UInt8] {
            try await perform(timeout: timeout, initial: false, failSafeAuth: false,
                              predicate: { frame in
                frame.count >= 7 && frame[3] == NinebotFrame.boardDis
                    && frame[4] == NinebotFrame.srcApp && (7...11).contains(frame[5])
            }, interim: nil) {
                guard self.isAuthenticated else { throw NinebotError.transport("车辆尚未完成认证") }
                try self.sendEncryptedRequest(try NinebotFrame.buildPlain(
                    dst: NinebotFrame.boardDis, cmd: cmd, index: index, payload: payload))
            }
        }
        onStage("DIS IAP BEGIN（\(data.count) B，共 \(info.packetCount) 包）…")
        let begin = try await iap(cmd: 7, index: 0,
                                  payload: NinebotTea.le32(UInt32(data.count)), timeout: 3)
        guard begin[6] == 0 else {
            throw NinebotError.rejected("DIS IAP BEGIN 被拒绝 status=\(begin[6])，未写入。保持静止通电、确认车型版本后重试。")
        }
        var packet = 0
        var retry = 0
        while packet < info.packetCount {
            let reply = try await iap(cmd: 8, index: UInt8(packet & 0xFF),
                                      payload: DisFirmwareValidator.packet(data, index: packet),
                                      timeout: 5)
            let status = reply[6]
            if status == 5, retry < 3 {
                retry += 1
                onStage("DIS 请求重传第 \(packet + 1) 包（\(retry)/3）…")
                continue
            }
            guard status == 0 else {
                throw NinebotError.rejected(
                    "DIS IAP WRITE 失败 status=\(status)，第 \(packet + 1)/\(info.packetCount) 包。不要断电，重新连接认证后整包重刷（DIS 无断点续传）。")
            }
            retry = 0
            packet += 1
            onProgress(packet, info.packetCount)
        }
        onStage("DIS 分包完成，发送 IAP CRC 校验…")
        let crc = try await iap(cmd: 9, index: 0,
                                payload: NinebotTea.le32(info.iapChecksum), timeout: 5)
        guard crc[6] == 0 else {
            throw NinebotError.rejected("DIS IAP CRC 校验被拒绝 status=\(crc[6])，未发送 RESET。不要断电，整包重刷或刷回滚包。")
        }
        onStage("DIS CRC 通过，发送 RESET，等待仪表重启…")
        try await onQueue {
            guard self.isAuthenticated else { throw NinebotError.transport("蓝牙连接已改变，DIS RESET 未发送") }
            try self.sendEncryptedNoWait(try NinebotFrame.buildPlain(
                dst: NinebotFrame.boardDis, cmd: 10, index: 0, payload: []))
        }
        onProgress(info.packetCount, info.packetCount)
    }

    // MARK: - Request plumbing

    private func perform(timeout: TimeInterval,
                         initial: Bool,
                         failSafeAuth: Bool,
                         disconnectOnTimeout: Bool = false,
                         predicate: @escaping @Sendable ([UInt8]) -> Bool,
                         interim: (@Sendable ([UInt8]) -> Void)?,
                         send: @escaping @Sendable () throws -> Void) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            queue.async {
                guard self.pending == nil, self.streamToken == nil else {
                    continuation.resume(throwing: NinebotError.transport("上一条 BLE 请求尚未结束"))
                    return
                }
                var request = PendingRequest(predicate: predicate,
                                             initial: initial,
                                             failSafeAuth: failSafeAuth,
                                             disconnectOnTimeout: disconnectOnTimeout,
                                             interim: interim,
                                             continuation: continuation)
                let work = DispatchWorkItem { [weak self] in
                    self?.timeoutPending()
                }
                request.timeoutItem = work
                self.pending = request
                self.queue.asyncAfter(deadline: .now() + timeout, execute: work)
                do {
                    try send()
                } catch {
                    self.failPending(error)
                }
            }
        }
    }

    private func timeoutPending() {
        guard let request = pending else { return }
        pending = nil
        request.continuation.resume(throwing: NinebotError.timeout("BLE 响应超时"))
        if request.disconnectOnTimeout {
            fail("车辆关键响应超时，已断开以保证状态一致")
        }
    }

    private func completePending(_ frame: [UInt8]) {
        guard let request = pending else { return }
        pending = nil
        request.timeoutItem?.cancel()
        request.continuation.resume(returning: frame)
    }

    private func failPending(_ error: Error) {
        if let failure = streamFailureHandler {
            streamToken = nil
            streamHandler = nil
            streamFailureHandler = nil
            failure(error.localizedDescription)
        }
        guard let request = pending else { return }
        pending = nil
        request.timeoutItem?.cancel()
        request.continuation.resume(throwing: error)
    }

    private func nextCounter() throws -> Int {
        let value = counter
        counter += 1
        if value > 65535 { throw NinebotError.crypto("与车辆的安全连接已过期：请断开后重新连接车辆再试") }
        return value
    }

    private func sendInitial(_ plain: [UInt8]) throws {
        guard let encryption = encryption else { throw NinebotError.transport("还没和车辆建立安全连接：请先在刷机页连接车辆并完成配对，再重试") }
        onLog?("[TX] 初始帧 plain=\(Hex.encode(plain))")
        try sendWire(try encryption.encryptInitial(plain))
    }

    private func sendEncryptedRequest(_ plain: [UInt8], logPayload: Bool = true) throws {
        guard let encryption = encryption else { throw NinebotError.transport("还没和车辆建立安全连接：请先在刷机页连接车辆并完成配对，再重试") }
        let counterValue = try nextCounter()
        if logPayload {
            onLog?("[TX] counter=\(counterValue) plain=\(Hex.encode(plain))")
        } else if plain.count >= 7, plain[5] != NinebotFrame.IapCmd.write.rawValue {
            onLog?("[TX-BLE-TFT] cmd=\(plain[5]) index=\(plain[6]) counter=\(counterValue)")
        }
        try sendWire(try encryption.encryptFrame(counter: counterValue, plainFrame: plain))
    }

    private func sendEncryptedNoWait(_ plain: [UInt8]) throws {
        try sendEncryptedRequest(plain)
    }

    private func sendWire(_ wire: [UInt8]) throws {
        guard let peripheral = peripheral, let tx = tx else {
            throw NinebotError.transport("蓝牙通道未就绪")
        }
        // iOS 的 MTU 协商发生在 didConnect 之后，didConnect 里读到的往往还是默认 23。
        let usesResponse = tx.properties.contains(.write)
        let live = peripheral.maximumWriteValueLength(for: usesResponse ? .withResponse : .withoutResponse)
        let chunkSize = Swift.max(20, live)
        if chunkSize != maxWriteLength {
            maxWriteLength = chunkSize
            onLog?("GATT 写长度更新为 \(chunkSize)（MTU 协商完成）")
        }
        var chunks = [[UInt8]]()
        var offset = 0
        while offset < wire.count {
            let end = Swift.min(wire.count, offset + chunkSize)
            chunks.append(Array(wire[offset..<end]))
            offset = end
        }
        if chunks.count > 1 {
            onLog?("[WARN] 帧 \(wire.count) B 被切成 \(chunks.count) 片（每片 \(chunkSize) B），车机可能不重组")
        }
        // 串行写入队列：等待 peripheralIsReady 或 didWriteValue 期间到达的新帧排队，不会覆盖前一个待写回调，也不会丢片。
        writeQueue.append(GattWriteJob(chunks: chunks,
                                       peripheral: peripheral,
                                       tx: tx,
                                       chunkIndex: 0,
                                       attempt: 0))
        pumpWrites()
    }

    private func pumpWrites() {
        if writeAwaitingReady || writeAwaitingCompletion || writeStepScheduled { return }
        if activeWrite == nil {
            guard !writeQueue.isEmpty else {
                signalWriteDrainWaitersIfDrained()
                return
            }
            activeWrite = writeQueue.removeFirst()
        }
        guard let job = activeWrite else { return }
        guard job.chunkIndex < job.chunks.count else {
            activeWrite = nil
            pumpWrites()
            return
        }
        let usesResponse = job.tx.properties.contains(.write)
        if !usesResponse && !job.peripheral.canSendWriteWithoutResponse {
            writeAwaitingReady = true
            return
        }
        let chunk = job.chunks[job.chunkIndex]
        if usesResponse {
            writeAwaitingCompletion = true
            writeCompletion = { [weak self] error in
                guard let self = self else { return }
                self.writeCompletion = nil
                self.writeAwaitingCompletion = false
                guard var current = self.activeWrite else { return }
                if let error = error {
                    // 与安卓一致：写入失败重试几次再放弃。
                    if current.attempt < 3 {
                        current.attempt += 1
                        self.activeWrite = current
                        self.onLog?("[WARN] GATT 写入失败（\(error.localizedDescription)），重试第 \(current.attempt) 次")
                        self.scheduleWritePump(after: 0.012)
                    } else {
                        self.onLog?("[ERR] GATT 写入失败，已放弃并中止等待中的请求: \(error.localizedDescription)")
                        self.failWriteJob(NinebotError.transport(FriendlyError.message(for: error, context: "蓝牙写入") + " 请靠近车辆后重试。"))
                    }
                    return
                }
                current.chunkIndex += 1
                current.attempt = 0
                self.activeWrite = current
                self.pumpWrites()
            }
            job.peripheral.writeValue(Data(chunk), for: job.tx, type: .withResponse)
        } else {
            job.peripheral.writeValue(Data(chunk), for: job.tx, type: .withoutResponse)
            activeWrite?.chunkIndex += 1
            activeWrite?.attempt = 0
            scheduleWritePump(after: 0.006)
        }
    }

    private func scheduleWritePump(after delay: TimeInterval) {
        guard !writeStepScheduled else { return }
        writeStepScheduled = true
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            self.writeStepScheduled = false
            self.pumpWrites()
        }
    }

    private func failWriteJob(_ error: Error) {
        signalWriteDrainWaiters()
        writeQueue.removeAll()
        activeWrite = nil
        writeAwaitingReady = false
        writeAwaitingCompletion = false
        writeStepScheduled = false
        writeCompletion = nil
        failPending(error)
    }

    private func handleNotification(_ value: [UInt8]) {
        guard !value.isEmpty else { return }
        rxBuffer.append(contentsOf: value)
        while let popped = NinebotFrame.popWireFrame(rxBuffer) {
            rxBuffer.removeFirst(popped.consumed)
            dispatch(popped.frame)
        }
    }

    private func dispatch(_ wire: [UInt8]) {
        guard let encryption = encryption else {
            onLog?("[WARN] 收到 BLE 通知但安全连接未建立，已丢弃 (len=\(wire.count))")
            return
        }
        let request = pending
        if request == nil && streamHandler == nil {
            onLog?("[WARN] 收到 BLE 通知但当前没有等待中的请求，已丢弃 (len=\(wire.count))")
            return
        }
        var plain: [UInt8]
        var frameCounter = -1
        do {
            if request?.initial == true {
                plain = try encryption.decryptInitial(wire)
            } else {
                let decoded = try encryption.decryptFrame(wire)
                frameCounter = decoded.counter
                if !decoded.valid {
                    if request?.failSafeAuth == true {
                        onLog?("[ERR] 帧 MAC 校验失败，按密钥过期处理 (len=\(wire.count))")
                        failPending(NinebotError.crypto("本机已存密钥已过期（MAC 不匹配）"))
                        return
                    }
                    onLog?("[WARN] 忽略一帧 MAC 不匹配的 BLE 通知 (len=\(wire.count))")
                    return
                }
                if decoded.counter <= highestReceived {
                    onLog?("[WARN] 丢弃计数未递增的帧 (counter=\(decoded.counter) <= 已收最大 \(highestReceived), len=\(wire.count))")
                    return
                }
                highestReceived = decoded.counter
                counter = Swift.max(counter, decoded.counter + 1)
                plain = decoded.plain
            }
        } catch {
            onLog?("[WARN] BLE 通知解密失败: \(error.localizedDescription)")
            return
        }
        guard plain.count >= 7, plain.count == Int(plain[2]) + 7 else {
            onLog?("[WARN] 忽略长度不一致的 BLE 通知帧 (len=\(plain.count))")
            return
        }
        if let streamHandler {
            // 流模式：不逐帧打日志，plain 帧交给蓝牙 IAP 会话按 ack 过滤。
            streamHandler(plain)
            return
        }
        guard let request else { return }
        if request.predicate(plain) {
            onLog?("[DBG] 命中应答 len=\(plain.count) src=\(plain[3]) cmd=\(plain[5]) status=\(plain[6]) counter=\(frameCounter)")
            completePending(plain)
        } else {
            onLog?("[DBG] 非目标帧 len=\(plain.count) src=\(plain[3]) cmd=\(plain[5]) status=\(plain[6])，继续等待")
            request.interim?(plain)
        }
    }

    private func fail(_ message: String) {
        onLog?("[ERR] \(message)")
        failPending(NinebotError.transport(message))
        if let peripheral = peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        resetLink()
        onDisconnected?(message)
    }

    private func sleep(milliseconds: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }
}

// MARK: - CoreBluetooth

extension VehicleSession {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onBluetoothState?(central.state)
        switch central.state {
        case .poweredOn:
            beginScanIfPossible()
        case .unauthorized:
            onLog?("[ERR] 蓝牙权限被拒绝，请在系统设置中允许本 App 使用蓝牙")
        case .poweredOff:
            onLog?("[ERR] 手机蓝牙未开启")
        default:
            break
        }
        if central.state == .poweredOff || central.state == .unauthorized, connectRequest != nil {
            finishConnectFailure(NinebotError.transport("请先打开手机蓝牙"),
                                 disconnectedReason: "蓝牙已关闭，连接中断")
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = (localName?.isEmpty == false ? localName! : (peripheral.name ?? ""))
        let device = DiscoveredDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        devices[peripheral.identifier] = device
        scheduleDeviceFlush()
        if let request = connectRequest, request.rediscovering,
           ConnectRecoveryPolicy.matchesRediscovery(targetID: request.device.id,
                                                    targetName: request.device.name,
                                                    discoveredID: peripheral.identifier,
                                                    discoveredName: name) {
            rediscoveryWork?.cancel()
            rediscoveryWork = nil
            var matched = request
            matched.rediscovering = false
            connectRequest = matched
            stopInternalScanIfNeeded()
            onLog?("重新发现车辆 \(name)，重试建连")
            attemptConnect(peripheral, discoveredName: name)
        }
    }

    /// 扫描时同一个设备每秒会有大量广播；每次广播都推一次 @Published 列表会把主线程刷爆，表现就是刚连上/扫描时界面卡住。
    private func scheduleDeviceFlush() {
        guard deviceFlushWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.deviceFlushWork = nil
            let sorted = self.devices.values.sorted { $0.rssi > $1.rssi }
            self.onDevices?(sorted)
        }
        deviceFlushWork = work
        queue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else {
            onLog?("[WARN] 忽略非当前目标外设的 didConnect 回调")
            return
        }
        handleGattConnected(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else {
            onLog?("[WARN] 忽略非当前目标外设的 didFailToConnect 回调")
            return
        }
        let message = error.map { FriendlyError.message(for: $0, context: "蓝牙连接") } ?? "蓝牙连接失败：原因不明，请靠近车辆重试"
        if connectRequest != nil {
            handleConnectFailure(.connectFailed,
                                 error: NinebotError.transport(message),
                                 disconnectedReason: message)
        } else {
            fail(message)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else {
            onLog?("[WARN] 忽略非当前目标外设的断开回调")
            return
        }
        if ignoreDisconnectFor == ObjectIdentifier(peripheral) {
            ignoreDisconnectFor = nil
            onLog?("[BLE] 已取消挂起的旧连接尝试，继续本次建连")
            return
        }
        let message = error.map { FriendlyError.message(for: $0, context: "蓝牙连接") } ?? "正常断开"
        connectWatchdog?.cancel()
        connectWatchdog = nil
        if let request = connectRequest, !request.rediscovering {
            handleConnectFailure(.connectFailed,
                                 error: NinebotError.transport("连接中断: \(message)"),
                                 disconnectedReason: "连接中断: \(message)")
            return
        }
        onLog?("[BLE] 连接断开: \(message)")
        isAuthenticated = false
        identity = nil
        failPending(NinebotError.transport("车辆蓝牙已断开 (\(message))"))
        resetLink()
        peripheral.delegate = nil
        onDisconnected?("车辆蓝牙已断开 (\(message))")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        if let error = error {
            fail(FriendlyError.message(for: error, context: "发现车辆蓝牙服务") + " 请靠近车辆、确认车辆开机后重试。")
            return
        }
        disarmDiscoveryWatchdog()
        guard let services = peripheral.services else {
            fail("没找到车辆的蓝牙服务：可能选错了设备，或车辆未开机。请靠近车辆重新扫描连接")
            return
        }
        var target: CBService?
        var txUUID = VehicleSession.txNordic
        var rxUUID = VehicleSession.rxNordic
        if let nordic = services.first(where: { $0.uuid == VehicleSession.serviceNordic }) {
            target = nordic
        } else if let ninebot = services.first(where: { $0.uuid == VehicleSession.serviceNinebot }) {
            target = ninebot
            txUUID = VehicleSession.txNinebot
            rxUUID = VehicleSession.rxNinebot
        }
        guard let service = target else {
            fail("没找到九号车辆的蓝牙服务：可能选错了蓝牙设备，请重新扫描选择你的车辆")
            return
        }
        tx = service.characteristics?.first { $0.uuid == txUUID }
        rx = service.characteristics?.first { $0.uuid == rxUUID }
        if tx == nil || rx == nil {
            peripheral.discoverCharacteristics([txUUID, rxUUID], for: service)
            armDiscoveryWatchdog(stage: "发现特征") { [weak peripheral] in
                peripheral?.discoverCharacteristics([txUUID, rxUUID], for: service)
            }
            return
        }
        enableNotifications(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if let error = error {
            fail(FriendlyError.message(for: error, context: "发现车辆蓝牙特征") + " 请靠近车辆、确认车辆开机后重试。")
            return
        }
        disarmDiscoveryWatchdog()
        var txUUID = VehicleSession.txNordic
        var rxUUID = VehicleSession.rxNordic
        if service.uuid == VehicleSession.serviceNinebot {
            txUUID = VehicleSession.txNinebot
            rxUUID = VehicleSession.rxNinebot
        }
        tx = service.characteristics?.first { $0.uuid == txUUID }
        rx = service.characteristics?.first { $0.uuid == rxUUID }
        guard tx != nil, rx != nil else {
            fail("车辆蓝牙通道不完整：可能选错了设备。请重新扫描并连接你的车辆")
            return
        }
        enableNotifications(peripheral)
    }

    /// CoreBluetooth 的服务/特征发现偶尔不回调（旧版因此报「发现服务 超时」）。
    private func armDiscoveryWatchdog(stage: String, retry: @escaping () -> Void) {
        discoveryWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.discoveryAttempts < 3 else {
                self.fail("\(stage)超时（已重试 3 次），请靠近仪表后重试")
                return
            }
            self.discoveryAttempts += 1
            self.onLog?("[WARN] \(stage)超时，重试 \(self.discoveryAttempts)/3")
            // 先重挂看门狗再重试：重试同样可能不回调，否则 8 秒后无人再兜底，连接流程永久挂起。
            self.armDiscoveryWatchdog(stage: stage, retry: retry)
            retry()
        }
        discoveryWatchdog = work
        queue.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func disarmDiscoveryWatchdog() {
        discoveryWatchdog?.cancel()
        discoveryWatchdog = nil
        discoveryAttempts = 0
    }

    private func enableNotifications(_ peripheral: CBPeripheral) {
        guard let rx = rx else {
            fail("车辆通知特征不可用")
            return
        }
        onLog?("匹配 Ninebot GATT 服务，正在启用通知...")
        peripheral.setNotifyValue(true, for: rx)
        armDiscoveryWatchdog(stage: "启用通知") { [weak peripheral] in
            peripheral?.setNotifyValue(true, for: rx)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if let error = error {
            fail(FriendlyError.message(for: error, context: "启用车辆蓝牙通知") + " 请靠近车辆后重试。")
            return
        }
        guard characteristic.isNotifying else { return }
        disarmDiscoveryWatchdog()
        startHandshake()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if let error = error {
            onLog?("[WARN] 通知读取失败: \(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value else { return }
        queue.async { self.handleNotification([UInt8](data)) }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === self.peripheral, let pending = rssiContinuation else { return }
        rssiContinuation = nil
        rssiTimeoutWork?.cancel()
        rssiTimeoutWork = nil
        rssiGeneration += 1
        pending.resume(returning: error == nil ? RSSI.intValue : nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        let completion = writeCompletion
        writeCompletion = nil
        completion?(error)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, writeAwaitingReady else { return }
        writeAwaitingReady = false
        pumpWrites()
    }
}

extension MthClient.Op {
    var description: String {
        switch self {
        case .hello: return "HELLO"
        case .list: return "LIST"
        case .begin: return "BEGIN"
        case .data: return "DATA"
        case .commit: return "COMMIT"
        case .abort: return "ABORT"
        case .select: return "SELECT"
        case .delete: return "DELETE"
        case .fsStat: return "FS_STAT"
        case .fsList: return "FS_LIST"
        case .fsDelete: return "FS_DELETE"
        case .rangeGet: return "RANGE_GET"
        case .rangeSet: return "RANGE_SET"
        }
    }
}

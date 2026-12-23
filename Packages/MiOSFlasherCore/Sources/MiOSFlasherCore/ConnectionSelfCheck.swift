import Foundation

/// 连接自查向导的纯判定逻辑（build59）。
///
/// App 层负责采集系统状态（蓝牙 / 定位 / Wi-Fi 地址 / 16869 探测结果等），
/// 这里只把快照翻译成「通过 / 警告 / 未通过 + 人话原因 + 一键修复动作」，
/// 不触碰任何系统 API，便于单测覆盖全部分支。
///
/// 判定口径：
/// - 会直接挡住连接/刷机/传主题的硬问题（蓝牙关、权限被拒、热点没连上、
///   16869 不通）记「未通过」；
/// - 不挡当前连接、但会影响后续体验的（定位只给前台、本地网络无法直接
///   查询、还没记住车辆/没有配对密钥）记「警告」，不吓唬用户；
/// - 尚未检测 / 前置条件还没具备（还没读到车机 IP）也记「警告」并说明
///   先做哪一步，而不是误报未通过。
public enum ConnectionSelfCheck {

    // MARK: - 输入快照

    public enum BluetoothState: Equatable, Sendable {
        case poweredOn
        case poweredOff
        case unauthorized
        case unsupported
        case resetting
        case unknown
    }

    public enum Authorization: Equatable, Sendable {
        case notDetermined
        case denied
        case restricted
        case authorized
    }

    public enum LocationAuthorization: Equatable, Sendable {
        case notDetermined
        case denied
        case restricted
        case whenInUse
        case always
    }

    /// 车机热点加入状态（由本机 Wi-Fi 地址与车机 IP 的网段关系推断；
    /// iOS 不向普通 App 暴露当前 SSID 的可靠读法时以网段为准）。
    public enum HotspotJoinState: Equatable, Sendable {
        /// 还没读到车机 IP，无法判断。
        case noTarget
        /// 本机 Wi-Fi 地址与车机 IP 同 /24 网段。
        case joinedSameSubnet(wifiAddress: String, target: String)
        /// 连着 Wi-Fi，但不在车机网段（多半连的是家里/其他热点）。
        case wifiOtherSubnet(wifiAddress: String, target: String)
        /// 本机没有 Wi-Fi 地址（未连任何 Wi-Fi 或 DHCP 未完成）。
        case noWifiAddress(target: String)
    }

    /// 车机主题服务端口 16869 的实测结果。
    public enum ThemePortState: Equatable, Sendable {
        case noTarget
        /// 正在探测中（界面先展示其余项，探测回来再刷新本项）。
        case probing(target: String)
        /// 有其他操作进行中，本次跳过探测，避免抢占互斥锁。
        case skippedBusy(reason: String)
        case reachable(target: String, transport: String)
        case unreachable(target: String, detail: String)
    }

    public struct Snapshot: Equatable, Sendable {
        public var bluetoothState: BluetoothState
        public var bluetoothAuthorization: Authorization
        public var locationServicesEnabled: Bool
        public var locationAuthorization: LocationAuthorization
        public var hotspot: HotspotJoinState
        public var themePort: ThemePortState
        /// 是否已记住「我的车」SN。
        public var hasRememberedVehicle: Bool
        /// 本机钥匙串中的配对密钥数量。
        public var savedKeyCount: Int
        /// 当前是否已与车辆完成蓝牙认证（有密钥且已登录的最强证据）。
        public var authenticated: Bool

        public init(bluetoothState: BluetoothState,
                    bluetoothAuthorization: Authorization,
                    locationServicesEnabled: Bool,
                    locationAuthorization: LocationAuthorization,
                    hotspot: HotspotJoinState,
                    themePort: ThemePortState,
                    hasRememberedVehicle: Bool,
                    savedKeyCount: Int,
                    authenticated: Bool) {
            self.bluetoothState = bluetoothState
            self.bluetoothAuthorization = bluetoothAuthorization
            self.locationServicesEnabled = locationServicesEnabled
            self.locationAuthorization = locationAuthorization
            self.hotspot = hotspot
            self.themePort = themePort
            self.hasRememberedVehicle = hasRememberedVehicle
            self.savedKeyCount = savedKeyCount
            self.authenticated = authenticated
        }
    }

    // MARK: - 输出

    public enum Status: Equatable, Sendable {
        case pass
        case warning
        case fail

        public var label: String {
            switch self {
            case .pass: return "通过"
            case .warning: return "警告"
            case .fail: return "未通过"
            }
        }
    }

    public enum Kind: String, CaseIterable, Equatable, Sendable {
        case bluetooth
        case location
        case localNetwork
        case hotspotJoin
        case themePort
        case rememberedVehicle

        public var title: String {
            switch self {
            case .bluetooth: return "蓝牙状态与权限"
            case .location: return "定位权限"
            case .localNetwork: return "本地网络权限"
            case .hotspotJoin: return "车机热点加入状态"
            case .themePort: return "车机热点可达性（16869）"
            case .rememberedVehicle: return "已记住车辆与配对密钥"
            }
        }
    }

    /// 一键修复动作；App 层映射到现有方法（跳系统设置 / 重新扫描 /
    /// 加入热点 / 读取 Wi-Fi 参数 / 重新自查 / 请求定位 / 临时配对）。
    public enum FixAction: Equatable, Sendable {
        case none
        case openAppSettings
        case openWifiSettings
        case scanVehicles
        case readWifiInfo
        case joinHotspot
        case recheck
        case requestLocation
        case pairVehicle

        public var title: String {
            switch self {
            case .none: return ""
            case .openAppSettings: return "打开系统设置"
            case .openWifiSettings: return "打开 Wi-Fi 设置"
            case .scanVehicles: return "重新扫描车辆"
            case .readWifiInfo: return "读取车机 Wi-Fi 参数"
            case .joinHotspot: return "加入车机热点"
            case .recheck: return "重新检测"
            case .requestLocation: return "请求定位权限"
            case .pairVehicle: return "临时配对"
            }
        }
    }

    public struct Item: Equatable, Sendable, Identifiable {
        public let kind: Kind
        public let status: Status
        /// 人话原因 / 当前状态说明。
        public let detail: String
        public let fixAction: FixAction

        public var id: String { kind.rawValue }
        public var title: String { kind.title }
        public var fixTitle: String { fixAction.title }

        public init(kind: Kind, status: Status, detail: String, fixAction: FixAction) {
            self.kind = kind
            self.status = status
            self.detail = detail
            self.fixAction = fixAction
        }
    }

    public struct Summary: Equatable, Sendable {
        public let passCount: Int
        public let warningCount: Int
        public let failCount: Int

        public var headline: String {
            if failCount > 0 {
                return "\(failCount) 项未通过，先按每项的修复按钮处理再连接/刷机。"
            }
            if warningCount > 0 {
                return "没有硬性问题，\(warningCount) 项警告不挡当前连接，按需处理即可。"
            }
            return "全部通过，可以连接车辆、加入热点并刷机/传主题。"
        }
    }

    public static func summary(of items: [Item]) -> Summary {
        Summary(passCount: items.filter { $0.status == .pass }.count,
                warningCount: items.filter { $0.status == .warning }.count,
                failCount: items.filter { $0.status == .fail }.count)
    }

    // MARK: - 判定

    public static func evaluate(_ snapshot: Snapshot) -> [Item] {
        [
            bluetoothItem(snapshot),
            locationItem(snapshot),
            localNetworkItem(snapshot),
            hotspotItem(snapshot),
            themePortItem(snapshot),
            rememberedVehicleItem(snapshot),
        ]
    }

    private static func bluetoothItem(_ s: Snapshot) -> Item {
        // 权限被拒优先于开关状态：开关开着也扫不到车。
        switch s.bluetoothAuthorization {
        case .denied:
            return Item(kind: .bluetooth, status: .fail,
                        detail: "蓝牙权限已被拒绝，App 无法扫描和连接车辆。请在系统设置里允许本 App 使用蓝牙。",
                        fixAction: .openAppSettings)
        case .restricted:
            return Item(kind: .bluetooth, status: .fail,
                        detail: "蓝牙权限受系统限制（如屏幕使用时间/管理策略），App 无法扫描车辆。",
                        fixAction: .openAppSettings)
        case .notDetermined:
            return Item(kind: .bluetooth, status: .warning,
                        detail: "尚未请求蓝牙权限，点「重新扫描车辆」时系统会弹窗，请选择允许。",
                        fixAction: .scanVehicles)
        case .authorized:
            break
        }
        switch s.bluetoothState {
        case .poweredOn:
            return Item(kind: .bluetooth, status: .pass,
                        detail: "蓝牙已开启且权限正常，可以扫描车辆。",
                        fixAction: .scanVehicles)
        case .poweredOff:
            return Item(kind: .bluetooth, status: .fail,
                        detail: "蓝牙未开启，无法扫描和连接车辆。请打开蓝牙后再重新检测。",
                        fixAction: .openAppSettings)
        case .unauthorized:
            return Item(kind: .bluetooth, status: .fail,
                        detail: "蓝牙未授权，App 无法扫描车辆。请在系统设置里允许本 App 使用蓝牙。",
                        fixAction: .openAppSettings)
        case .unsupported:
            return Item(kind: .bluetooth, status: .fail,
                        detail: "这台设备不支持蓝牙低功耗（BLE），无法连接车辆。",
                        fixAction: .none)
        case .resetting:
            return Item(kind: .bluetooth, status: .warning,
                        detail: "蓝牙正在重置，稍等几秒后重新检测。",
                        fixAction: .recheck)
        case .unknown:
            return Item(kind: .bluetooth, status: .warning,
                        detail: "蓝牙状态尚未确定，稍等几秒后重新检测；若一直如此请重启蓝牙。",
                        fixAction: .recheck)
        }
    }

    private static func locationItem(_ s: Snapshot) -> Item {
        // 定位不挡蓝牙连接与热点加入本身；它影响读取当前 Wi-Fi 名称、
        // 以及路测的后台 GPS 记录，所以一律警告不记未通过。
        if !s.locationServicesEnabled {
            return Item(kind: .location, status: .warning,
                        detail: "系统定位服务已关闭。不影响蓝牙连接和加入热点，但读不到当前 Wi-Fi 名称，路测也无法记录 GPS 轨迹。",
                        fixAction: .openAppSettings)
        }
        switch s.locationAuthorization {
        case .always:
            return Item(kind: .location, status: .pass,
                        detail: "已允许始终定位，热点识别与后台 GPS 记录都可用（后台记录较耗电）。",
                        fixAction: .none)
        case .whenInUse:
            return Item(kind: .location, status: .warning,
                        detail: "已允许使用期间定位，连接与热点识别够用；路测后台 GPS 记录需要改成「始终」。",
                        fixAction: .openAppSettings)
        case .notDetermined:
            return Item(kind: .location, status: .warning,
                        detail: "尚未请求定位权限。不影响蓝牙连接，但热点识别和路测 GPS 需要它。",
                        fixAction: .requestLocation)
        case .denied:
            return Item(kind: .location, status: .warning,
                        detail: "定位权限已被拒绝。不影响蓝牙连接和加入热点，但读不到当前 Wi-Fi 名称，路测无法记录 GPS。",
                        fixAction: .openAppSettings)
        case .restricted:
            return Item(kind: .location, status: .warning,
                        detail: "定位权限受系统限制。不影响蓝牙连接，但热点识别和路测 GPS 不可用。",
                        fixAction: .openAppSettings)
        }
    }

    private static func localNetworkItem(_ s: Snapshot) -> Item {
        // iOS 没有公开 API 直接查询「本地网络」权限开关，只能由 16869
        // 实测结果反推；无法反推时如实说未验证，不假装通过。
        switch s.themePort {
        case .reachable:
            return Item(kind: .localNetwork, status: .pass,
                        detail: "已实测连通车机 16869，本地网络权限正常（由连通结果反推，iOS 不提供直接查询）。",
                        fixAction: .none)
        case .unreachable:
            if case .joinedSameSubnet = s.hotspot {
                return Item(kind: .localNetwork, status: .warning,
                            detail: "手机已在车机网段但 16869 不通：可能是「本地网络」权限被关，也可能是车机服务未就绪。请在系统设置里确认本 App 的本地网络开关已打开。",
                            fixAction: .openAppSettings)
            }
            return Item(kind: .localNetwork, status: .warning,
                        detail: "16869 暂未连通，本地网络权限还无法验证。先加入车机热点再重新检测；若曾拒绝过本地网络弹窗，请到系统设置里打开。",
                        fixAction: .openAppSettings)
        case .probing:
            return Item(kind: .localNetwork, status: .warning,
                        detail: "正在用 16869 连通结果反推本地网络权限…",
                        fixAction: .none)
        case .skippedBusy(let reason):
            return Item(kind: .localNetwork, status: .warning,
                        detail: "本次未实测 16869（\(reason)），本地网络权限未验证。首次连接车机热点时系统会弹窗，请选择允许。",
                        fixAction: .recheck)
        case .noTarget:
            return Item(kind: .localNetwork, status: .warning,
                        detail: "还没有车机 IP，本地网络权限未验证。首次连接车机热点时系统会弹窗，请选择允许；若曾拒绝，需到系统设置里打开。",
                        fixAction: .openAppSettings)
        }
    }

    private static func hotspotItem(_ s: Snapshot) -> Item {
        switch s.hotspot {
        case .noTarget:
            return Item(kind: .hotspotJoin, status: .warning,
                        detail: "还没读到车机 Wi-Fi 参数（IP 为空），先蓝牙连接并认证，再读取参数。",
                        fixAction: .readWifiInfo)
        case .joinedSameSubnet(let wifiAddress, let target):
            return Item(kind: .hotspotJoin, status: .pass,
                        detail: "手机 Wi-Fi 地址 \(wifiAddress) 与车机 \(target) 同网段，已加入车机热点。",
                        fixAction: .none)
        case .wifiOtherSubnet(let wifiAddress, let target):
            return Item(kind: .hotspotJoin, status: .fail,
                        detail: "手机 Wi-Fi 地址 \(wifiAddress) 不在车机 \(target) 网段，多半连的是其他 Wi-Fi。请加入车机热点。",
                        fixAction: .joinHotspot)
        case .noWifiAddress(let target):
            return Item(kind: .hotspotJoin, status: .fail,
                        detail: "手机还没有 Wi-Fi 地址，未加入车机热点（目标 \(target)）。请点加入热点，或到系统 Wi-Fi 设置手动连接。",
                        fixAction: .joinHotspot)
        }
    }

    private static func themePortItem(_ s: Snapshot) -> Item {
        switch s.themePort {
        case .noTarget:
            return Item(kind: .themePort, status: .warning,
                        detail: "还没有车机 IP，无法检测 16869。先蓝牙连接、读取 Wi-Fi 参数并加入热点。",
                        fixAction: .readWifiInfo)
        case .probing(let target):
            return Item(kind: .themePort, status: .warning,
                        detail: "正在检测 \(target):16869（UDP 优先、TCP 兜底）…",
                        fixAction: .none)
        case .skippedBusy(let reason):
            return Item(kind: .themePort, status: .warning,
                        detail: "本次未检测 16869：\(reason)。等当前操作结束后再重新检测。",
                        fixAction: .recheck)
        case .reachable(let target, let transport):
            return Item(kind: .themePort, status: .pass,
                        detail: "\(target):16869 已连通（\(transport)），可以刷机/传主题。",
                        fixAction: .none)
        case .unreachable(let target, let detail):
            let joined: Bool
            if case .joinedSameSubnet = s.hotspot { joined = true } else { joined = false }
            return Item(kind: .themePort, status: .fail,
                        detail: joined
                            ? "\(target):16869 无响应（\(detail)）。已在车机网段仍不通：确认仪表已上电、本地网络权限已开，刚刷完固件请重新读取 Wi-Fi 参数。"
                            : "\(target):16869 无响应（\(detail)）。多半是还没加入车机热点，先加入热点再重新检测。",
                        fixAction: joined ? .recheck : .joinHotspot)
        }
    }

    private static func rememberedVehicleItem(_ s: Snapshot) -> Item {
        if s.authenticated && s.savedKeyCount > 0 {
            return Item(kind: .rememberedVehicle, status: .pass,
                        detail: "已与车辆完成认证，本机保存了 \(s.savedKeyCount) 把配对密钥，下次连接可自动登录。",
                        fixAction: .none)
        }
        if s.hasRememberedVehicle && s.savedKeyCount > 0 {
            return Item(kind: .rememberedVehicle, status: .pass,
                        detail: "已记住「我的车」，本机保存了 \(s.savedKeyCount) 把配对密钥，扫描到时可自动连接/登录。",
                        fixAction: .scanVehicles)
        }
        if s.hasRememberedVehicle {
            return Item(kind: .rememberedVehicle, status: .warning,
                        detail: "已记住「我的车」，但本机没有配对密钥，连接后需要临时配对（按车把键确认）。",
                        fixAction: .pairVehicle)
        }
        if s.savedKeyCount > 0 {
            return Item(kind: .rememberedVehicle, status: .warning,
                        detail: "本机保存了 \(s.savedKeyCount) 把配对密钥，但还没记住车辆；连接并识别一次后会自动记住。",
                        fixAction: .scanVehicles)
        }
        return Item(kind: .rememberedVehicle, status: .warning,
                    detail: "还没记住车辆、本机也没有配对密钥。首次使用属正常：扫描连接并临时配对后会自动记住。",
                    fixAction: .scanVehicles)
    }

    // MARK: - 网段推断（供 App 层组装快照）

    /// 两个 IPv4 是否同 /24 网段；任一不是合法 IPv4 时返回 false。
    public static func sameSubnet24(_ a: String, _ b: String) -> Bool {
        func octets(_ text: String) -> [Int]? {
            let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".")
            guard parts.count == 4 else { return nil }
            var values: [Int] = []
            for part in parts {
                guard let value = Int(part), (0...255).contains(value),
                      String(value) == String(part) || part == "0" else { return nil }
                values.append(value)
            }
            return values
        }
        guard let left = octets(a), let right = octets(b) else { return false }
        return Array(left[0...2]) == Array(right[0...2])
    }

    /// 由本机 Wi-Fi 地址与车机 IP 组装热点加入状态。
    public static func hotspotJoinState(wifiAddress: String?, targetIP: String) -> HotspotJoinState {
        let target = targetIP.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return .noTarget }
        guard let wifiAddress, !wifiAddress.isEmpty else {
            return .noWifiAddress(target: target)
        }
        if sameSubnet24(wifiAddress, target) {
            return .joinedSameSubnet(wifiAddress: wifiAddress, target: target)
        }
        return .wifiOtherSubnet(wifiAddress: wifiAddress, target: target)
    }
}

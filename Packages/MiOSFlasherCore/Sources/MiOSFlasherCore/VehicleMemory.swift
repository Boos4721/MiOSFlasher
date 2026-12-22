import Foundation

/// 持久化「我的车」：只保存车架号（SN），不保存任何密钥或敏感数据。
/// 自动连接开关默认开启（build3 起：扫描到我的车自动连接→自动认证→自动读 Wi-Fi→自动连热点）；
/// 用户显式关闭后保持关闭。
public struct VehicleMemoryStore {
    public static let serialKey = "mios.rememberedVehicleSerial"
    public static let autoConnectKey = "mios.autoConnectRememberedVehicle"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var rememberedSerial: String? {
        get { VehicleMemory.normalizeSerial(defaults.string(forKey: Self.serialKey)) }
        nonmutating set {
            if let value = VehicleMemory.normalizeSerial(newValue) {
                defaults.set(value, forKey: Self.serialKey)
            } else {
                defaults.removeObject(forKey: Self.serialKey)
            }
        }
    }

    public var autoConnectEnabled: Bool {
        get {
            if defaults.object(forKey: Self.autoConnectKey) == nil { return true }
            return defaults.bool(forKey: Self.autoConnectKey)
        }
        nonmutating set { defaults.set(newValue, forKey: Self.autoConnectKey) }
    }
}

public enum VehicleMemory {
    /// 归一化并校验 14 位 `[A-Z0-9]` 车架号；非法输入返回 nil。
    public static func normalizeSerial(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard VehicleModelCatalog.isSerial(normalized) else { return nil }
        return normalized
    }

    /// 广播名与记住的 SN 归一化后完全相等才算匹配。
    public static func matches(advertisedName: String?, rememberedSerial: String?) -> Bool {
        guard let remembered = normalizeSerial(rememberedSerial),
              let name = normalizeSerial(advertisedName) else { return false }
        return name == remembered
    }

    /// 把匹配「我的车」的设备（广播名 == 已记住 SN）置顶，其余保持原相对顺序。
    public static func pinOrder<T>(_ items: [T],
                                   advertisedName: (T) -> String?,
                                   rememberedSerial: String?) -> [T] {
        guard let remembered = normalizeSerial(rememberedSerial) else { return items }
        var pinned: [T] = []
        var rest: [T] = []
        for item in items {
            if let name = normalizeSerial(advertisedName(item)), name == remembered {
                pinned.append(item)
            } else {
                rest.append(item)
            }
        }
        return pinned + rest
    }

    /// 自动连接门控：自动连接开启 + 空闲（操作互斥锁空闲）+ 本轮尚未尝试过 +
    /// 已记住的车出现在扫描结果中。返回应当自动连接的 SN；不满足则 nil。
    public static func shouldAutoConnect(autoConnectEnabled: Bool,
                                         rememberedSerial: String?,
                                         advertisedNames: [String],
                                         isIdle: Bool,
                                         alreadyAttempted: Bool) -> String? {
        guard autoConnectEnabled, isIdle, !alreadyAttempted else { return nil }
        guard let remembered = normalizeSerial(rememberedSerial) else { return nil }
        for name in advertisedNames where normalizeSerial(name) == remembered {
            return remembered
        }
        return nil
    }
}

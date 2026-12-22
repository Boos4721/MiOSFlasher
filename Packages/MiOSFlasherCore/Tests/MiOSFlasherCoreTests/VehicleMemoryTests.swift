import XCTest
@testable import MiOSFlasherCore

final class VehicleMemoryTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "MiOSFlasherCoreTests.VehicleMemory.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testNormalizeAndMatching() {
        XCTAssertEqual(VehicleMemory.normalizeSerial("  23dg0000000001 "), "23DG0000000001")
        XCTAssertNil(VehicleMemory.normalizeSerial("23DG000000001"))
        XCTAssertNil(VehicleMemory.normalizeSerial("not a serial"))
        XCTAssertTrue(VehicleMemory.matches(advertisedName: "23dg0000000001", rememberedSerial: "23DG0000000001"))
        XCTAssertFalse(VehicleMemory.matches(advertisedName: "23DG0000000002", rememberedSerial: "23DG0000000001"))
        XCTAssertFalse(VehicleMemory.matches(advertisedName: "NB123", rememberedSerial: "23DG0000000001"))
        XCTAssertFalse(VehicleMemory.matches(advertisedName: "23DG0000000001", rememberedSerial: nil))
    }

    func testPinOrderMovesRememberedVehicleToFrontStable() {
        let items = ["NB111", "23DG0000000002", "23DG0000000001", "Ninja"]
        let pinned = VehicleMemory.pinOrder(items, advertisedName: { $0 }, rememberedSerial: "23dg0000000001")
        XCTAssertEqual(pinned, ["23DG0000000001", "NB111", "23DG0000000002", "Ninja"])
        XCTAssertEqual(VehicleMemory.pinOrder(items, advertisedName: { $0 }, rememberedSerial: nil), items)
        XCTAssertEqual(VehicleMemory.pinOrder(items, advertisedName: { $0 }, rememberedSerial: "1RDF0000000009"), items)
    }

    func testAutoConnectRequiresEnabledIdleAndMatch() {
        let names = ["NB111", "23DG0000000001"]
        XCTAssertEqual(VehicleMemory.shouldAutoConnect(autoConnectEnabled: true,
                                                       rememberedSerial: "23DG0000000001",
                                                       advertisedNames: names,
                                                       isIdle: true,
                                                       alreadyAttempted: false),
                       "23DG0000000001")
        XCTAssertNil(VehicleMemory.shouldAutoConnect(autoConnectEnabled: false,
                                                     rememberedSerial: "23DG0000000001",
                                                     advertisedNames: names,
                                                     isIdle: true,
                                                     alreadyAttempted: false))
        XCTAssertNil(VehicleMemory.shouldAutoConnect(autoConnectEnabled: true,
                                                     rememberedSerial: "23DG0000000001",
                                                     advertisedNames: names,
                                                     isIdle: false,
                                                     alreadyAttempted: false))
        XCTAssertNil(VehicleMemory.shouldAutoConnect(autoConnectEnabled: true,
                                                     rememberedSerial: "23DG0000000001",
                                                     advertisedNames: names,
                                                     isIdle: true,
                                                     alreadyAttempted: true))
        XCTAssertNil(VehicleMemory.shouldAutoConnect(autoConnectEnabled: true,
                                                     rememberedSerial: "1RDF0000000009",
                                                     advertisedNames: names,
                                                     isIdle: true,
                                                     alreadyAttempted: false))
        XCTAssertNil(VehicleMemory.shouldAutoConnect(autoConnectEnabled: true,
                                                     rememberedSerial: nil,
                                                     advertisedNames: names,
                                                     isIdle: true,
                                                     alreadyAttempted: false))
    }

    func testPersistenceRoundTripAndDefaultsOn() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VehicleMemoryStore(defaults: defaults)
        XCTAssertNil(store.rememberedSerial)
        XCTAssertTrue(store.autoConnectEnabled, "build3 起自动连接默认开启")

        store.rememberedSerial = "23dg0000000001"
        store.autoConnectEnabled = true
        XCTAssertEqual(store.rememberedSerial, "23DG0000000001")
        XCTAssertTrue(store.autoConnectEnabled)
        // 重新读取另一个 store 实例验证真的落盘
        let reloaded = VehicleMemoryStore(defaults: defaults)
        XCTAssertEqual(reloaded.rememberedSerial, "23DG0000000001")
        XCTAssertTrue(reloaded.autoConnectEnabled)

        store.rememberedSerial = "not-valid"
        XCTAssertNil(store.rememberedSerial, "非法 SN 应清除而不是写入")
        store.autoConnectEnabled = false
        XCTAssertFalse(VehicleMemoryStore(defaults: defaults).autoConnectEnabled)
    }

    func testStorePersistsOnlySerialNoKeys() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VehicleMemoryStore(defaults: defaults)
        store.rememberedSerial = "23DG0000000001"
        let allKeys = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("mios.") }
        XCTAssertEqual(Set(allKeys), [VehicleMemoryStore.serialKey])
    }
}

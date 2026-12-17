import XCTest
import Foundation
@testable import MiOSFlasherCore

final class PackageValidationTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> [UInt8] {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let url = base.appendingPathComponent("\(name).\(ext)")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("第三方固件/主题夹具未随仓库分发：\(name).\(ext)")
        }
        return [UInt8](try Data(contentsOf: url))
    }

    func testInflateAndFirmwareValidation() throws {
        let firmware = try fixture("mios-tft", "bin")
        XCTAssertEqual(firmware.count, 4_156_756)
        let info = try FirmwareValidator.validate(firmware)
        XCTAssertEqual(info.partitions.count, 4)
        XCTAssertEqual(info.versionLabel, "2.5.15")
        XCTAssertEqual(Hex.encode(info.md5), "8f8ae9a730871f62b636634134548af5")
        let apPart = info.partitions.first { $0.name == "nuttx_ap.bin" }
        XCTAssertEqual(apPart?.size, 2_424_700)
        let xipPart = info.partitions.first { $0.name == "nuttx_a7_psram_xip.bin" }
        XCTAssertEqual(xipPart?.size, 4_698_116)
    }

    func testFirmwareRejectsBadVersionHeader() throws {
        var firmware = try fixture("mios-tft", "bin")
        firmware[23] = 0x0E // fwVer 0x0002050E
        XCTAssertThrowsError(try FirmwareValidator.validate(firmware))
    }

    func testFirmwareRejectsCorruptedPartition() throws {
        var firmware = try fixture("mios-tft", "bin")
        firmware[firmware.count / 2] ^= 0xFF
        XCTAssertThrowsError(try FirmwareValidator.validate(firmware))
    }

    func testThemePackageValidation() throws {
        let theme = try fixture("eva_system01", "ntm")
        let package = try NtmPackage.validate(theme)
        XCTAssertEqual(package.slug, "eva_system01")
        XCTAssertEqual(package.title, "EVA 战术蜂窝")
        XCTAssertEqual(package.totalBytes, 348_004)
        XCTAssertEqual(package.fullCrc32, 0xF221_43B3)
        XCTAssertEqual(package.slugBytes20.prefix(12), Array("eva_system01".utf8).prefix(12)[...])
        XCTAssertEqual(package.slugBytes20.count, 20)
    }

    func testThemeRejectsTruncatedPayload() throws {
        var theme = try fixture("eva_system01", "ntm")
        theme.removeLast(16)
        XCTAssertThrowsError(try NtmPackage.validate(theme))
    }
}

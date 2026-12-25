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
        XCTAssertEqual(firmware.count, 4_156_779)
        let info = try FirmwareValidator.validate(firmware)
        XCTAssertEqual(info.partitions.count, 4)
        XCTAssertEqual(info.versionLabel, "2.5.15")
        XCTAssertEqual(Hex.encode(info.md5), "9afe587cae7d1c51685987c82621ae9b")
        let apPart = info.partitions.first { $0.name == "nuttx_ap.bin" }
        XCTAssertEqual(apPart?.size, 2_425_600)
        let xipPart = info.partitions.first { $0.name == "nuttx_a7_psram_xip.bin" }
        XCTAssertEqual(xipPart?.size, 4_698_116)
    }

    func testFirmwareAllowsNonstandardVersionHeaderWithWarning() throws {
        var firmware = try fixture("mios-tft", "bin")
        firmware[23] = 0x0C // fwVer 0x0002050C（2.5.12）
        let info = try FirmwareValidator.validate(firmware)
        XCTAssertFalse(info.isStandardFirmwareVersion)
        XCTAssertEqual(info.versionLabel, "2.5.12")
        XCTAssertEqual(info.firmwareVersionHex, "0x0002050C")
        let warning = FirmwareValidator.nonstandardWarning(info: info, fileName: "mios-tft_QEMU_ONLY.bin")
        XCTAssertNotNil(warning)
        XCTAssertTrue(warning?.contains("0x0002050C") ?? false)
        XCTAssertTrue(warning?.contains("QEMU") ?? false)
        XCTAssertTrue(warning?.contains("回滚") ?? false)
    }

    func testStandardHeaderHasNoWarningAndFilenameHints() throws {
        let firmware = try fixture("mios-tft", "bin")
        let info = try FirmwareValidator.validate(firmware)
        XCTAssertTrue(info.isStandardFirmwareVersion)
        XCTAssertNil(FirmwareValidator.nonstandardWarning(info: info, fileName: "mios-tft.bin"))
        XCTAssertTrue(FirmwareValidator.filenameRiskHints("mios-tft.bin").isEmpty)
        XCTAssertFalse(FirmwareValidator.filenameRiskHints("fw_TEST.bin").isEmpty)
        XCTAssertFalse(FirmwareValidator.filenameRiskHints("fw_QEMU_ONLY.bin").isEmpty)
    }

    func testForcedPackageInfoSkipsHeaderCheck() throws {
        // build62：任意非 D2X5 bin 强制模式只算整包 MD5，不查包头。
        let raw: [UInt8] = Array("not-a-d2x5-firmware".utf8) + [UInt8](repeating: 0xA5, count: 2048)
        XCTAssertThrowsError(try FirmwareValidator.validate(raw))
        let info = try FirmwareValidator.forcedPackageInfo(raw)
        XCTAssertTrue(info.isForced)
        XCTAssertEqual(info.totalBytes, raw.count)
        XCTAssertEqual(info.md5, MD5Hash.hash(raw))
        XCTAssertTrue(info.partitions.isEmpty)
        XCTAssertFalse(info.isStandardFirmwareVersion)
        XCTAssertThrowsError(try FirmwareValidator.forcedPackageInfo([]))
        XCTAssertEqual(FirmwareValidator.forceFlashWaitSeconds, 10)
        let disclaimer = FirmwareValidator.forceFlashDisclaimer(fileName: "other.bin", size: raw.count)
        XCTAssertTrue(disclaimer.contains("不检查包头"))
        XCTAssertTrue(disclaimer.contains("自行承担"))
        XCTAssertTrue(disclaimer.contains("other.bin"))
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
        XCTAssertEqual(package.title, "EVA 战术")
        XCTAssertEqual(package.totalBytes, 473_620)
        XCTAssertEqual(package.fullCrc32, 0x6ECD_D182)
        XCTAssertEqual(package.slugBytes20.prefix(12), Array("eva_system01".utf8).prefix(12)[...])
        XCTAssertEqual(package.slugBytes20.count, 20)
    }


    func testBMWId8ThemePackageValidation() throws {
        let theme = try fixture("bmw_id8", "ntm")
        let package = try NtmPackage.validate(theme)
        XCTAssertEqual(package.slug, "bmw_id8")
        XCTAssertEqual(package.title, "BMW iDrive 8")
        XCTAssertEqual(package.totalBytes, 961_528)
        XCTAssertEqual(package.fullCrc32, 0x098A_8788)
    }

    func testKTMThemePackageValidation() throws {
        let theme = try fixture("ktm_track_big", "ntm")
        let package = try NtmPackage.validate(theme)
        XCTAssertEqual(package.slug, "ktm_track_big")
        XCTAssertEqual(package.totalBytes, 495_280)
        XCTAssertEqual(package.fullCrc32, 0xDADD_07BA)
    }

    func testXiaomiThemePackageValidation() throws {
        let theme = try fixture("xiaomi_os", "ntm")
        let package = try NtmPackage.validate(theme)
        XCTAssertEqual(package.slug, "xiaomi_os")
        XCTAssertEqual(package.title, "小米 HyperOS")
        XCTAssertEqual(package.totalBytes, 868_600)
        XCTAssertEqual(package.fullCrc32, 0x9AFA_6CAD)
    }

    func testThemeRejectsTruncatedPayload() throws {
        var theme = try fixture("eva_system01", "ntm")
        theme.removeLast(16)
        XCTAssertThrowsError(try NtmPackage.validate(theme))
    }
}

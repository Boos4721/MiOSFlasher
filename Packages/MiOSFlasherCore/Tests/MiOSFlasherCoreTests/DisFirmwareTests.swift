import XCTest
@testable import MiOSFlasherCore

final class DisFirmwareTests: XCTestCase {
    /// Build a structurally valid generic DIS container of any plain size.
    private func makePackage(plainSize: Int, label: String,
                             version: String = "5.70.9048((Release-D2X_VCU)6fa46363d)") -> [UInt8] {
        var plain = [UInt8](repeating: 0, count: plainSize)
        plain.replaceSubrange(0..<4, with: Array("RAW ".utf8))
        let labelBytes = Array(label.utf8.prefix(8))
        plain.replaceSubrange(4..<(4 + labelBytes.count), with: labelBytes)
        func put32(_ offset: Int, _ value: UInt32) {
            for i in 0..<4 { plain[offset + i] = UInt8((value >> UInt32(i * 8)) & 0xFF) }
        }
        put32(0x0C, UInt32(plainSize - 0x400))
        put32(0x18, 0x400)
        plain.replaceSubrange(0x400..<0x408, with: [0x00, 0x00, 0x03, 0x20, 0xE5, 0x04, 0x01, 0x00])
        let versionBytes = Array(version.utf8)
        plain.replaceSubrange(0x800..<(0x800 + versionBytes.count), with: versionBytes)
        put32(0x10, CRC32.checksum(plain, offset: 0x400))
        return NinebotTea.encrypt(plain)
    }

    func testTeaRoundTrip() throws {
        let plain = (0..<5004).map { UInt8($0 % 251) }
        let encrypted = NinebotTea.encrypt(plain)
        XCTAssertEqual(encrypted.count % 8, 0)
        XCTAssertEqual(try NinebotTea.decrypt(encrypted), plain)
    }

    func testValidateAcceptsM3StockSize() throws {
        let info = try DisFirmwareValidator.validate(
            makePackage(plainSize: 437_564, label: "D2X2FCT"))
        XCTAssertEqual(info.size, 437_568)
        XCTAssertEqual(info.label, "D2X2FCT")
        XCTAssertEqual(info.riskLevel, .standard)
        XCTAssertFalse(info.requiresMismatchConfirm)
        XCTAssertEqual(info.packetCount, 3419)
        XCTAssertTrue(info.versionLabel?.contains("Release-D2X_VCU") == true)
    }

    func testValidateAcceptsMz3LineAsCrossModel() throws {
        let info = try DisFirmwareValidator.validate(makePackage(
            plainSize: 418_572, label: "95PROVC1",
            version: "2.37.8412((Release-Mz3)7625d545)"))
        XCTAssertEqual(info.size, 418_576)
        XCTAssertEqual(info.riskLevel, .crossModel)
        XCTAssertTrue(info.requiresMismatchConfirm)
        XCTAssertFalse(info.warnings.isEmpty)
    }

    func testValidateAcceptsExtendedM3Length() throws {
        let info = try DisFirmwareValidator.validate(
            makePackage(plainSize: 437_964, label: "D2X2FCT"))
        XCTAssertEqual(info.size, 437_968)
        XCTAssertEqual(info.riskLevel, .extended)
        XCTAssertTrue(info.isExtendedLength)
    }

    func testValidateAcceptsUnknownLabelStructurally() throws {
        let info = try DisFirmwareValidator.validate(
            makePackage(plainSize: 200_004, label: "NEWVCU01"))
        XCTAssertEqual(info.riskLevel, .crossModel)
        XCTAssertEqual(info.modelHint, "未知车型线")
    }

    func testValidateRejectsUnreasonableSizes() {
        XCTAssertThrowsError(try DisFirmwareValidator.validate(
            [UInt8](repeating: 0, count: 4_468_992)))  // carplay-class blob
        XCTAssertThrowsError(try DisFirmwareValidator.validate(
            [UInt8](repeating: 0, count: 1024)))
        XCTAssertThrowsError(try DisFirmwareValidator.validate(
            [UInt8](repeating: 0, count: 418_575)))  // not 8-aligned
    }

    func testValidateRejectsCorruptedContainer() {
        var encrypted = makePackage(plainSize: 437_564, label: "D2X2FCT")
        encrypted[1000] ^= 0xFF
        XCTAssertThrowsError(try DisFirmwareValidator.validate(encrypted))
    }

    func testValidateRejectsNonRawContainer() {
        var plain = [UInt8](repeating: 0, count: 200_004)
        plain.replaceSubrange(0..<4, with: Array("D2X5".utf8))
        XCTAssertThrowsError(try DisFirmwareValidator.validate(NinebotTea.encrypt(plain)))
    }

    func testPacketPaddingAndBeginChecksumUseOriginalBytes() {
        let data = (0..<300).map { UInt8($0 % 256) }
        XCTAssertEqual(DisFirmwareValidator.packet(data, index: 0).count, 128)
        let last = DisFirmwareValidator.packet(data, index: 2)
        XCTAssertEqual(last.count, 128)
        XCTAssertEqual(Array(last[0..<44]), Array(data[256..<300]))
        XCTAssertTrue(last[44...].allSatisfy { $0 == 0 })
        XCTAssertEqual(NinebotFrame.iapCrc(data), ~data.reduce(0) { $0 + Int($1) } & 0xFFFF_FFFF)
    }
}

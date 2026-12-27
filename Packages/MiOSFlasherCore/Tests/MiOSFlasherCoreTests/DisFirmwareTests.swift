import XCTest
@testable import MiOSFlasherCore

final class DisFirmwareTests: XCTestCase {
    func testTeaRoundTrip() throws {
        // Container plain length is 4 mod 8 (checksum makes it 8-aligned).
        let plain = (0..<5004).map { UInt8($0 % 251) }
        let encrypted = NinebotTea.encrypt(plain)
        XCTAssertEqual(encrypted.count % 8, 0)
        XCTAssertEqual(try NinebotTea.decrypt(encrypted), plain)
    }

    func testValidateRejectsWrongLength() {
        XCTAssertThrowsError(try DisFirmwareValidator.validate([UInt8](repeating: 0, count: 418_576)))
    }

    func testValidateAcceptsM3SizedContainerWithLabel() throws {
        var plain = [UInt8](repeating: 0, count: 437_564)
        plain.replaceSubrange(100..<107, with: Array("D2X2FCT".utf8))
        plain.replaceSubrange(200..<214, with: Array("Release-D2X_VC".utf8))
        let encrypted = NinebotTea.encrypt(plain)
        XCTAssertEqual(encrypted.count, 437_568)
        let info = try DisFirmwareValidator.validate(encrypted)
        XCTAssertEqual(info.size, 437_568)
        XCTAssertEqual(info.plainSize, 437_564)
        XCTAssertEqual(info.label, "D2X2FCT")
        XCTAssertEqual(info.packetCount, 3419)
        XCTAssertFalse(info.isExtendedLength)
    }

    func testValidateRejectsCorruptedContainer() {
        var plain = [UInt8](repeating: 0, count: 437_564)
        plain.replaceSubrange(0..<7, with: Array("D2X2FCT".utf8))
        var encrypted = NinebotTea.encrypt(plain)
        encrypted[1000] ^= 0xFF
        XCTAssertThrowsError(try DisFirmwareValidator.validate(encrypted))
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

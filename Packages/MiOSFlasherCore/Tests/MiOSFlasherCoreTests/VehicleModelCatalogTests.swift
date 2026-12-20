import XCTest
@testable import MiOSFlasherCore

final class VehicleModelCatalogTests: XCTestCase {

    // MARK: - Length-based recognition

    func testSynthetic23DGSerialIsRecognisedWithFallbackLabel() {
        let sn = "23DG0000000001"
        XCTAssertEqual(sn.count, 14)
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName(sn))
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: sn), "九号车型 · 23DG")
    }

    func testSyntheticSerialWithNonDThirdCharIsRecognised() {
        let sn = "23XG0000000001"
        XCTAssertEqual(sn.count, 14)
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName(sn))
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: sn), "九号车型 · 23XG")
    }

    func testLowercaseSerialIsNormalisedAndRecognised() {
        let sn = "23dg0000000001"
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName(sn))
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: sn), "九号车型 · 23DG")
    }

    // MARK: - Catalog regressions

    func testCatalogedSerialsStillResolveToModelNames() {
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: "2PDE0000000001"), "MzMIX 2025")
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: "1RDF0000000001"), "MMAX2 110P EVA")
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: "2PDA0000000001"), "MzMAX 2025 / MMAX2 110P")
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName("2PDE0000000001"))
    }

    func testShortCatalogPrefixStillResolvesAsBefore() {
        XCTAssertEqual(VehicleModelCatalog.displayName(serial: "2PDE"), "MzMIX 2025")
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName("2PDE"))
    }

    // MARK: - Brand prefixes

    func testBrandPrefixedNamesStillRecognised() {
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName("NB123"))
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName("Ninebot"))
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName("segway"))
        XCTAssertTrue(VehicleModelCatalog.looksLikeNinebotName("  Segway M  "))
    }

    // MARK: - Negatives

    func testInvalidShapesAreRejected() {
        let samples = [
            "23DG000000001",      // 13 chars
            "23DG00000000001",    // 15 chars
            "23DG00000000_1",     // non-alphanumeric 14 chars
            "23DG 000000001",     // whitespace inside 14 chars
            "",
            "   ",
            "AirPods",
            "Mi Band 8",
        ]
        for sample in samples {
            XCTAssertFalse(VehicleModelCatalog.looksLikeNinebotName(sample), "should reject \(sample)")
            XCTAssertNil(VehicleModelCatalog.displayName(serial: sample), "should reject \(sample)")
        }
        XCTAssertFalse(VehicleModelCatalog.looksLikeNinebotName(nil))
        XCTAssertNil(VehicleModelCatalog.displayName(serial: nil))
    }

    // MARK: - Handshake identity path

    func testVehicleIdentityAcceptsUncataloguedSerial() throws {
        let sn = "23DG0000000001"
        let identity = try VehicleIdentity(savedKeyOnVehicle: false,
                                           authParameter: [UInt8](repeating: 0x42, count: 16),
                                           serialBytes: Array(sn.utf8))
        XCTAssertEqual(identity.serial, sn)
        XCTAssertEqual(identity.modelName, "九号车型 · 23DG")
    }
}

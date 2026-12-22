import XCTest
@testable import MiOSFlasherCore

final class FirmwareCatalogTests: XCTestCase {
    func testEntriesSortedDescendingAndBundledFirst() {
        let versions = FirmwareCatalog.entries.map(\.version)
        XCTAssertEqual(versions.first, FirmwareCatalog.bundledVersion)
        for (a, b) in zip(versions, versions.dropFirst()) {
            XCTAssertGreaterThan(FirmwareCatalog.compare(a, b), 0, "\(a) should be > \(b)")
        }
    }

    func testDowngradeFlags() {
        XCTAssertFalse(FirmwareCatalog.entries[0].isDowngrade)
        XCTAssertTrue(FirmwareCatalog.entries[0].isBundled)
        for entry in FirmwareCatalog.entries.dropFirst() {
            XCTAssertTrue(entry.isDowngrade, entry.tag)
            XCTAssertFalse(entry.isBundled, entry.tag)
        }
    }

    func testDownloadURLsAndProxyRewrite() {
        let entry = FirmwareCatalog.entries[1] // v1.6.2
        XCTAssertEqual(entry.downloadURL.absoluteString,
                       "https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/download/v1.6.2/mios-tft_v1.6.2.bin")
        XCTAssertEqual(entry.url(route: .github), entry.downloadURL)
        XCTAssertEqual(entry.url(route: .ghProxyCom).absoluteString,
                       "https://gh-proxy.com/https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/download/v1.6.2/mios-tft_v1.6.2.bin")
    }

    func testCompare() {
        XCTAssertEqual(FirmwareCatalog.compare("1.6.2", "1.6.3"), -1)
        XCTAssertEqual(FirmwareCatalog.compare("1.6.3", "1.6.3"), 0)
        XCTAssertEqual(FirmwareCatalog.compare("1.10.0", "1.6.3"), 1)
    }
}

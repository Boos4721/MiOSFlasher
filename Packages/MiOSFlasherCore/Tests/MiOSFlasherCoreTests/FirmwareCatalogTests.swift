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
        let entry = FirmwareCatalog.entries[3] // v1.6.2
        XCTAssertEqual(entry.downloadURL.absoluteString,
                       "https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/download/v1.6.2/mios-tft_v1.6.2.bin")
        XCTAssertEqual(entry.url(route: .github), entry.downloadURL)
        XCTAssertEqual(entry.url(route: .ghProxyCom).absoluteString,
                       "https://gh-proxy.com/https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/download/v1.6.2/mios-tft_v1.6.2.bin")
    }

    func testDownloadFormat() {
        XCTAssertEqual(FirmwareCatalog.entries[0].sizeText, "3.97 MB")
        XCTAssertEqual(FirmwareDownloadFormat.bytes(512), "512 B")
        XCTAssertEqual(FirmwareDownloadFormat.bytes(2048), "2 KB")
        XCTAssertEqual(FirmwareDownloadFormat.speed(bytesPerSecond: 0), "—")
        XCTAssertEqual(FirmwareDownloadFormat.speed(bytesPerSecond: 1_048_576), "1.00 MB/s")
        XCTAssertEqual(FirmwareDownloadFormat.percent(received: 1, total: 4), "25%")
        XCTAssertEqual(FirmwareDownloadFormat.percent(received: 5, total: 4), "100%")
        XCTAssertEqual(FirmwareDownloadFormat.percent(received: 1, total: 0), "…")
        XCTAssertNil(FirmwareDownloadFormat.fraction(received: 1, total: 0))
        XCTAssertEqual(FirmwareDownloadFormat.eta(received: 0, total: 4_194_304,
                                                  bytesPerSecond: 1_048_576), "约 4 秒")
        XCTAssertEqual(FirmwareDownloadFormat.eta(received: 0, total: 125_829_120,
                                                  bytesPerSecond: 1_048_576), "约 2 分 0 秒")
        XCTAssertNil(FirmwareDownloadFormat.eta(received: 10, total: 10, bytesPerSecond: 100))
        XCTAssertNil(FirmwareDownloadFormat.eta(received: 0, total: 10, bytesPerSecond: 0))
    }

    func testCompare() {
        XCTAssertEqual(FirmwareCatalog.compare("1.6.2", "1.6.3"), -1)
        XCTAssertEqual(FirmwareCatalog.compare("1.6.3", "1.6.3"), 0)
        XCTAssertEqual(FirmwareCatalog.compare("1.10.0", "1.6.3"), 1)
    }
}

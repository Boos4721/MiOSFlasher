import XCTest
@testable import MiOSFlasherCore

final class ThemeThumbnailCacheTests: XCTestCase {
    private func validInfo() -> ThemePackageInfo {
        ThemePackageInfo(title: "T", slug: "t", size: 10, fullCrc32: 1, flags: NtmFlags(0x1FF))
    }

    func testKeyIsContentAddressedAndInvalidatesOnByteChange() {
        let a: [UInt8] = [1, 2, 3, 4]
        let b: [UInt8] = [1, 2, 3, 5]
        let keyA = ThemeThumbnailCache.key(for: a)
        XCTAssertEqual(keyA, ThemeThumbnailCache.key(for: a), "相同内容哈希稳定")
        XCTAssertEqual(keyA.count, 64)
        XCTAssertNotEqual(keyA, ThemeThumbnailCache.key(for: b), "内容变化必须换 key（缓存失效）")
        XCTAssertEqual(ThemeThumbnailCache.cacheFileName(for: keyA), "\(keyA).png")
    }

    func testPlanSkipsInvalidUsesCacheOrGenerates() {
        let data: [UInt8] = [9, 8, 7]
        let key = ThemeThumbnailCache.key(for: data)
        let valid = NtmValidation.valid(validInfo())
        let invalid = NtmValidation.invalid(reason: "bad")

        XCTAssertEqual(ThemeThumbnailCache.plan(validation: invalid, data: data, existingKeys: []),
                       .skipInvalid)
        XCTAssertEqual(ThemeThumbnailCache.plan(validation: invalid, data: data, existingKeys: [key]),
                       .skipInvalid)
        XCTAssertEqual(ThemeThumbnailCache.plan(validation: valid, data: data, existingKeys: []),
                       .generate(key: key))
        XCTAssertEqual(ThemeThumbnailCache.plan(validation: valid, data: data, existingKeys: [key]),
                       .useCache(key: key))
        XCTAssertEqual(ThemeThumbnailCache.plan(validation: valid, data: data, existingKeys: ["other"]),
                       .generate(key: key))
    }
}

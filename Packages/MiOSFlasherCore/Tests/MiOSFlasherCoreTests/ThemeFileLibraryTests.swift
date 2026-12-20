import XCTest
import Foundation
@testable import MiOSFlasherCore

final class ThemeFileLibraryTests: XCTestCase {
    private func makePackage(slug: String = "demo_theme",
                             title: String = "Demo Theme",
                             flags: UInt32 = 0x1FF,
                             payload: [UInt8] = [UInt8](repeating: 0xAB, count: 64)) -> [UInt8] {
        let total = NtmPackage.headerSize + payload.count
        var data = [UInt8](repeating: 0, count: total)
        let magic = LE.u32(Int(NtmPackage.magic))
        for index in 0..<4 { data[index] = magic[index] }
        let headerSize = LE.u16(NtmPackage.headerSize)
        data[4] = headerSize[0]
        data[5] = headerSize[1]
        let abi = LE.u16(NtmPackage.abiVersion)
        data[6] = abi[0]
        data[7] = abi[1]
        let declared = LE.u32(total)
        for index in 0..<4 { data[8 + index] = declared[index] }
        let payloadCrc = LE.u32(Int(CRC32.checksum(payload)))
        for index in 0..<4 { data[12 + index] = payloadCrc[index] }
        let width = LE.u16(NtmPackage.canvasWidth)
        let height = LE.u16(NtmPackage.canvasHeight)
        for index in 0..<2 {
            data[20 + index] = width[index]
            data[22 + index] = height[index]
        }
        let flagBytes = LE.u32(Int(flags))
        for index in 0..<4 { data[24 + index] = flagBytes[index] }
        for (index, byte) in Array(slug.utf8).enumerated() { data[28 + index] = byte }
        for (index, byte) in Array(title.utf8).enumerated() { data[48 + index] = byte }
        let headerCrc = LE.u32(Int(CRC32.checksum(Array(data[0..<NtmPackage.headerSize]))))
        for index in 0..<4 { data[16 + index] = headerCrc[index] }
        for (index, byte) in payload.enumerated() { data[NtmPackage.headerSize + index] = byte }
        return data
    }

    private func makeEntry(name: String,
                           title: String? = nil,
                           slug: String? = nil,
                           size: Int,
                           date: TimeInterval,
                           valid: Bool = true) -> ThemeFileEntry {
        let validation: NtmValidation
        if valid {
            validation = .valid(ThemePackageInfo(title: title ?? name,
                                                 slug: slug ?? name,
                                                 size: size,
                                                 fullCrc32: 0x1234_5678,
                                                 flags: NtmFlags(0x1FF)))
        } else {
            validation = .invalid(reason: "校验失败: 魔数不匹配 (非 NTM1 主题包)")
        }
        return ThemeFileEntry(path: "/docs/\(name)",
                              fileName: name,
                              size: size,
                              modifiedAt: Date(timeIntervalSince1970: date),
                              validation: validation)
    }

    func testNtmValidationMapsValidPackage() throws {
        let data = makePackage(slug: "demo_theme", title: "演示主题", flags: 0x15FF)
        let result = NtmValidation.evaluate(data)
        guard case .valid(let info) = result else {
            return XCTFail("预期校验有效，实际: \(result)")
        }
        XCTAssertEqual(info.title, "演示主题")
        XCTAssertEqual(info.slug, "demo_theme")
        XCTAssertEqual(info.size, data.count)
        XCTAssertEqual(info.fullCrc32, CRC32.checksum(data))
        XCTAssertEqual(info.flags.raw, 0x15FF)
        XCTAssertEqual(info.canvasWidth, 854)
        XCTAssertEqual(info.canvasHeight, 480)
        XCTAssertEqual(info.crcLabel, String(format: "0x%08X", CRC32.checksum(data)))
        XCTAssertEqual(info.canvasLabel, "854 × 480")
        XCTAssertTrue(result.isValid)
        XCTAssertEqual(result.badgeText, "有效")
        XCTAssertEqual(result.displayTitle(fallbackFileName: "fallback.ntm"), "演示主题")
        XCTAssertEqual(result.slugSubtitle, "demo_theme")
        XCTAssertNil(result.failureReason)
    }

    func testNtmValidationMapsInvalidReasons() {
        let tooSmall = NtmValidation.evaluate([0x01, 0x02])
        XCTAssertEqual(tooSmall, .invalid(reason: "校验失败: 文件过小，不是有效 .ntm 主题包"))
        XCTAssertFalse(tooSmall.isValid)
        XCTAssertEqual(tooSmall.badgeText, "无效")
        XCTAssertEqual(tooSmall.displayTitle(fallbackFileName: "broken.ntm"), "broken.ntm")
        XCTAssertNil(tooSmall.slugSubtitle)

        var badMagic = makePackage()
        badMagic[0] = 0x00
        XCTAssertEqual(NtmValidation.evaluate(badMagic),
                       .invalid(reason: "校验失败: 魔数不匹配 (非 NTM1 主题包)"))

        var corruptPayload = makePackage()
        corruptPayload[corruptPayload.count - 1] ^= 0xFF
        XCTAssertEqual(NtmValidation.evaluate(corruptPayload),
                       .invalid(reason: "校验失败: 主题包数据载荷 CRC32 校验失败"))

        var truncated = makePackage()
        truncated.removeLast(16)
        guard case .invalid(let reason) = NtmValidation.evaluate(truncated) else {
            return XCTFail("截断包应校验失败")
        }
        XCTAssertTrue(reason.contains("文件长度不匹配"), reason)

        XCTAssertEqual(NtmValidation.oversizeReason, "校验失败: 主题包超过 1024 KB (1 MB) 上限")
    }

    func testNtmFlagsDecoding() {
        let zero = NtmFlags(0)
        XCTAssertEqual(zero.setBits, [])
        XCTAssertEqual(zero.bitSummary, "无置位")
        XCTAssertEqual(zero.meaning, "无标志位置位")

        let base = NtmFlags(0x1FF)
        XCTAssertEqual(base.hexLabel, "0x000001FF")
        XCTAssertEqual(base.setBits, Array(0...8))
        XCTAssertEqual(base.bitSummary, "bit 0–8")
        XCTAssertTrue(base.baseBitsComplete)
        XCTAssertEqual(base.extraBits, [])
        XCTAssertTrue(base.meaning.contains("程序/特性标志全部置位"))

        let extended = NtmFlags(0x15FF)
        XCTAssertEqual(extended.bitSummary, "bit 0–8, 10, 12")
        XCTAssertEqual(extended.extraBits, [10, 12])
        XCTAssertTrue(extended.meaning.contains("扩展位: 10, 12"))

        let odd = NtmFlags(0xCC88_87FF)
        XCTAssertEqual(odd.hexLabel, "0xCC8887FF")
        XCTAssertEqual(odd.extraBits, [9, 10, 15, 19, 23, 26, 27, 30, 31])
    }

    func testThemeFileSorting() {
        let alpha = makeEntry(name: "alpha.ntm", title: "Zeta", slug: "zeta_slug", size: 300, date: 200)
        let beta = makeEntry(name: "beta.ntm", title: "Alpha", slug: "alpha_slug", size: 100, date: 300)
        let gamma = makeEntry(name: "gamma.ntm", size: 200, date: 100, valid: false)
        let entries = [alpha, beta, gamma]

        XCTAssertEqual(ThemeFileList.sort(entries, by: .date).map(\.fileName),
                       ["beta.ntm", "alpha.ntm", "gamma.ntm"])
        XCTAssertEqual(ThemeFileList.sort(entries, by: .name).map(\.displayName),
                       ["Alpha", "gamma.ntm", "Zeta"])
        XCTAssertEqual(ThemeFileList.sort(entries, by: .size).map(\.fileName),
                       ["alpha.ntm", "gamma.ntm", "beta.ntm"])
    }

    func testThemeFileFilteringAndSummary() {
        let alpha = makeEntry(name: "alpha.ntm", title: "Zeta", slug: "zeta_slug", size: 300, date: 200)
        let beta = makeEntry(name: "beta.ntm", title: "Alpha", slug: "alpha_slug", size: 100, date: 300)
        let gamma = makeEntry(name: "gamma.ntm", size: 200, date: 100, valid: false)
        let entries = [alpha, beta, gamma]

        XCTAssertEqual(ThemeFileList.filter(entries, query: "").count, 3)
        XCTAssertEqual(ThemeFileList.filter(entries, query: "   ").count, 3)
        XCTAssertEqual(ThemeFileList.filter(entries, query: "alpha").map(\.fileName), ["alpha.ntm", "beta.ntm"])
        XCTAssertEqual(ThemeFileList.filter(entries, query: "ZETA_SLUG").map(\.fileName), ["alpha.ntm"])
        XCTAssertEqual(ThemeFileList.filter(entries, query: "GAMMA").map(\.fileName), ["gamma.ntm"])
        XCTAssertEqual(ThemeFileList.filter(entries, query: "beta.ntm").map(\.fileName), ["beta.ntm"])
        XCTAssertTrue(ThemeFileList.filter(entries, query: "no-such-theme").isEmpty)

        let summary = ThemeFileList.summary(entries)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.totalBytes, 600)
    }

    func testUniqueImportFileNameAddsTimestampSuffix() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026,
                                                      month: 12,
                                                      day: 20,
                                                      hour: 15,
                                                      minute: 7,
                                                      second: 45))!
        let utc = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(ThemeFileNaming.uniqueImportFileName(original: "cloud_break_01.ntm",
                                                            existing: [],
                                                            date: date,
                                                            timeZone: utc),
                       "cloud_break_01.ntm")
        XCTAssertEqual(ThemeFileNaming.uniqueImportFileName(original: "cloud_break_01.ntm",
                                                            existing: ["cloud_break_01.ntm"],
                                                            date: date,
                                                            timeZone: utc),
                       "cloud_break_01-20261220-1507.ntm")
        XCTAssertEqual(ThemeFileNaming.uniqueImportFileName(original: "cloud_break_01.ntm",
                                                            existing: ["CLOUD_BREAK_01.NTM"],
                                                            date: date,
                                                            timeZone: utc),
                       "cloud_break_01-20261220-1507.ntm")
        XCTAssertEqual(ThemeFileNaming.uniqueImportFileName(original: "cloud_break_01.ntm",
                                                            existing: ["cloud_break_01.ntm",
                                                                       "cloud_break_01-20261220-1507.ntm"],
                                                            date: date,
                                                            timeZone: utc),
                       "cloud_break_01-20261220-1507-2.ntm")
        XCTAssertEqual(ThemeFileNaming.uniqueImportFileName(original: "cloud_break_01.ntm",
                                                            existing: ["cloud_break_01.ntm",
                                                                       "cloud_break_01-20261220-1507.ntm",
                                                                       "cloud_break_01-20261220-1507-2.ntm"],
                                                            date: date,
                                                            timeZone: utc),
                       "cloud_break_01-20261220-1507-3.ntm")
    }

    func testRenameValidation() {
        let existing: Set<String> = ["current.ntm", "taken.ntm"]
        XCTAssertEqual(ThemeFileNaming.validateRename("  new_theme.ntm  ",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .valid("new_theme.ntm"))
        XCTAssertEqual(ThemeFileNaming.validateRename("",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .empty)
        XCTAssertEqual(ThemeFileNaming.validateRename("   ",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .empty)
        XCTAssertEqual(ThemeFileNaming.validateRename(".ntm",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .empty)
        XCTAssertEqual(ThemeFileNaming.validateRename("no_extension",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .missingExtension)
        XCTAssertEqual(ThemeFileNaming.validateRename("wrong.bin",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .missingExtension)
        for illegal in ["a/b.ntm", "a\\b.ntm", "a:b.ntm", "a*b.ntm", "a?b.ntm",
                        "a\"b.ntm", "a<b.ntm", "a>b.ntm", "a|b.ntm", "a\nb.ntm"] {
            XCTAssertEqual(ThemeFileNaming.validateRename(illegal,
                                                          currentFileName: "current.ntm",
                                                          existing: existing),
                           .illegalCharacters,
                           "应拦截非法字符: \(illegal)")
        }
        XCTAssertEqual(ThemeFileNaming.validateRename("current.ntm",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .unchanged)
        XCTAssertEqual(ThemeFileNaming.validateRename("TAKEN.NTM",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .duplicate)
        XCTAssertEqual(ThemeFileNaming.validateRename("CURRENT.ntm",
                                                      currentFileName: "current.ntm",
                                                      existing: existing),
                       .valid("CURRENT.ntm"))
        XCTAssertNil(ThemeRenameValidation.valid("x.ntm").errorMessage)
        XCTAssertNotNil(ThemeRenameValidation.duplicate.errorMessage)
    }
}

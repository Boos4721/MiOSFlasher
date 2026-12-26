import Foundation

/// `.ntm` external theme container (`NTM1`, ABI 1, 854x480 canvas).
public struct NtmPackage {
    public static let magic: UInt32 = 0x314D_544E   // "NTM1"
    public static let maxBytes = 1_048_576
    public static let headerSize = 128
    public static let abiVersion = 1
    public static let canvasWidth = 854
    public static let canvasHeight = 480

    public let slugBytes20: [UInt8]
    public let slug: String
    public let title: String
    public let totalBytes: Int
    public let flags: Int32
    public let fullCrc32: UInt32

    public var displayLabel: String { "\(title) (\(slug))" }

    public static func validate(_ data: [UInt8]) throws -> NtmPackage {
        guard data.count >= headerSize else {
            throw NinebotError.validation("文件过小，不是有效 .ntm 主题包")
        }
        guard data.count <= maxBytes else {
            throw NinebotError.validation("主题包超过 1024 KB (1 MB) 上限")
        }
        guard data.u32le(at: 0) == magic else {
            throw NinebotError.validation("魔数不匹配 (非 NTM1 主题包)")
        }
        let headerSizeField = data.u16le(at: 4)
        let abi = data.u16le(at: 6)
        let declaredBytes = Int(data.u32le(at: 8))
        let payloadCrc = data.u32le(at: 12)
        let headerCrc = data.u32le(at: 16)
        let canvasW = data.u16le(at: 20)
        let canvasH = data.u16le(at: 22)
        let flags = data.i32le(at: 24)

        guard headerSizeField == headerSize, abi == abiVersion else {
            throw NinebotError.validation("不支持的 NTM 版本: abi=\(abi)")
        }
        guard declaredBytes == data.count else {
            throw NinebotError.validation("文件长度不匹配 (\(data.count) vs \(declaredBytes))")
        }
        guard canvasW == NtmPackage.canvasWidth, canvasH == NtmPackage.canvasHeight else {
            throw NinebotError.validation("分辨率不匹配 (\(canvasW)x\(canvasH)，需要 854x480)")
        }
        var headerForCrc = Array(data[0..<headerSize])
        for index in 16..<20 { headerForCrc[index] = 0 }
        guard CRC32.checksum(headerForCrc) == headerCrc else {
            throw NinebotError.validation("主题包头 CRC32 校验失败")
        }
        guard CRC32.checksum(data, offset: headerSize, length: data.count - headerSize) == payloadCrc else {
            throw NinebotError.validation("主题包数据载荷 CRC32 校验失败")
        }

        let slugRaw = Array(data[28..<48])
        guard let slug = boundedCString(slugRaw, requireNonEmpty: true) else {
            throw NinebotError.validation("主题 slug 缺失 NUL 结束符或为空")
        }
        let titleText = boundedCString(Array(data[48..<80]), requireNonEmpty: false)
        let title = (titleText == nil || titleText!.isEmpty) ? slug : titleText!

        var slug20 = [UInt8](repeating: 0, count: 20)
        let slugUtf8 = [UInt8](slug.utf8)
        for index in 0..<Swift.min(19, slugUtf8.count) {
            slug20[index] = slugUtf8[index]
        }

        return NtmPackage(slugBytes20: slug20,
                          slug: slug,
                          title: title,
                          totalBytes: data.count,
                          flags: flags,
                          fullCrc32: CRC32.checksum(data))
    }

    /// 包头 slug 字段偏移 28、共 20 字节（最长 19 字符 + NUL）。
    public static let slugFieldOffset = 28
    public static let slugFieldBytes = 20
    public static let maxSlugLength = 19

    /// 改写包内 slug（投稿时用户改 slug 用）：清零重写 slug 字段、
    /// 重算包头 CRC32（偏移 16，计算时该字段置零），载荷与包
    /// 大小不变。原包先完整校验，改写后再复验且 slug 必须一致；
    /// 本地原文件不动，调用方只上传改写后的副本。
    public static func rewritingSlug(_ data: [UInt8], to newSlug: String) throws -> [UInt8] {
        let original = try validate(data)
        guard ThemeMarketSlug.isValid(newSlug), newSlug.count <= maxSlugLength else {
            throw NinebotError.validation(
                "slug 只能是大小写字母、数字、下划线与连字符（≤\(maxSlugLength)），请修改")
        }
        if original.slug == newSlug { return data }
        var rewritten = data
        for index in slugFieldOffset..<(slugFieldOffset + slugFieldBytes) {
            rewritten[index] = 0
        }
        for (index, byte) in newSlug.utf8.enumerated() {
            rewritten[slugFieldOffset + index] = byte
        }
        for index in 16..<20 { rewritten[index] = 0 }
        let headerCrc = CRC32.checksum(Array(rewritten[0..<headerSize]))
        for index in 0..<4 {
            rewritten[16 + index] = UInt8((headerCrc >> UInt32(index * 8)) & 0xFF)
        }
        let checked = try validate(rewritten)
        guard checked.slug == newSlug, rewritten.count == data.count else {
            throw NinebotError.validation("改写包内 slug 后校验不一致，已取消")
        }
        return rewritten
    }

    private static func boundedCString(_ bytes: [UInt8], requireNonEmpty: Bool) -> String? {
        guard let end = bytes.firstIndex(of: 0) else { return nil }
        let text = String(decoding: bytes[0..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if requireNonEmpty && text.isEmpty { return nil }
        return text
    }
}

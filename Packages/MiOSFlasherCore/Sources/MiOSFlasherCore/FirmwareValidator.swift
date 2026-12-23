import Foundation

/// Mirrors the Android `validateTftOtaPackage()` gate: nothing is ever sent to
/// the dashboard unless the package is a plaintext `D2X5` container holding the
/// complete BES2003 A/B four-partition set with matching internal MD5 files.
public enum FirmwareValidator {
    public static let maxPackageBytes = 7_340_032
    public static let tft215FirmwareVersion: Int32 = 132_367 // 0x0002050F

    public struct PartitionInfo: Sendable {
        public let name: String
        public let size: Int
        public let md5: [UInt8]
    }

    public struct PackageInfo: Sendable {
        public let firmwareVersion: Int32
        public let totalBytes: Int
        public let md5: [UInt8]
        public let partitions: [PartitionInfo]
        public let versionLabel: String
        /// build62 强制刷入：未检查包头/结构/分区，仅整包 MD5 供 OTA BEGIN 使用。
        public let isForced: Bool

        public init(firmwareVersion: Int32, totalBytes: Int, md5: [UInt8],
                    partitions: [PartitionInfo], versionLabel: String,
                    isForced: Bool = false) {
            self.firmwareVersion = firmwareVersion
            self.totalBytes = totalBytes
            self.md5 = md5
            self.partitions = partitions
            self.versionLabel = versionLabel
            self.isForced = isForced
        }

        /// 标准 2.5.15 头（fwVer=0x0002050F）。非标准头（build49 起允许刷）
        /// 必须经强警告二次确认后才能刷写。
        public var isStandardFirmwareVersion: Bool {
            firmwareVersion == FirmwareValidator.tft215FirmwareVersion
        }

        public var firmwareVersionHex: String {
            String(format: "0x%08X", UInt32(bitPattern: firmwareVersion))
        }
    }

    /// 文件名风险提示（build49）：QEMU_ONLY / TEST 等标记的包可能不是
    /// 真车固件，刷前必须显式提示。返回提示文案列表（无风险为空）。
    public static func filenameRiskHints(_ fileName: String) -> [String] {
        let upper = fileName.uppercased()
        var hints: [String] = []
        if upper.contains("QEMU") {
            hints.append("文件名含 QEMU：可能是模拟器专用包，刷入真车可能无法启动")
        }
        if upper.contains("ONLY") {
            hints.append("文件名含 ONLY：请确认该包适用于你的车型与仪表")
        }
        for token in ["TEST", "DEBUG", "EXPERIMENTAL", "ALPHA", "BETA"] where upper.contains(token) {
            hints.append("文件名含 \(token)：可能是测试/实验包，稳定性未经验证")
            break
        }
        return hints
    }

    /// build62 强制刷入免责等待秒数：弹窗倒计时结束前确认按钮禁用。
    public static let forceFlashWaitSeconds = 10

    /// build62 强制刷入包信息：不检查 D2X5 包头、ZIP 结构、分区与内部
    /// MD5，只保留整包大小与整包 MD5（OTA BEGIN/CRC 传输仍需要）。
    /// 仅拒绝空文件；大小上限由导入层（16 MiB）与车机 BEGIN 应答决定。
    public static func forcedPackageInfo(_ data: [UInt8]) throws -> PackageInfo {
        guard !data.isEmpty else {
            throw NinebotError.validation("固件文件为空，无法强制刷入")
        }
        return PackageInfo(firmwareVersion: -1,
                           totalBytes: data.count,
                           md5: MD5Hash.hash(data),
                           partitions: [],
                           versionLabel: "未知（强制刷入）",
                           isForced: true)
    }

    /// build62 强制刷入免责声明（弹窗全文，倒计时后才可确认）。
    public static func forceFlashDisclaimer(fileName: String, size: Int) -> String {
        var lines = [
            "你正在强制刷入未校验固件：\(fileName)（\(size) B）。",
            "强制模式不检查包头（D2X5）、文件结构、分区完整性与内部 MD5，App 无法确认它适用于你的车型、仪表或当前 TFT 版本。",
            "刷入错误、损坏或不匹配的固件可能导致仪表无法启动、黑屏、功能异常，甚至无法通过本 App 回滚，需要拆机/售后救援；由此造成的损失由你自行承担，开发者不承担责任。",
            "请确认：文件来源可信、与目标车辆匹配、车辆供电充足、刷写中不关机不远离热点，并已准备好原厂回滚方案。",
        ]
        lines.append(contentsOf: filenameRiskHints(fileName))
        lines.append("请等待倒计时结束，确认已阅读并理解以上风险后再继续。")
        return lines.joined(separator: "\n\n")
    }

    /// 非标准固件头的强警告文案（build49）；标准 2.5.15 头返回 nil。
    public static func nonstandardWarning(info: PackageInfo, fileName: String) -> String? {
        guard !info.isStandardFirmwareVersion else { return nil }
        var lines = [
            "该固件包头不是标准 2.5.15：fwVer=\(info.firmwareVersionHex)（版本 \(info.versionLabel)），标准为 0x0002050F（2.5.15）。",
            "非标准头固件未经完整验证，刷入可能导致仪表无法启动、功能异常或需要回滚救援；回滚仍可选择「原厂 2.5.15 回滚包」。",
        ]
        lines.append(contentsOf: filenameRiskHints(fileName))
        lines.append("请确认你清楚该包来源与风险后再继续。")
        return lines.joined(separator: "\n")
    }

    private struct PartSpec {
        let name: String
        let maxBytes: Int
    }

    private static let parts: [PartSpec] = [
        PartSpec(name: "nuttx_ota.bin", maxBytes: 524_288),
        PartSpec(name: "nuttx_ap.bin", maxBytes: 2_621_440),
        PartSpec(name: "nuttx_a7.bin", maxBytes: 262_144),
        PartSpec(name: "nuttx_a7_psram_xip.bin", maxBytes: 4_718_592),
    ]

    private static let d2x5Magic: [UInt8] = [17, 34, 51, 68, 85, 102, 119, 0x88]

    public static func validate(_ data: [UInt8]) throws -> PackageInfo {
        guard data.count >= 256 else {
            throw NinebotError.validation("固件文件过小")
        }
        guard data.count <= maxPackageBytes else {
            throw NinebotError.validation("固件超过 AP 7.0 MiB 上限 (\(data.count) B)")
        }
        guard data[0] == 0x44, data[1] == 0x32, data[2] == 0x58, data[3] == 0x35 else {
            throw NinebotError.validation("拒绝刷入非 D2X5 格式固件（缺少 D2X5 128 字节头部）")
        }
        for index in 0..<d2x5Magic.count where data[4 + index] != d2x5Magic[index] {
            throw NinebotError.validation("拒绝刷入加密或损坏的 D2X5 头（必须是明文 D2X5 头）")
        }
        let headerLength = Int(data.i32be(at: 16))
        let firmwareVersion = data.i32be(at: 20)
        guard headerLength == 128, data.count > 132,
              data[128] == 0x50, data[129] == 0x4B, data[130] == 0x03, data[131] == 0x04 else {
            throw NinebotError.validation("D2X5 128 字节头之后不是有效的 ZIP 归档")
        }
        // build49：非 2.5.15 头（如 0x0002050C）不再直接拒绝，结构校验
        // 全部照旧；非标准头由上层强警告 + 二次确认后才允许刷写
        // （PackageInfo.isStandardFirmwareVersion / nonstandardWarning）。

        let archive = try ZipArchive(Array(data[128..<data.count]))
        var limits = [String: Int]()
        for part in parts {
            limits[part.name] = part.maxBytes
            limits[part.name + ".md5"] = 16
        }

        var contents = [String: [UInt8]]()
        for entry in archive.entries {
            guard let limit = limits[entry.name] else {
                throw NinebotError.validation("固件包包含额外文件: \(entry.name)")
            }
            guard contents[entry.name] == nil else {
                throw NinebotError.validation("固件包包含重复文件: \(entry.name)")
            }
            guard entry.uncompressedSize <= limit else {
                throw NinebotError.validation("\(entry.name) 解压尺寸越界 (\(entry.uncompressedSize) B > \(limit) B)")
            }
            contents[entry.name] = try archive.extract(entry, maxOutput: limit)
        }

        var partitions = [PartitionInfo]()
        for part in parts {
            guard let binary = contents[part.name], let digest = contents[part.name + ".md5"] else {
                throw NinebotError.validation("拒绝刷入不完整包：BES2003 A/B 切槽必须包含完整 4 分区及 .md5，缺少 \(part.name)")
            }
            guard binary.count >= 1024, binary.count <= part.maxBytes else {
                throw NinebotError.validation("\(part.name) 大小越界 (\(binary.count) B，Flash 分区上限 \(part.maxBytes) B)")
            }
            guard digest.count == 16 else {
                throw NinebotError.validation("\(part.name).md5 必须是 16 字节原始二进制摘要")
            }
            let actual = MD5Hash.hash(binary)
            guard actual == digest else {
                throw NinebotError.validation("\(part.name) 内部 MD5 校验不匹配，固件包已损坏！")
            }
            partitions.append(PartitionInfo(name: part.name, size: binary.count, md5: digest))
        }

        let ota = contents["nuttx_ota.bin"]!
        guard ota[0] == 28, ota[1] == 236, ota[2] == 87, ota[3] == 190, hasBesFooterMagic(ota) else {
            throw NinebotError.validation("nuttx_ota.bin 启动头或 BES 尾部魔数无效")
        }
        let ap = contents["nuttx_ap.bin"]!
        guard hasBesFooterMagic(ap) else {
            throw NinebotError.validation("nuttx_ap.bin BES 尾部魔数 (0xBE57341D) 无效")
        }
        let a7 = contents["nuttx_a7.bin"]!
        let a7HeaderLength = Int(a7.i32be(at: 0))
        guard a7HeaderLength + 4 == a7.count, a7HeaderLength % 4 == 0 else {
            throw NinebotError.validation("nuttx_a7.bin 长度头或 4 字节对齐无效 (\(a7HeaderLength)+4 != \(a7.count))")
        }
        let xip = contents["nuttx_a7_psram_xip.bin"]!
        guard xip.count >= 4_460_548 else {
            throw NinebotError.validation("A7 XIP 镜像不完整")
        }
        let xipHeaderLength = Int(xip.i32be(at: 0))
        guard xipHeaderLength + 4 == xip.count, xipHeaderLength % 4 == 0 else {
            throw NinebotError.validation("nuttx_a7_psram_xip.bin 长度头或 GPDMA 4 字节对齐无效")
        }
        let imageEndVA = 873_463_808 + xipHeaderLength
        let mmuRxEndVA = Int(xip.i32le(at: 1_393_436))
        let psramHeapStartVA = Int(xip.i32le(at: 87_200))
        guard mmuRxEndVA % 4096 == 0, mmuRxEndVA >= 877_924_352, mmuRxEndVA <= imageEndVA else {
            throw NinebotError.validation(String(format: "拒绝刷入：A7 MMU RX 边界异常 (0x%08X)", mmuRxEndVA))
        }
        guard psramHeapStartVA >= imageEndVA, psramHeapStartVA < 879_755_264 else {
            throw NinebotError.validation(String(format: "拒绝刷入：A7 PSRAM 堆起点 (0x%08X) 与代码/BSS 区间冲突", psramHeapStartVA))
        }
        let romfsOffset = 3_429_580
        guard romfsOffset + 512 <= xip.count else {
            throw NinebotError.validation("拒绝刷入：A7 内置 NSHInitVol ROMFS 越界")
        }
        let romfsMagic: [UInt8] = [45, 114, 111, 109, 49, 102, 115, 45] // "-rom1fs-"
        for index in 0..<romfsMagic.count where xip[romfsOffset + index] != romfsMagic[index] {
            throw NinebotError.validation("拒绝刷入：A7 内置 NSHInitVol (/etc) ROMFS 头部魔数损坏！")
        }
        var romfsSum: UInt32 = 0
        var wordIndex = 0
        while wordIndex < 512 {
            romfsSum = romfsSum &+ UInt32(bitPattern: xip.i32be(at: romfsOffset + wordIndex))
            wordIndex += 4
        }
        guard romfsSum == 0 else {
            throw NinebotError.validation(String(format: "拒绝刷入：A7 内置 NSHInitVol ROMFS 校验和损坏 (0x%08X)", romfsSum))
        }

        return PackageInfo(firmwareVersion: firmwareVersion,
                           totalBytes: data.count,
                           md5: MD5Hash.hash(data),
                           partitions: partitions,
                           versionLabel: dashVersion(firmwareVersion),
                           isForced: false)
    }

    /// D2X5 stores the dashboard version as three bytes: major.minor.patch.
    private static func dashVersion(_ raw: Int32) -> String {
        let value = UInt32(bitPattern: raw)
        return "\((value >> 16) & 0xFF).\((value >> 8) & 0xFF).\(value & 0xFF)"
    }

    private static func hasBesFooterMagic(_ image: [UInt8]) -> Bool {        let count = image.count
        guard count >= 16 else { return false }
        return image[count - 8] == 29 && image[count - 7] == 52 && image[count - 6] == 87 && image[count - 5] == 190
    }
}

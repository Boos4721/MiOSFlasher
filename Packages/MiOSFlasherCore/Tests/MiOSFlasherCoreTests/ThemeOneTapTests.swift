import XCTest
@testable import MiOSFlasherCore

final class ThemeOneTapTests: XCTestCase {
    private func syntheticTheme(slug: String = "onetap_theme") throws -> (package: NtmPackage, data: [UInt8]) {
        let payload = [UInt8](repeating: 0x5A, count: 96)
        let total = NtmPackage.headerSize + payload.count
        var data = [UInt8](repeating: 0, count: total)
        let magic = LE.u32(Int(NtmPackage.magic))
        for index in 0..<4 { data[index] = magic[index] }
        let headerSize = LE.u16(NtmPackage.headerSize)
        data[4] = headerSize[0]; data[5] = headerSize[1]
        let abi = LE.u16(NtmPackage.abiVersion)
        data[6] = abi[0]; data[7] = abi[1]
        let declared = LE.u32(total)
        for index in 0..<4 { data[8 + index] = declared[index] }
        let payloadCrc = LE.u32(Int(CRC32.checksum(payload)))
        for index in 0..<4 { data[12 + index] = payloadCrc[index] }
        let width = LE.u16(NtmPackage.canvasWidth)
        let height = LE.u16(NtmPackage.canvasHeight)
        for index in 0..<2 { data[20 + index] = width[index]; data[22 + index] = height[index] }
        for (index, byte) in Array(slug.utf8).enumerated() { data[28 + index] = byte }
        for (index, byte) in Array("One Tap Theme".utf8).enumerated() { data[48 + index] = byte }
        let headerCrc = LE.u32(Int(CRC32.checksum(Array(data[0..<NtmPackage.headerSize]))))
        for index in 0..<4 { data[16 + index] = headerCrc[index] }
        for (index, byte) in payload.enumerated() { data[NtmPackage.headerSize + index] = byte }
        return (try NtmPackage.validate(data), data)
    }

    // MARK: - Pure sequencing logic

    func testInitialStepsSkipBuiltinSelectWhenAlreadyBuiltin() {
        XCTAssertEqual(ThemeOneTapSequencer.initialSteps(activeSlot: 255),
                       [.upload, .selectUploaded, .refreshCatalog, .verify])
        XCTAssertEqual(ThemeOneTapSequencer.initialSteps(activeSlot: 3),
                       [.selectBuiltin, .upload, .selectUploaded, .refreshCatalog, .verify])
        XCTAssertEqual(ThemeOneTapSequencer.initialSteps(activeSlot: 0),
                       [.selectBuiltin, .upload, .selectUploaded, .refreshCatalog, .verify])
    }

    func testFailureClassificationBeforeAndAfterUpload() {
        XCTAssertEqual(ThemeOneTapSequencer.classifyFailure(step: .selectBuiltin,
                                                           uploadSucceeded: false,
                                                           uploadedSlot: nil,
                                                           reason: "boom"),
                       .failure(step: .selectBuiltin, reason: "boom"))
        XCTAssertEqual(ThemeOneTapSequencer.classifyFailure(step: .upload,
                                                           uploadSucceeded: false,
                                                           uploadedSlot: nil,
                                                           reason: "full"),
                       .failure(step: .upload, reason: "full"))
        let unverified = ThemeOneTapSequencer.classifyFailure(step: .selectUploaded,
                                                              uploadSucceeded: true,
                                                              uploadedSlot: 4,
                                                              reason: "select failed")
        XCTAssertEqual(unverified, .uploadedButUnverified(slot: 4, reason: "select failed"))
        XCTAssertTrue(unverified.uploadedButUnverified)
        XCTAssertEqual(ThemeOneTapSequencer.classifyFailure(step: .refreshCatalog,
                                                           uploadSucceeded: true,
                                                           uploadedSlot: 4,
                                                           reason: "list failed"),
                       .uploadedButUnverified(slot: 4, reason: "list failed"))
    }

    func testEvaluateCatalogMatchesActiveSlotAndCrc() {
        let catalog = makeCatalog(activeSlot: 4, slots: [(4, true, 0x1234_5678), (0, false, 0)])
        XCTAssertEqual(ThemeOneTapSequencer.evaluateCatalog(catalog,
                                                            uploadedSlot: 4,
                                                            expectedCrc: 0x1234_5678,
                                                            label: "T"),
                       .success(slot: 4, label: "T"))
        let wrongActive = makeCatalog(activeSlot: 0, slots: [(4, true, 0x1234_5678), (0, false, 0)])
        XCTAssertEqual(ThemeOneTapSequencer.evaluateCatalog(wrongActive,
                                                            uploadedSlot: 4,
                                                            expectedCrc: 0x1234_5678,
                                                            label: "T"),
                       .uploadedButUnverified(slot: 4,
                                              reason: "上传后目录核验不一致 (激活 #0, 期望 #4)"))
        let wrongCrc = makeCatalog(activeSlot: 4, slots: [(4, true, 0xAAAA_BBBB)])
        XCTAssertEqual(ThemeOneTapSequencer.evaluateCatalog(wrongCrc,
                                                            uploadedSlot: 4,
                                                            expectedCrc: 0x1234_5678,
                                                            label: "T"),
                       .uploadedButUnverified(slot: 4,
                                              reason: "上传后目录核验不一致 (槽位 #4 的 CRC 与已上传包不一致)"))
    }

    private func makeCatalog(activeSlot: Int,
                             slots: [(slot: Int, used: Bool, crc: UInt32)]) -> MthClient.Catalog {
        let infos = (0..<8).map { index -> MthClient.SlotInfo in
            if let match = slots.first(where: { $0.slot == index }) {
                return MthClient.SlotInfo(slot: index, used: match.used, flags: 0, size: 100,
                                          crc32: match.crc, slug: "s\(index)", title: "t\(index)")
            }
            return MthClient.SlotInfo(slot: index, used: false, flags: 0, size: 0,
                                      crc32: 0, slug: "", title: "slot_\(index)")
        }
        return MthClient.Catalog(activeSlot: activeSlot, activeState: 0, seq: 12,
                                 maxThemeBytes: 1_048_576, slots: infos)
    }

    // MARK: - MthClient execution against FakeRpcChannel

    func testOneTapRunsBuiltinSelectUploadSelectRefreshSequence() throws {
        let channel = FakeRpcChannel()
        channel.activeSlot = 3
        channel.assignedSlot = 5
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()

        let result = client.enableOneTap(package: package, data: data)

        XCTAssertEqual(result.outcome, .success(slot: 5, label: "One Tap Theme (onetap_theme)"))
        XCTAssertEqual(channel.selectedSlots, [MthClient.builtinSlot, 5])
        XCTAssertEqual(channel.installedSlot, 5)
        XCTAssertEqual(channel.activeSlot, 5)
        XCTAssertEqual(result.catalog?.activeSlot, 5)
        // Select builtin must happen before first upload begin; select uploaded after commit.
        let firstBuiltinSelect = channel.calls.firstIndex(of: MthClient.Op.select.rawValue)
        let begin = channel.calls.firstIndex(of: MthClient.Op.begin.rawValue)
        let commit = channel.calls.firstIndex(of: MthClient.Op.commit.rawValue)
        let lastSelect = channel.calls.lastIndex(of: MthClient.Op.select.rawValue)
        XCTAssertNotNil(firstBuiltinSelect)
        XCTAssertNotNil(begin)
        XCTAssertNotNil(commit)
        XCTAssertNotNil(lastSelect)
        XCTAssertLessThan(firstBuiltinSelect!, begin!)
        XCTAssertLessThan(begin!, commit!)
        XCTAssertLessThan(commit!, lastSelect!)
        // autoActivate=false paths: BEGIN slot byte stays 0
        XCTAssertEqual(channel.beginSlot, 0)
    }

    func testOneTapSkipsBuiltinSelectWhenAlreadyOnBuiltin() throws {
        let channel = FakeRpcChannel()
        channel.activeSlot = MthClient.builtinSlot
        channel.assignedSlot = 2
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()

        let result = client.enableOneTap(package: package, data: data)

        XCTAssertEqual(result.outcome, .success(slot: 2, label: "One Tap Theme (onetap_theme)"))
        XCTAssertEqual(channel.selectedSlots, [2], "已在内置主题时不应重复 select 255")
    }

    func testOneTapUploadFailureIsPlainFailureNotUploadedWarning() throws {
        let channel = FakeRpcChannel()
        channel.beginStatus = MthStatus.full.rawValue
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()

        let result = client.enableOneTap(package: package, data: data)

        guard case .failure(let step, let reason) = result.outcome else {
            return XCTFail("expected plain failure, got \(result.outcome)")
        }
        XCTAssertEqual(step, .upload)
        XCTAssertTrue(reason.contains("槽位已满"), reason)
        XCTAssertFalse(result.outcome.uploadedButUnverified)
    }

    func testOneTapSelectFailAfterUploadReportsUploadedButUnverified() throws {
        let channel = FakeRpcChannel()
        channel.activeSlot = 1
        channel.assignedSlot = 4
        channel.failSelectForSlot = 4
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()

        let result = client.enableOneTap(package: package, data: data)

        guard case .uploadedButUnverified(let slot, let reason) = result.outcome else {
            return XCTFail("expected uploadedButUnverified, got \(result.outcome)")
        }
        XCTAssertEqual(slot, 4)
        XCTAssertTrue(reason.contains("已上传到槽位 #4"), reason)
        XCTAssertFalse(result.outcome.isSuccess)
    }

    func testOneTapFinalCatalogMismatchReportsUploadedButUnverified() throws {
        let channel = FakeRpcChannel()
        channel.activeSlot = 1
        channel.assignedSlot = 4
        channel.ignoreSelectSlotChange = true
        let client = MthClient(channel: channel)
        let (package, data) = try syntheticTheme()

        let result = client.enableOneTap(package: package, data: data)

        guard case .uploadedButUnverified(let slot, let reason) = result.outcome else {
            return XCTFail("expected uploadedButUnverified, got \(result.outcome)")
        }
        XCTAssertEqual(slot, 4)
        XCTAssertTrue(reason.contains("核验不一致"), reason)
        XCTAssertEqual(result.catalog?.activeSlot, 1)
    }
}

import XCTest
@testable import MiOSFlasherCore

final class OperationJournalTests: XCTestCase {
    private func themeJournal(phase: OperationJournal.Phase,
                              baselineDigest: String? = nil,
                              baselineActive: Int? = nil) -> OperationJournal {
        var journal = OperationJournal(
            kind: .themeUpload, host: "192.168.1.1", port: 16868,
            packageLabel: "demo", packageSource: "staged:theme.ntm",
            slug: "demo", totalBytes: 1000, crc32: 0xDEADBEEF,
            baselineActiveSlot: baselineActive, baselineSlotDigest: baselineDigest)
        journal.enter(phase)
        return journal
    }

    func testThemeCompletedWhenWrittenAndActive() {
        let journal = themeJournal(phase: .activating, baselineActive: 255)
        let snapshot = OperationRecoverySnapshot(
            identityMatches: true, catalogActiveSlot: 2,
            catalogSlots: [.init(slot: 2, used: true, size: 1000, crc32: 0xDEADBEEF, slug: "demo")])
        XCTAssertEqual(OperationRecovery.decide(journal: journal, snapshot: snapshot, catalogReadable: true),
                       .themeCompleted(slot: 2))
    }

    func testThemePendingActivate() {
        let journal = themeJournal(phase: .committing, baselineActive: 255)
        let snapshot = OperationRecoverySnapshot(
            identityMatches: true, catalogActiveSlot: 255,
            catalogSlots: [.init(slot: 2, used: true, size: 1000, crc32: 0xDEADBEEF, slug: "demo")])
        XCTAssertEqual(OperationRecovery.decide(journal: journal, snapshot: snapshot, catalogReadable: true),
                       .themeUploadedPendingActivate(slot: 2))
    }

    func testPreExistingSlotDoesNotProveWrite() {
        let digest = OperationJournal.slotDigest([(slot: 2, used: true, size: 1000, crc32: 0xDEADBEEF, slug: "demo")])
        let journal = themeJournal(phase: .committing, baselineDigest: digest, baselineActive: 255)
        let snapshot = OperationRecoverySnapshot(
            identityMatches: true, catalogActiveSlot: 255,
            catalogSlots: [.init(slot: 2, used: true, size: 1000, crc32: 0xDEADBEEF, slug: "demo")])
        if case .unknown = OperationRecovery.decide(journal: journal, snapshot: snapshot, catalogReadable: true) {
        } else {
            XCTFail("pre-existing identical slot must not prove the write")
        }
    }

    func testThemeNotWrittenBeforeCommit() {
        let journal = themeJournal(phase: .uploading)
        let snapshot = OperationRecoverySnapshot(identityMatches: true, catalogActiveSlot: 255, catalogSlots: [])
        XCTAssertEqual(OperationRecovery.decide(journal: journal, snapshot: snapshot, catalogReadable: true),
                       .themeNotWritten)
    }

    func testCatalogUnreadableIsUnknown() {
        let journal = themeJournal(phase: .committing)
        let decision = OperationRecovery.decide(journal: journal, snapshot: .init(), catalogReadable: false)
        if case .unknown = decision {} else { XCTFail("unreadable catalog must be unknown") }
        XCTAssertFalse(decision.mayAutoWrite)
    }

    func testIdentityMismatchNeedsManualConfirmation() {
        var journal = themeJournal(phase: .uploading)
        journal.serialFingerprint = "abc"
        let decision = OperationRecovery.decide(
            journal: journal,
            snapshot: .init(identityMatches: false),
            catalogReadable: true)
        if case .needsManualConfirmation = decision {} else { XCTFail("identity mismatch must stop") }
    }

    func testFirmwarePhases() {
        func journal(_ phase: OperationJournal.Phase) -> OperationJournal {
            var j = OperationJournal(kind: .firmwareManual, host: "192.168.1.1", port: 16868,
                                     packageLabel: "fw", packageSource: "staged:fw.bin",
                                     totalBytes: 4096, md5Hex: "00")
            j.enter(phase)
            return j
        }
        let snapshot = OperationRecoverySnapshot(identityMatches: true)
        XCTAssertEqual(OperationRecovery.decide(journal: journal(.transferring), snapshot: snapshot, catalogReadable: false),
                       .firmwareMayResume)
        if case .unknown = OperationRecovery.decide(journal: journal(.crcSent), snapshot: snapshot, catalogReadable: false) {
        } else { XCTFail("crcSent must be unknown") }
        XCTAssertEqual(OperationRecovery.decide(journal: journal(.resetSent), snapshot: snapshot, catalogReadable: false),
                       .firmwareResetSentObserveOnly)
    }

    func testJournalCodableRoundTrip() throws {
        var journal = themeJournal(phase: .uploading)
        journal.progressOffset = 384
        journal.assignedSlot = 3
        let data = try JSONEncoder().encode(journal)
        let decoded = try JSONDecoder().decode(OperationJournal.self, from: data)
        XCTAssertEqual(decoded, journal)
    }
}

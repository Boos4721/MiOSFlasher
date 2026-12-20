import XCTest
@testable import MiOSFlasherCore

/// Minimal DEFLATE / ZIP fixture builders for malformed-input regression tests.
private struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private var current: UInt8 = 0
    private var bitCount = 0

    mutating func writeBit(_ bit: Int) {
        if bit != 0 { current |= UInt8(1 << bitCount) }
        bitCount += 1
        if bitCount == 8 {
            bytes.append(current)
            current = 0
            bitCount = 0
        }
    }

    mutating func writeBits(_ value: Int, _ count: Int) {
        for index in 0..<count { writeBit((value >> index) & 1) }
    }

    /// DEFLATE Huffman codes are packed MSB-first into an LSB-first bit stream.
    mutating func writeCode(_ code: Int, _ length: Int) {
        for index in stride(from: length - 1, through: 0, by: -1) {
            writeBit((code >> index) & 1)
        }
    }

    mutating func finish() -> [UInt8] {
        if bitCount > 0 {
            bytes.append(current)
            current = 0
            bitCount = 0
        }
        return bytes
    }
}

private func storedBlock(_ data: [UInt8], final: Bool) -> [UInt8] {
    precondition(data.count <= 65535)
    var out: [UInt8] = [final ? 0x01 : 0x00]
    let length = data.count
    out.append(UInt8(length & 0xFF))
    out.append(UInt8((length >> 8) & 0xFF))
    let inverse = (~length) & 0xFFFF
    out.append(UInt8(inverse & 0xFF))
    out.append(UInt8((inverse >> 8) & 0xFF))
    out.append(contentsOf: data)
    return out
}

private struct ZipFixtureEntry {
    let name: String
    let method: UInt16
    let payload: [UInt8]
    let uncompressedSize: Int
    let crc32: UInt32
}

private func makeZip(_ entries: [ZipFixtureEntry]) -> [UInt8] {
    var out = [UInt8]()
    var central = [UInt8]()
    func append16(_ value: Int, to target: inout [UInt8]) {
        target.append(UInt8(value & 0xFF))
        target.append(UInt8((value >> 8) & 0xFF))
    }
    func append32(_ value: Int, to target: inout [UInt8]) {
        for shift in [0, 8, 16, 24] { target.append(UInt8((value >> shift) & 0xFF)) }
    }

    for entry in entries {
        let nameBytes = Array(entry.name.utf8)
        let localOffset = out.count
        out.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
        append16(20, to: &out)
        append16(0, to: &out)
        append16(Int(entry.method), to: &out)
        append16(0, to: &out)
        append16(0, to: &out)
        append32(Int(entry.crc32), to: &out)
        append32(entry.payload.count, to: &out)
        append32(entry.uncompressedSize, to: &out)
        append16(nameBytes.count, to: &out)
        append16(0, to: &out)
        out.append(contentsOf: nameBytes)
        out.append(contentsOf: entry.payload)

        central.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
        append16(20, to: &central)
        append16(20, to: &central)
        append16(0, to: &central)
        append16(Int(entry.method), to: &central)
        append16(0, to: &central)
        append16(0, to: &central)
        append32(Int(entry.crc32), to: &central)
        append32(entry.payload.count, to: &central)
        append32(entry.uncompressedSize, to: &central)
        append16(nameBytes.count, to: &central)
        append16(0, to: &central)
        append16(0, to: &central)
        append16(0, to: &central)
        append16(0, to: &central)
        append32(0, to: &central)
        append32(localOffset, to: &central)
        central.append(contentsOf: nameBytes)
    }

    let centralOffset = out.count
    out.append(contentsOf: central)
    out.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
    append16(0, to: &out)
    append16(0, to: &out)
    append16(entries.count, to: &out)
    append16(entries.count, to: &out)
    append32(central.count, to: &out)
    append32(centralOffset, to: &out)
    append16(0, to: &out)
    return out
}

final class InflateZipTests: XCTestCase {
    private func fixedBlock(_ body: (inout BitWriter) -> Void) -> [UInt8] {
        var writer = BitWriter()
        writer.writeBit(1)      // BFINAL
        writer.writeBits(1, 2)  // BTYPE = fixed Huffman
        body(&writer)
        return writer.finish()
    }

    // MARK: - Inflate limits and malformed streams

    func testStoredBlockBoundaryAndLimit() throws {
        let stream = storedBlock([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], final: true)
        XCTAssertEqual(try Inflate.decompress(stream, expectedSize: 10, maxOutput: 10), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        XCTAssertThrowsError(try Inflate.decompress(stream, expectedSize: 10, maxOutput: 9)) { error in
            guard case Inflate.Failure.outputLimitExceeded = error else {
                return XCTFail("expected outputLimitExceeded, got \(error)")
            }
        }
    }

    func testLiteralOutputLimit() throws {
        // Fixed Huffman literal 'A' (symbol 65 → 8-bit code 0x30 + 65), then EOB.
        let stream = fixedBlock { writer in
            writer.writeCode(0x30 + 65, 8)
            writer.writeCode(0, 7)
        }
        XCTAssertEqual(try Inflate.decompress(stream, maxOutput: 1), Array("A".utf8))
        XCTAssertThrowsError(try Inflate.decompress(stream, maxOutput: 0)) { error in
            guard case Inflate.Failure.outputLimitExceeded = error else {
                return XCTFail("expected outputLimitExceeded, got \(error)")
            }
        }
    }

    func testBackReferenceOutputLimit() throws {
        // 'A' + length 3 (symbol 257) at distance 1 (symbol 0) + EOB.
        let stream = fixedBlock { writer in
            writer.writeCode(0x30 + 65, 8)
            writer.writeCode(1, 7)
            writer.writeCode(0, 5)
            writer.writeCode(0, 7)
        }
        XCTAssertEqual(try Inflate.decompress(stream, maxOutput: 4), Array("AAAA".utf8))
        XCTAssertThrowsError(try Inflate.decompress(stream, maxOutput: 3)) { error in
            guard case Inflate.Failure.outputLimitExceeded = error else {
                return XCTFail("expected outputLimitExceeded, got \(error)")
            }
        }
    }

    func testDecompressionBombStopsAtLimit() {
        var stream = [UInt8]()
        let zeros = [UInt8](repeating: 0, count: 65535)
        stream.append(contentsOf: storedBlock(zeros, final: false))
        stream.append(contentsOf: storedBlock(zeros, final: false))
        stream.append(contentsOf: storedBlock([UInt8](repeating: 0, count: 1024), final: true))
        XCTAssertThrowsError(try Inflate.decompress(stream, expectedSize: 128, maxOutput: 128)) { error in
            guard case Inflate.Failure.outputLimitExceeded = error else {
                return XCTFail("expected outputLimitExceeded, got \(error)")
            }
        }
        // Sanity: the stream itself is valid when the limit is high enough.
        XCTAssertEqual(try? Inflate.decompress(stream).count, 65535 * 2 + 1024)
    }

    func testZipBombDeclaredSmallInflatesBeyondLimit() throws {
        var stream = [UInt8]()
        let zeros = [UInt8](repeating: 0, count: 65535)
        stream.append(contentsOf: storedBlock(zeros, final: false))
        stream.append(contentsOf: storedBlock([UInt8](repeating: 0, count: 4096), final: true))
        let zip = makeZip([ZipFixtureEntry(name: "bomb.bin",
                                           method: 8,
                                           payload: stream,
                                           uncompressedSize: 64,
                                           crc32: 0)])
        let archive = try ZipArchive(zip)
        let entry = try XCTUnwrap(archive.entry(named: "bomb.bin"))
        XCTAssertThrowsError(try archive.extract(entry, maxOutput: 1024)) { error in
            guard case Inflate.Failure.outputLimitExceeded = error else {
                return XCTFail("expected outputLimitExceeded, got \(error)")
            }
        }
    }

    func testTruncatedStreamsThrow() {
        XCTAssertThrowsError(try Inflate.decompress([])) { error in
            guard case Inflate.Failure.truncated = error else {
                return XCTFail("expected truncated, got \(error)")
            }
        }
        // Stored block declares 10 bytes but provides none.
        XCTAssertThrowsError(try Inflate.decompress([0x01, 0x0A, 0x00, 0xF5, 0xFF])) { error in
            guard case Inflate.Failure.truncated = error else {
                return XCTFail("expected truncated, got \(error)")
            }
        }
        // Truncated in the middle of a fixed-Huffman code.
        XCTAssertThrowsError(try Inflate.decompress([0x07]))
    }

    func testInvalidBlockTypeThrows() {
        // BFINAL=0, BTYPE=3 → 0b0000_0110
        XCTAssertThrowsError(try Inflate.decompress([0x06])) { error in
            guard case Inflate.Failure.invalidBlockType = error else {
                return XCTFail("expected invalidBlockType, got \(error)")
            }
        }
    }

    func testInvalidBackReferenceDistanceThrows() {
        // Length symbol 257 (length 3) with distance symbol 0 (distance 1) on empty output.
        let stream = fixedBlock { writer in
            writer.writeCode(1, 7)
            writer.writeCode(0, 5)
            writer.writeCode(0, 7)
        }
        XCTAssertThrowsError(try Inflate.decompress(stream)) { error in
            guard case Inflate.Failure.invalidDistance = error else {
                return XCTFail("expected invalidDistance, got \(error)")
            }
        }
    }

    // MARK: - ZipArchive CRC32 and validation

    func testZipExtractVerifiesCRC32() throws {
        let payload = Array("hello-zip".utf8)
        let good = makeZip([ZipFixtureEntry(name: "ok.bin",
                                            method: 0,
                                            payload: payload,
                                            uncompressedSize: payload.count,
                                            crc32: CRC32.checksum(payload))])
        let goodArchive = try ZipArchive(good)
        let goodEntry = try XCTUnwrap(goodArchive.entry(named: "ok.bin"))
        XCTAssertEqual(try goodArchive.extract(goodEntry), payload)

        let bad = makeZip([ZipFixtureEntry(name: "bad.bin",
                                           method: 0,
                                           payload: payload,
                                           uncompressedSize: payload.count,
                                           crc32: CRC32.checksum(payload) ^ 0x0000_0001)])
        let badArchive = try ZipArchive(bad)
        let badEntry = try XCTUnwrap(badArchive.entry(named: "bad.bin"))
        XCTAssertThrowsError(try badArchive.extract(badEntry)) { error in
            guard case ZipArchive.Failure.crcMismatch(let name) = error else {
                return XCTFail("expected crcMismatch, got \(error)")
            }
            XCTAssertEqual(name, "bad.bin")
        }
    }

    func testZipRejectsNonArchiveAndMalformedDirectory() throws {
        XCTAssertThrowsError(try ZipArchive([UInt8](repeating: 0, count: 32))) { error in
            guard case ZipArchive.Failure.notAZip = error else {
                return XCTFail("expected notAZip, got \(error)")
            }
        }
        var zip = makeZip([ZipFixtureEntry(name: "a.bin",
                                           method: 0,
                                           payload: [1, 2, 3],
                                           uncompressedSize: 3,
                                           crc32: CRC32.checksum([1, 2, 3]))])
        // Inflate the central-directory name length so it points past EOF.
        let eocd = zip.count - 22
        let directoryOffset = Int(zip.u32le(at: eocd + 16))
        zip[directoryOffset + 28] = 0xFF
        zip[directoryOffset + 29] = 0x7F
        XCTAssertThrowsError(try ZipArchive(zip)) { error in
            guard case ZipArchive.Failure.notAZip = error else {
                return XCTFail("expected notAZip, got \(error)")
            }
        }
    }
}

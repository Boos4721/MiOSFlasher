import XCTest
@testable import MiOSFlasherCore

final class HashConsistencyTests: XCTestCase {
    private func pseudoRandom(_ count: Int, seed: UInt64 = 0x9E37_79B9_7F4A_7C15) -> [UInt8] {
        var state = seed
        var out = [UInt8]()
        out.reserveCapacity(count)
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            out.append(UInt8((state >> 32) & 0xFF))
        }
        return out
    }

    /// CryptoKit (when available) and the pure Swift fallback must agree for
    /// every padding boundary (empty, sub-block, exact block, multi-block).
    func testCryptoKitMatchesPureSwiftPath() {
        let lengths = [0, 1, 2, 3, 31, 55, 56, 57, 63, 64, 65, 119, 120, 127, 128, 129, 255, 256, 1000, 4096]
        for length in lengths {
            let data = pseudoRandom(length, seed: UInt64(length) &+ 17)
            XCTAssertEqual(MD5Hash.hash(data), MD5Hash.pureSwiftHash(data), "MD5 mismatch at length \(length)")
            XCTAssertEqual(SHA1Hash.hash(data), SHA1Hash.pureSwiftHash(data), "SHA1 mismatch at length \(length)")
            XCTAssertEqual(SHA256Hash.hash(data), SHA256Hash.pureSwiftHash(data), "SHA256 mismatch at length \(length)")
        }
    }

    func testPureSwiftPathKnownVectors() {
        let abc = Array("abc".utf8)
        XCTAssertEqual(Hex.encode(MD5Hash.pureSwiftHash([])), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(Hex.encode(MD5Hash.pureSwiftHash(abc)), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(Hex.encode(SHA1Hash.pureSwiftHash(abc)), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(Hex.encode(SHA256Hash.pureSwiftHash([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(Hex.encode(SHA256Hash.pureSwiftHash(abc)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testMultiBlockKnownVectors() {
        // 448-bit message boundary (56 bytes) and 512-bit block boundary (64 bytes).
        let fiftySix = Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)
        XCTAssertEqual(Hex.encode(SHA256Hash.hash(fiftySix)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(Hex.encode(SHA256Hash.pureSwiftHash(fiftySix)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        let millionA = [UInt8](repeating: UInt8(ascii: "a"), count: 1_000_000)
        let expectedMD5 = "7707d6ae4e027c70eea2a935c2296f21"
        XCTAssertEqual(Hex.encode(MD5Hash.hash(millionA)), expectedMD5)
        XCTAssertEqual(Hex.encode(MD5Hash.pureSwiftHash(millionA)), expectedMD5)
    }
}

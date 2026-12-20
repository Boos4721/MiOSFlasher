import XCTest
import CoreImage
@testable import MiOSFlasherCore

final class ThemeQRCodeDecoderTests: XCTestCase {
    private func qrPNG(payload: String) -> Data {
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let image = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        let cg = context.createCGImage(image, from: image.extent)!
        let mutable = NSMutableData()
        let dest = CGImageDestinationCreateWithData(mutable, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        return mutable as Data
    }

    private func blankPNG() -> Data {
        let context = CIContext()
        let image = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
        let cg = context.createCGImage(image, from: image.extent)!
        let mutable = NSMutableData()
        let dest = CGImageDestinationCreateWithData(mutable, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        return mutable as Data
    }

    func testDecodesThemeShareQRFromPhoto() {
        let link = ThemeShareLink.make(urlString: "https://files.catbox.moe/abc123.ntm",
                                       sha256: String(repeating: "a", count: 64),
                                       name: "pure_minimal")!
        let png = qrPNG(payload: link)
        XCTAssertEqual(ThemeQRCodeDecoder.qrPayloads(imageData: png), [link])
        XCTAssertEqual(ThemeQRCodeDecoder.themeLinkPayload(imageData: png), link)
        XCTAssertEqual(ThemeQRCodeDecoder.decodePhoto(imageData: png), .themeLink(link))
    }

    func testNonThemeQRIsRejectedWithDistinctOutcome() {
        let png = qrPNG(payload: "https://example.com/not-a-theme")
        XCTAssertEqual(ThemeQRCodeDecoder.decodePhoto(imageData: png), .notThemeLink)
        XCTAssertNil(ThemeQRCodeDecoder.themeLinkPayload(imageData: png))
    }

    func testBlankImageHasNoQRCode() {
        XCTAssertEqual(ThemeQRCodeDecoder.decodePhoto(imageData: blankPNG()), .noQRCode)
        XCTAssertEqual(ThemeQRCodeDecoder.decodePhoto(imageData: Data([0x00, 0x01])), .noQRCode)
    }
}

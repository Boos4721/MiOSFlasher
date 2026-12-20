import Foundation
#if canImport(Vision)
import Vision
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif

/// Decodes QR codes from still images (photo-library picks) so a saved
/// theme-share QR card can be imported without the camera. Pure decoding:
/// no networking, no persistence — the payload still goes through the
/// same `ThemeShareLink` parsing + SHA-256 verification as a camera scan.
public enum ThemeQRCodeDecoder {
    /// All QR payloads found in the image data (empty when none / undecodable).
    public static func qrPayloads(imageData: Data) -> [String] {
        #if canImport(Vision) && canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return []
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).compactMap { $0.payloadStringValue }
        #else
        return []
        #endif
    }

    /// First payload that parses as a `miosflasher://theme` share link.
    public static func themeLinkPayload(imageData: Data) -> String? {
        qrPayloads(imageData: imageData).first { payload in
            if case .success = ThemeShareLink.parsePayload(payload) { return true }
            return false
        }
    }

    public enum PhotoDecodeOutcome: Equatable, Sendable {
        /// A theme share link ready for the standard import flow.
        case themeLink(String)
        /// QR codes were found but none is a theme share link.
        case notThemeLink
        /// No QR code could be decoded from the image.
        case noQRCode
    }

    public static func decodePhoto(imageData: Data) -> PhotoDecodeOutcome {
        let payloads = qrPayloads(imageData: imageData)
        guard !payloads.isEmpty else { return .noQRCode }
        for payload in payloads {
            if case .success = ThemeShareLink.parsePayload(payload) {
                return .themeLink(payload)
            }
        }
        return .notThemeLink
    }
}

import CoreImage.CIFilterBuiltins
import ImageIO
import SwiftUI

enum InvitationQR {
    static func image(_ code: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let quietZone = output.extent.insetBy(dx: -4, dy: -4)
        let image = output.composited(over: CIImage(color: .white)).cropped(to: quietZone)
            .transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        return CIContext().createCGImage(image, from: image.extent)
    }

    @concurrent static func readImage(_ data: Data) async -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 3072
              ] as CFDictionary) else { return nil }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let features = detector?.features(in: CIImage(cgImage: image)) as? [CIQRCodeFeature]
        return features?.compactMap(\.messageString).first { isPairingInvitation(value: $0) }
    }
}

struct InvitationCodeView: View {
    let code: String
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 280)
                    .accessibilityElement().accessibilityLabel("Pairing QR code")
            } else if failed {
                Text("Couldn’t display this code. Use Copy invitation.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView("Preparing QR code…")
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: code) {
            image = InvitationQR.image(code)
            failed = image == nil
        }
    }
}

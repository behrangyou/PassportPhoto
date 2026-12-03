import UIKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins

enum PhotoError: LocalizedError {
    case noImage, noFace, segmentationFailed, renderFailed

    var errorDescription: String? {
        switch self {
        case .noImage: return "Could not read the image."
        case .noFace: return "No face found in the photo. Please retake it."
        case .segmentationFailed: return "Could not remove the background."
        case .renderFailed: return "Could not create the final image."
        }
    }
}

enum PhotoProcessor {

    // 600 dpi  →  1 mm = 23.622 px
    static let dpi: CGFloat = 600
    static func px(_ mm: CGFloat) -> CGFloat { (mm / 25.4 * dpi).rounded() }

    static let photoSize = CGSize(width: px(35), height: px(45))   // 827 x 1063
    static let sheetSize = CGSize(width: px(150), height: px(200)) // 3543 x 4724 (15 x 20 cm)

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: 1. Single 35x45 photo

    static func makePassportPhoto(from original: UIImage) throws -> UIImage {
        guard let cg = original.normalized().cgImage else { throw PhotoError.noImage }
        let input = CIImage(cgImage: cg)
        let extent = input.extent

        // --- face position (Core Image coords: origin bottom-left) ---
        let faceRect = try detectFace(in: cg)

        // --- background → white ---
        let onWhite = try replaceBackgroundWithWhite(input)

        // --- crop rectangle so that head = 75 % of photo height ---
        // Vision's face box runs roughly from chin to forehead; extend up for hair.
        let chin = faceRect.minY
        let crown = faceRect.maxY + 0.25 * faceRect.height
        let headHeight = crown - chin
        let cropH = headHeight / 0.75
        let cropW = cropH * 35.0 / 45.0
        let cropMaxY = crown + 0.10 * cropH            // 10 % space above the head
        let crop = CGRect(x: faceRect.midX - cropW / 2,
                          y: cropMaxY - cropH,
                          width: cropW, height: cropH)

        // Anything outside the original picture becomes white
        let whiteInfinite = CIImage(color: .white)
        let canvas = onWhite.composited(over: whiteInfinite)
        _ = extent

        let cropped = canvas
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))

        // --- scale to exactly 35x45 mm @ 600 dpi ---
        let scaleY = photoSize.height / crop.height
        let scaleX = photoSize.width / crop.width
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = cropped
        lanczos.scale = Float(scaleY)
        lanczos.aspectRatio = Float(scaleX / scaleY)
        guard let scaled = lanczos.outputImage else { throw PhotoError.renderFailed }

        let outRect = CGRect(origin: .zero, size: photoSize)
        guard let out = context.createCGImage(scaled, from: outRect,
                                              format: .RGBA8,
                                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            throw PhotoError.renderFailed
        }
        return UIImage(cgImage: out, scale: 1, orientation: .up)
    }

    // MARK: Face detection

    private static func detectFace(in cg: CGImage) throws -> CGRect {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        try handler.perform([request])
        guard let faces = request.results, !faces.isEmpty else { throw PhotoError.noFace }
        // take the biggest face
        let best = faces.max { $0.boundingBox.height < $1.boundingBox.height }!
        return VNImageRectForNormalizedRect(best.boundingBox, cg.width, cg.height)
    }

    // MARK: Background removal (person segmentation → white)

    private static func replaceBackgroundWithWhite(_ image: CIImage) throws -> CIImage {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try handler.perform([request])
        guard let maskBuffer = request.results?.first?.pixelBuffer else {
            throw PhotoError.segmentationFailed
        }

        var mask = CIImage(cvPixelBuffer: maskBuffer)
        mask = mask.transformed(by: CGAffineTransform(
            scaleX: image.extent.width / mask.extent.width,
            y: image.extent.height / mask.extent.height))

        // Slightly soften the cut-out edge so it doesn't look jagged
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = mask.clampedToExtent()
        blur.radius = 1.5
        let softMask = (blur.outputImage ?? mask).cropped(to: image.extent)

        let white = CIImage(color: .white).cropped(to: image.extent)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = image
        blend.backgroundImage = white
        blend.maskImage = softMask
        guard let result = blend.outputImage else { throw PhotoError.segmentationFailed }
        return result.cropped(to: image.extent)
    }

    // MARK: 2. Print sheet 15 x 20 cm with as many 35x45 photos as fit

    static func makePrintSheet(from photo: UIImage, gapMM: CGFloat = 2) -> UIImage {
        let gap = px(gapMM)
        let pw = photoSize.width
        let ph = photoSize.height

        let cols = max(1, Int((sheetSize.width + gap) / (pw + gap)))
        let rows = max(1, Int((sheetSize.height + gap) / (ph + gap)))

        let totalW = CGFloat(cols) * pw + CGFloat(cols - 1) * gap
        let totalH = CGFloat(rows) * ph + CGFloat(rows - 1) * gap
        let startX = (sheetSize.width - totalW) / 2
        let startY = (sheetSize.height - totalH) / 2

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: sheetSize, format: format)

        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: sheetSize))

            for r in 0..<rows {
                for c in 0..<cols {
                    let rect = CGRect(x: startX + CGFloat(c) * (pw + gap),
                                      y: startY + CGFloat(r) * (ph + gap),
                                      width: pw, height: ph)
                    photo.draw(in: rect)
                    // thin cutting guide
                    UIColor(white: 0.8, alpha: 1).setStroke()
                    let border = UIBezierPath(rect: rect)
                    border.lineWidth = 2
                    border.stroke()
                }
            }
        }
    }
}

// MARK: - Helpers

extension UIImage {
    /// Bakes the EXIF orientation into the pixels so Vision/CoreImage see an upright image.
    func normalized() -> UIImage {
        if imageOrientation == .up { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

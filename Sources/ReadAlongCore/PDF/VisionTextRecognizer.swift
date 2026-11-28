import Foundation
import CoreGraphics
import Vision

/// Thin wrapper over Apple's offline Vision OCR framework.
/// Invoked exclusively on table-of-contents pages during import, never for full-document OCR.
public enum VisionTextRecognizer {
    public static func recognizePage(
        pdfURL: URL,
        pageIndex: Int,
        maxDimension: Double = 2600,
        languages: [String] = ["en-US"]
    ) async throws -> [TextLine] {
        try await Task.detached(priority: .userInitiated) {
            guard let document = CGPDFDocument(pdfURL as CFURL),
                  let page = document.page(at: pageIndex + 1) else {
                throw ReadAlongError.pdfUnreadable(pdfURL.path)
            }
            let box = page.getBoxRect(.cropBox)
            let pageWidth = Double(box.width), pageHeight = Double(box.height)
            guard pageWidth > 0, pageHeight > 0, pageWidth.isFinite, pageHeight.isFinite else {
                return []
            }
            let scale = maxDimension / max(pageWidth, pageHeight)
            let width = max(1, Int((pageWidth * scale).rounded()))
            let height = max(1, Int((pageHeight * scale).rounded()))
            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw ReadAlongError.ioFailed("Unable to allocate bitmap context for page \(pageIndex + 1)")
            }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.origin.x, y: -box.origin.y)
            context.drawPDFPage(page)
            guard let image = context.makeImage() else {
                throw ReadAlongError.ioFailed("Unable to render page \(pageIndex + 1)")
            }

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = languages
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            return (request.results ?? []).compactMap { observation -> TextLine? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let normalized = observation.boundingBox
                return TextLine(
                    text: text,
                    page: pageIndex + 1,
                    x: normalized.minX * pageWidth,
                    top: (1 - normalized.maxY) * pageHeight,
                    size: normalized.height * pageHeight,
                    pageHeight: pageHeight,
                    width: normalized.width * pageWidth
                )
            }
        }.value
    }
}

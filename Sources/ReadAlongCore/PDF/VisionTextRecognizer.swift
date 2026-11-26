import Foundation
import CoreGraphics
import Vision

/// 用系统 Vision 识别一页 PDF 上的文字行。
/// 只在目录页上调用（导入时一次），绝不用于全文。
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
            let scale = maxDimension / max(pageWidth, pageHeight)
            let width = Int((pageWidth * scale).rounded())
            let height = Int((pageHeight * scale).rounded())
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw ReadAlongError.ioFailed("无法为第 \(pageIndex + 1) 页创建图像")
            }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.origin.x, y: -box.origin.y)
            context.drawPDFPage(page)
            guard let image = context.makeImage() else {
                throw ReadAlongError.ioFailed("无法渲染第 \(pageIndex + 1) 页")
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

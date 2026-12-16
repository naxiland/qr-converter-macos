import Foundation
import AppKit
import Vision
import CoreImage

/// 一条识别结果
struct ScanItem: Identifiable, Equatable {
    let id = UUID()
    let payload: String
    let symbology: String
    let sourceName: String
    /// 来源文件路径（从剪贴板或拖入的裸图时为空）
    var sourceURL: URL? = nil
}

enum QRDecoder {

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: - 对外入口

    static func decode(image: NSImage, name: String) -> [ScanItem] {
        guard var cg = cgImage(from: image) else { return [] }

        // 超大图先缩到合理尺寸，保证速度；小图先放大，保证细节
        if cg.width > 3200 || cg.height > 3200 {
            cg = resized(cg, maxSide: 3200) ?? cg
        }

        var results = decodeOnce(cg, name: name)
        if results.isEmpty { results = decodeOnce(inverted(cg) ?? cg, name: name) }
        if results.isEmpty { results = decodeOnce(upscaled(cg, factor: 2) ?? cg, name: name) }
        if results.isEmpty { results = decodeOnce(inverted(upscaled(cg, factor: 2) ?? cg) ?? cg, name: name) }
        return results
    }

    static func decode(fileURL: URL) -> [ScanItem] {
        guard let image = NSImage(contentsOf: fileURL) else { return [] }
        return decode(image: image, name: fileURL.lastPathComponent)
            .map { ScanItem(payload: $0.payload, symbology: $0.symbology,
                            sourceName: $0.sourceName, sourceURL: fileURL) }
    }

    /// PDF 逐页渲染成位图，供多页文档里的二维码识别
    static func renderPDFPages(url: URL) -> [(Int, NSImage)] {
        guard let doc = CGPDFDocument(url as CFURL) else { return [] }
        var pages: [(Int, NSImage)] = []
        let scale: CGFloat = 2.5
        for i in 1...max(doc.numberOfPages, 1) {
            guard doc.numberOfPages > 0, let page = doc.page(at: i) else { continue }
            let box = page.getBoxRect(.mediaBox)
            guard box.width > 0, box.height > 0 else { continue }
            let w = Int(box.width * scale), h = Int(box.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.drawPDFPage(page)
            if let cg = ctx.makeImage() {
                pages.append((i, NSImage(cgImage: cg, size: NSSize(width: w, height: h))))
            }
        }
        return pages
    }

    // MARK: - Vision

    private static func decodeOnce(_ cgImage: CGImage, name: String) -> [ScanItem] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        if #available(macOS 14.0, *) {
            request.coalesceCompositeSymbologies = true
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        let observations = (request.results ?? []).compactMap { obs -> (VNBarcodeObservation, String)? in
            guard let text = obs.payloadStringValue, !text.isEmpty else { return nil }
            return (obs, text)
        }

        // 按从上到下、从左到右排序，符合人看图的直觉
        let sorted = observations.sorted { a, b in
            if abs(a.0.boundingBox.maxY - b.0.boundingBox.maxY) > 0.05 {
                return a.0.boundingBox.maxY > b.0.boundingBox.maxY
            }
            return a.0.boundingBox.minX < b.0.boundingBox.minX
        }

        var seen = Set<String>()
        var items: [ScanItem] = []
        for (obs, text) in sorted where !seen.contains(text) {
            seen.insert(text)
            items.append(ScanItem(payload: text,
                                  symbology: obs.symbology.rawValue,
                                  sourceName: name))
        }
        return items
    }

    // MARK: - 图像工具

    private static func cgImage(from image: NSImage) -> CGImage? {
        var rect = CGRect(origin: .zero, size: image.size)
        if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) { return cg }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.cgImage
    }

    private static func inverted(_ image: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorInvert") else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: ci.extent)
    }

    private static func upscaled(_ image: CGImage, factor: CGFloat) -> CGImage? {
        let w = Int(CGFloat(image.width) * factor)
        let h = Int(CGFloat(image.height) * factor)
        guard w > 0, h > 0, w < 12000, h < 12000 else { return nil }
        guard let ctx = CGContext(data: nil,
                                  width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func resized(_ image: CGImage, maxSide: CGFloat) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let scale = maxSide / max(w, h)
        let nw = Int(w * scale), nh = Int(h * scale)
        guard nw > 0, nh > 0 else { return nil }
        guard let ctx = CGContext(data: nil,
                                  width: nw, height: nh,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage()
    }
}

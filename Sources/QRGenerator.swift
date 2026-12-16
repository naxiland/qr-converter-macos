import Foundation
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// 字符串 → 二维码
///
/// 纠错级别固定用最高档（H，约 30% 容错），保证生成出来的码足够稳。
/// 只有内容长到 H 装不下时，才自动往下降级，确保「任何输入都能生成」，
/// 而不是丢一个错误让用户自己调。
enum QRGenerator {

    enum Level: String, CaseIterable {
        case low = "L", medium = "M", quartile = "Q", high = "H"
    }

    enum GenError: LocalizedError {
        case empty
        case tooLong
        case failed

        var errorDescription: String? {
            switch self {
            case .empty:
                return "先输入要生成的文字"
            case .tooLong:
                return "内容太长，超过二维码可扫范围（约 1000 字节），请精简一些"
            case .failed:
                return "生成失败，请重试"
            }
        }
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 标准要求的静区宽度（模块数）
    private static let quietZone = 4

    /// 优先使用的级别：最高容错
    private static let preferredLevel: Level = .high

    /// H 装不下时依次尝试的顺序
    private static let fallbackLevels: [Level] = [.quartile, .medium, .low]

    /// 版本上限。
    /// Vision 识别器（本机实测）无法解码版本 24 及以上的二维码，即使码本身是合法的。
    /// 为了让「生成出来一定扫得出来」，把版本卡在 23（H 级约 480 字符、L 级约 1000 字符），
    /// 超出就自动降纠错级别，而不是生成一个自己都读不了的码。
    private static let maxVersion = 23

    /// 某版本号对应的模块数（版本 1 = 21 模块，每升一版 +4）
    private static func modules(for version: Int) -> Int {
        17 + version * 4
    }

    // MARK: - 主入口

    /// 生成二维码位图
    /// - Parameters:
    ///   - text: 内容
    ///   - moduleSize: 每个模块的像素数（越大越清晰）
    static func image(text: String, moduleSize: Int = 12) throws -> NSImage {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GenError.empty
        }
        let modules = try resolveModules(text: text)
        return render(modules: modules, moduleSize: max(1, moduleSize))
    }

    /// 生成 PNG 数据（用于复制到剪贴板 / 存盘）
    static func pngData(text: String, moduleSize: Int = 12) throws -> Data {
        let img = try image(text: text, moduleSize: moduleSize)
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else {
            throw GenError.failed
        }
        return data
    }

    // MARK: - 选级别

    /// 先用最高级别；装不下或版本过大就逐级降，直到 L 还不行才报错。
    private static func resolveModules(text: String) throws -> [[Bool]] {
        for level in [preferredLevel] + fallbackLevels {
            if let m = moduleMatrix(text: text, level: level) {
                // 版本过大 Vision 读不了，继续降级换个更小的码
                let version = (m.count - 17) / 4
                if version <= maxVersion {
                    return m
                }
            }
        }
        throw GenError.tooLong
    }

    // MARK: - 取模块矩阵

    /// 用 CoreImage 算出二维码，再还原成「黑/白」模块矩阵。
    /// CIQRCodeGenerator 的输出是 (模块数 + 2) 的方阵，每边只留 1 个模块的边距，
    /// 不满足标准要求的 4 个模块静区，所以要自己按标准重画。
    private static func moduleMatrix(text: String, level: Level) -> [[Bool]]? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = level.rawValue

        guard let output = filter.outputImage else { return nil }
        let side = Int(output.extent.width.rounded())
        guard side > 2 else { return nil }

        // 逐像素读出黑白，得到 (side x side) 的点阵
        guard let cg = ciContext.createCGImage(output, from: output.extent) else { return nil }
        let w = cg.width, h = cg.height
        guard w == h, w > 2 else { return nil }

        var pixels = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &pixels,
                                  width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        // 去掉 CoreImage 自带的 1 模块边距，只留真正的码区
        let inner = w - 2
        guard inner >= 21, (inner - 17) % 4 == 0 else { return nil }

        var matrix = [[Bool]]()
        matrix.reserveCapacity(inner)
        for y in 0..<inner {
            var row = [Bool]()
            row.reserveCapacity(inner)
            for x in 0..<inner {
                let px = pixels[(y + 1) * w + (x + 1)]
                row.append(px < 128)   // 深色 = true
            }
            matrix.append(row)
        }
        return matrix
    }

    // MARK: - 按标准重画

    private static func render(modules: [[Bool]], moduleSize: Int) -> NSImage {
        let count = modules.count
        let total = count + quietZone * 2
        let px = total * moduleSize

        guard let ctx = CGContext(data: nil,
                                  width: px, height: px,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(size: NSSize(width: px, height: px))
        }

        // 白底（含静区）
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: px, height: px))

        // 黑模块
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for (y, row) in modules.enumerated() {
            for (x, dark) in row.enumerated() where dark {
                // CGContext 原点在左下，翻转 y 让画面正立
                let rect = CGRect(x: (x + quietZone) * moduleSize,
                                  y: (count - 1 - y + quietZone) * moduleSize,
                                  width: moduleSize,
                                  height: moduleSize)
                ctx.fill(rect)
            }
        }

        guard let cg = ctx.makeImage() else {
            return NSImage(size: NSSize(width: px, height: px))
        }
        return NSImage(cgImage: cg, size: NSSize(width: px, height: px))
    }
}

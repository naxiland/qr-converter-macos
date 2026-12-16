import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// AppKit 原生拖放区。
/// 用 NSDraggingInfo 能拿到真实的文件 URL（SwiftUI 的 onDrop 在 Finder 拖拽时
/// 往往只给出 public.png 这类图像类型，拿不到文件名），同时兼容从其它 App
/// 直接拖过来的裸图片。
struct DropTarget: NSViewRepresentable {
    let onFiles: ([URL]) -> Void
    let onImages: ([(NSImage, String)]) -> Void
    let onTargeted: (Bool) -> Void
    let onTap: () -> Void

    func makeNSView(context: Context) -> DropNSView {
        let v = DropNSView()
        v.onFiles = onFiles
        v.onImages = onImages
        v.onTargeted = onTargeted
        v.onTap = onTap
        return v
    }

    func updateNSView(_ nsView: DropNSView, context: Context) {
        nsView.onFiles = onFiles
        nsView.onImages = onImages
        nsView.onTargeted = onTargeted
        nsView.onTap = onTap
    }
}

final class DropNSView: NSView {
    var onFiles: (([URL]) -> Void)?
    var onImages: (([(NSImage, String)]) -> Void)?
    var onTargeted: ((Bool) -> Void)?
    var onTap: (() -> Void)?

    private var isTargeted = false {
        didSet { if isTargeted != oldValue { onTargeted?(isTargeted) } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL, .tiff, .png, .pdf])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - 拖放

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isTargeted = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isTargeted = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isTargeted = false
        let pb = sender.draggingPasteboard

        // 1) 文件 URL（Finder / 其它文件管理器）
        let urls = (pb.readObjects(forClasses: [NSURL.self],
                                  options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let supported = urls.filter { Self.isSupported($0) }
        if !supported.isEmpty {
            onFiles?(supported)
            return true
        }

        // 2) 裸图片数据（浏览器、预览、截图工具等）
        let images = (pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage]) ?? []
        if !images.isEmpty {
            let name = Self.originName(from: pb) ?? "拖入的图片"
            onImages?(images.map { ($0, name) })
            return true
        }

        return false
    }

    // MARK: - 点击

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }

    // MARK: - 工具

    static func isSupported(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else {
            // 拿不到类型时按扩展名兜底
            return ["png", "jpg", "jpeg", "heic", "heif", "gif", "bmp", "tiff", "tif", "webp", "pdf"]
                .contains(url.pathExtension.lowercased())
        }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    /// 尽量从 pasteboard 里挖出原始文件名，用于结果卡片展示
    private static func originName(from pb: NSPasteboard) -> String? {
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            return first.lastPathComponent
        }
        if let s = pb.string(forType: .fileURL), let u = URL(string: s) {
            return u.lastPathComponent
        }
        return nil
    }
}

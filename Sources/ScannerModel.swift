import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 一个小锁盒子，用于在并发回调里安全收集拖拽进来的内容
private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var urls: [URL] = []
    private(set) var images: [(NSImage, String)] = []

    func add(url: URL) { lock.lock(); urls.append(url); lock.unlock() }
    func add(image: NSImage, name: String) { lock.lock(); images.append((image, name)); lock.unlock() }
    func snapshot() -> ([URL], [(NSImage, String)]) { lock.lock(); defer { lock.unlock() }; return (urls, images) }
}

@MainActor
final class ScannerModel: ObservableObject {

    /// 全局共享实例：拖拽、菜单、Finder 打开文件都写进同一份结果
    static let shared = ScannerModel()

    // 识别方向
    @Published var items: [ScanItem] = []
    @Published var isBusy = false
    @Published var isTargeted = false
    @Published var autoCopy = UserDefaults.standard.object(forKey: "autoCopy") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoCopy, forKey: "autoCopy") }
    }
    @Published var hint: String = "把二维码图片拖进来"
    @Published var copiedID: UUID?
    /// 剪贴板里是否有可识别的图片，用来在界面上给粘贴入口做提示
    @Published var clipboardHasImage = false

    private var lastPasteboardChange = -1

    // 生成方向
    @Published var genText: String = "" {
        didSet { scheduleRegenerate() }
    }
    @Published var genImage: NSImage?
    @Published var genError: String?
    @Published var genJustCopied = false

    private var regenTask: Task<Void, Never>?

    init() {
        startWatchingPasteboard()
    }

    // MARK: - 监听剪贴板

    /// 跟踪剪贴板里有没有图，用来给「粘贴图片」入口做高亮提示。
    ///
    /// 这里刻意不用定时器轮询：轮询会持续触发 @Published，
    /// 打断输入框的编辑会话。改为 App 激活 + 页面切换时刷新，够用且不打扰输入。
    private func startWatchingPasteboard() {
        refreshClipboardState()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshClipboardState() }
        }
    }

    /// 剪贴板内容变了就刷新提示（由界面在需要时调用）
    func notePasteboardMayHaveChanged() {
        lastPasteboardChange = -1
        refreshClipboardState()
    }

    private func refreshClipboardState() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastPasteboardChange else { return }
        lastPasteboardChange = pb.changeCount
        clipboardHasImage = Self.imageFromPasteboard(pb) != nil || Self.fileURLsFromPasteboard(pb).isEmpty == false
    }

    // MARK: - 剪贴板读取

    private static func fileURLsFromPasteboard(_ pb: NSPasteboard) -> [URL] {
        guard let urls = pb.readObjects(forClasses: [NSURL.self],
                                        options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return []
        }
        return urls.filter { url in
            guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else {
                return ["png", "jpg", "jpeg", "heic", "heif", "gif", "bmp", "tiff", "tif", "webp", "pdf"]
                    .contains(url.pathExtension.lowercased())
            }
            return type.conforms(to: .image) || type.conforms(to: .pdf)
        }
    }

    /// 从剪贴板取图片，兼容多种写入方式：
    /// 截图工具给的是 TIFF/PNG 位图数据，有些 App 只给 NSImage 对象。
    private static func imageFromPasteboard(_ pb: NSPasteboard) -> NSImage? {
        if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let first = images.first {
            return first
        }
        // 兜底：直接读位图数据
        let types: [NSPasteboard.PasteboardType] = [.png, .tiff]
        for type in types {
            if let data = pb.data(forType: type), let image = NSImage(data: data) {
                return image
            }
        }
        return nil
    }

    // MARK: - 拖拽入口（识别）

    func handleDrop(_ providers: [NSItemProvider]) {
        let collector = Collector()
        let group = DispatchGroup()

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    var url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let u = item as? URL {
                        url = u
                    } else if let s = item as? String {
                        url = URL(fileURLWithPath: s)
                    }
                    if let url { collector.add(url: url) }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                group.enter()
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    defer { group.leave() }
                    if let image = object as? NSImage {
                        collector.add(image: image, name: "拖入的图片")
                    }
                }
            }
        }

        group.notify(queue: .main) {
            let (urls, images) = collector.snapshot()
            Task { @MainActor in
                self.process(urls: urls, images: images)
            }
        }
    }

    // MARK: - 识别

    func process(urls: [URL], images: [(NSImage, String)]) {
        guard !urls.isEmpty || !images.isEmpty else { return }

        isBusy = true
        hint = "正在识别…"

        Task.detached(priority: .userInitiated) {
            var found: [ScanItem] = []

            for url in urls {
                let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
                if type?.conforms(to: .pdf) ?? false {
                    // PDF：逐页渲染后再识别
                    for (page, image) in QRDecoder.renderPDFPages(url: url) {
                        found.append(contentsOf: QRDecoder.decode(image: image,
                                                                  name: "\(url.lastPathComponent) 第\(page)页"))
                    }
                } else {
                    found.append(contentsOf: QRDecoder.decode(fileURL: url))
                }
            }
            for (image, name) in images {
                found.append(contentsOf: QRDecoder.decode(image: image, name: name))
            }

            let result = found
            await MainActor.run {
                self.apply(result)
            }
        }
    }

    private func apply(_ found: [ScanItem]) {
        isBusy = false

        if found.isEmpty {
            hint = "没找到二维码，换一张更清晰、完整的图试试"
            return
        }

        // 新结果放最前面，同时去掉重复内容
        var merged = found
        for old in items where !merged.contains(where: { $0.payload == old.payload }) {
            merged.append(old)
        }
        items = merged

        hint = "识别到 \(found.count) 个二维码"

        if autoCopy, let first = found.first {
            copy(first)
        }
    }

    // MARK: - 复制

    func copy(_ item: ScanItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.payload, forType: .string)
        copiedID = item.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if self.copiedID == item.id { self.copiedID = nil }
        }
    }

    // MARK: - 其它入口（识别）

    /// 从剪贴板识别。返回是否真的拿到了内容，方便调用方决定要不要提示。
    @discardableResult
    func pasteFromPasteboard() -> Bool {
        let pb = NSPasteboard.general

        // 优先文件（Finder 里复制的图片文件）
        let urls = Self.fileURLsFromPasteboard(pb)
        if !urls.isEmpty {
            process(urls: urls, images: [])
            return true
        }

        // 再取位图（截图、从网页/预览复制的图片）
        if let image = Self.imageFromPasteboard(pb) {
            let name = pb.types?.contains(.tiff) == true ? "剪贴板截图" : "剪贴板图片"
            process(urls: [], images: [(image, name)])
            return true
        }

        // 剪贴板里只有文字时，给一句有用的提示
        if let text = pb.string(forType: .string), !text.isEmpty {
            hint = "剪贴板里是文字，没有图片。可切到「生成」把文字变成二维码"
        } else {
            hint = "剪贴板里没有图片"
        }
        return false
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf]
        panel.prompt = "识别"
        panel.message = "选择包含二维码的图片"
        if panel.runModal() == .OK {
            process(urls: panel.urls, images: [])
        }
    }

    func clear() {
        items.removeAll()
        copiedID = nil
        hint = "把二维码图片拖进来"
    }

    // MARK: - 生成

    /// 输入防抖：连续打字时只在停顿后生成一次
    private func scheduleRegenerate() {
        regenTask?.cancel()
        regenTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            self.regenerate()
        }
    }

    func regenerate() {
        let text = genText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            genImage = nil
            genError = nil
            return
        }
        // 二维码计算放后台，避免长文本卡输入
        Task.detached(priority: .userInitiated) {
            do {
                let image = try QRGenerator.image(text: text, moduleSize: 14)
                await MainActor.run {
                    guard self.genText == text else { return }
                    self.genImage = image
                    self.genError = nil
                }
            } catch {
                await MainActor.run {
                    guard self.genText == text else { return }
                    self.genImage = nil
                    self.genError = error.localizedDescription
                }
            }
        }
    }

    /// 复制生成的二维码图片到剪贴板
    func copyGeneratedImage() {
        guard let image = genImage else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        flashGenCopied()
    }

    /// 复制原始文本
    func copyGenText() {
        guard !genText.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(genText, forType: .string)
        flashGenCopied()
    }

    private func flashGenCopied() {
        genJustCopied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            self.genJustCopied = false
        }
    }

    /// 把生成的二维码存成 PNG
    func saveGeneratedImage() {
        guard let image = genImage else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = Self.suggestedFileName(for: genText)
        panel.message = "保存二维码图片"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    /// 生成的文件名：用内容前几个字，去掉非法字符
    private static func suggestedFileName(for text: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = text.components(separatedBy: illegal).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleaned.prefix(24))
        return prefix.isEmpty ? "二维码.png" : "\(prefix).png"
    }

    /// 从识别结果一键切到生成
    func generateFrom(_ item: ScanItem) {
        genText = item.payload
        regenerate()
    }
}

import SwiftUI
import AppKit

@main
struct QRReaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("二维码互转器", id: "main") {
            ContentView()
                .frame(minWidth: 480, idealWidth: 500, minHeight: 430, idealHeight: 460)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 500, height: 470)
        .commands {
            CommandGroup(replacing: .help) {}
            CommandGroup(after: .appInfo) {
                Button("关于 二维码互转器") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "二维码互转器",
                        .credits: NSAttributedString(
                            string: "图片识别成文字，文字生成二维码\n全部本地计算，不上传任何数据")
                    ])
                }
            }
            // 追加到标准「编辑」菜单，而不是替换它。
            // 替换会连剪切/复制/粘贴/全选一起干掉，导致输入框里 ⌘V 失效。
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("粘贴图片识别") { ScannerModel.shared.pasteFromPasteboard() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                Button("复制二维码图片") { ScannerModel.shared.copyGeneratedImage() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .newItem) {
                Button("打开图片…") { ScannerModel.shared.openPanel() }
                    .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 从 Finder 拖到 Dock 图标、或「打开方式」时触发
    func application(_ application: NSApplication, open urls: [URL]) {
        let accepted = urls.filter { url in
            guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else {
                return ["png", "jpg", "jpeg", "heic", "heif", "gif", "bmp", "tiff", "tif", "webp", "pdf"]
                    .contains(url.pathExtension.lowercased())
            }
            return type.conforms(to: .image) || type.conforms(to: .pdf)
        }
        guard !accepted.isEmpty else { return }
        Task { @MainActor in
            for window in NSApp.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
            ScannerModel.shared.process(urls: accepted, images: [])
        }
    }
}

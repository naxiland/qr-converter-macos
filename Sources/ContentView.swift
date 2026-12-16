import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 主视图

struct ContentView: View {
    @StateObject private var model = ScannerModel.shared
    @State private var tab: Tab = .scan

    enum Tab: String, CaseIterable, Identifiable {
        case scan = "识别"
        case generate = "生成"
        var id: String { rawValue }

        var icon: String {
            switch self {
            case .scan: return "qrcode.viewfinder"
            case .generate: return "qrcode"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部切换
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { t in
                    Label(t.rawValue, systemImage: t.icon).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 4)

            switch tab {
            case .scan:
                ScanView(model: model)
            case .generate:
                GenerateView(model: model)
            }
        }
        .frame(minWidth: 480, minHeight: 430)
        .background(background)
        .animation(.easeOut(duration: 0.18), value: tab)
        .onReceive(NotificationCenter.default.publisher(for: .switchToGenerate)) { _ in
            tab = .generate
        }
    }

    private var background: some View {
        LinearGradient(colors: [Color(nsColor: .windowBackgroundColor),
                                Color(nsColor: .windowBackgroundColor).opacity(0.92)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

// MARK: - 识别

struct ScanView: View {
    @ObservedObject var model: ScannerModel

    var body: some View {
        VStack(spacing: 0) {
            dropZone
                .padding(.horizontal, 18)
                .padding(.top, 12)

            actionBar
                .padding(.horizontal, 18)
                .padding(.top, 10)

            if !model.items.isEmpty {
                resultHeader
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                resultList
            } else {
                Spacer(minLength: 0)
            }

            footer
        }
        .onAppear { model.notePasteboardMayHaveChanged() }
    }

    /// 拖放区下方的操作行：粘贴 / 打开，粘贴在有图时高亮
    private var actionBar: some View {
        HStack(spacing: 8) {
            Button {
                model.pasteFromPasteboard()
            } label: {
                Label("粘贴图片", systemImage: "doc.on.clipboard")
                    .font(.system(size: 11, weight: model.clipboardHasImage ? .semibold : .regular))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(model.clipboardHasImage ? .accentColor : .secondary)
            .keyboardShortcut("v", modifiers: .command)   // 仅在识别页生效

            Button {
                model.openPanel()
            } label: {
                Label("打开图片", systemImage: "photo.on.rectangle.angled")
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(model.isTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035))

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    model.isTargeted ? Color.accentColor : Color.primary.opacity(0.18),
                    style: StrokeStyle(lineWidth: model.isTargeted ? 2 : 1.4, dash: [7, 5])
                )

            let compact = !model.items.isEmpty

            VStack(spacing: compact ? 6 : 10) {
                Image(systemName: model.isBusy ? "hourglass" : (model.isTargeted ? "arrow.down.doc.fill" : "qrcode.viewfinder"))
                    .font(.system(size: compact ? 24 : 40, weight: .light))
                    .foregroundStyle(model.isTargeted ? Color.accentColor : Color.secondary)
                    .modifier(PulseModifier(active: model.isBusy))

                Text(model.hint)
                    .font(.system(size: compact ? 12 : 14, weight: .medium))
                    .foregroundStyle(.secondary)

                if !compact {
                    Text(model.clipboardHasImage
                         ? "或点下面的「粘贴图片」"
                         : "支持 PNG / JPG / HEIC / PDF，可一次拖入多张")
                        .font(.system(size: 11))
                        .foregroundStyle(model.clipboardHasImage ? Color.accentColor : Color.secondary.opacity(0.7))
                }
            }
            .padding(compact ? 12 : 20)
        }
        .frame(height: model.items.isEmpty ? 168 : 92)
        .contentShape(Rectangle())
        .overlay(
            DropTarget(
                onFiles: { urls in model.process(urls: urls, images: []) },
                onImages: { imgs in model.process(urls: [], images: imgs) },
                onTargeted: { model.isTargeted = $0 },
                onTap: { model.openPanel() }
            )
        )
        .onTapGesture { model.openPanel() }
        .animation(.easeOut(duration: 0.18), value: model.isTargeted)
        .animation(.easeOut(duration: 0.18), value: model.isBusy)
        .animation(.easeOut(duration: 0.22), value: model.items.isEmpty)
    }

    private var resultHeader: some View {
        HStack(spacing: 8) {
            Text("识别结果")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(model.items.count)")
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                .foregroundStyle(Color.accentColor)

            Spacer()

            Toggle("自动复制", isOn: $model.autoCopy)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11))

            Button {
                model.clear()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("清空结果")
        }
    }

    private var resultList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(model.items) { item in
                    ResultCard(item: item,
                               copied: model.copiedID == item.id,
                               onCopy: { model.copy(item) },
                               onGenerate: {
                                   model.generateFrom(item)
                                   NotificationCenter.default.post(name: .switchToGenerate, object: nil)
                               })
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
            Text("拖入即识别 · ⌘V 粘贴 · 点结果复制 · 右键可再生成")
                .font(.system(size: 10))
            Spacer()
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

// MARK: - 单条结果卡片

struct ResultCard: View {
    let item: ScanItem
    let copied: Bool
    let onCopy: () -> Void
    let onGenerate: () -> Void

    @State private var hovering = false
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.green.opacity(0.85))
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.payload)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(expanded ? nil : 6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if item.payload.count > 160 {
                    Button(expanded ? "收起" : "展开全文") {
                        withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }

                Text(item.sourceName)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            VStack(spacing: 6) {
                Button(action: onCopy) {
                    Label(copied ? "已复制" : "复制",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(copied ? .green : .accentColor)

                Button(action: onGenerate) {
                    Label("再生成", systemImage: "qrcode")
                        .font(.system(size: 10))
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("把这条内容变成二维码")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(hovering ? 0.16 : 0.07), lineWidth: 1)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onCopy)
        .overlay(alignment: .center) {
            if copied {
                Text("已复制")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.green.opacity(0.92)))
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .allowsHitTesting(false)
            }
        }
        .contextMenu {
            Button("复制内容") { onCopy() }
            Button("用浏览器打开") {
                if let url = URL(string: item.payload),
                   let scheme = url.scheme?.lowercased(),
                   ["http", "https"].contains(scheme) {
                    NSWorkspace.shared.open(url)
                }
            }
            Button("生成二维码") { onGenerate() }
            if let source = item.sourceURL {
                Divider()
                Button("在访达中显示来源") {
                    NSWorkspace.shared.activateFileViewerSelecting([source])
                }
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: copied)
    }
}

// MARK: - 生成

struct GenerateView: View {
    @ObservedObject var model: ScannerModel
    @FocusState private var editorFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)

            // 输入
            PlainTextEditor(text: $model.genText,
                            placeholder: "输入文字或网址…",
                            onFocusChange: { editorFocused = $0 })
                .frame(height: 84)
                .overlay(alignment: .topLeading) {
                    if model.genText.isEmpty {
                        Text("输入文字或网址…")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(editorFocused ? 0.22 : 0.10), lineWidth: 1)
                    )
            )

            // 左码 右操作
            HStack(alignment: .top, spacing: 14) {
                qrBox
                actions
            }

            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .onAppear { model.notePasteboardMayHaveChanged() }
    }

    // MARK: 二维码

    private var qrBox: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )

            if let image = model.genImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .padding(10)
                    .onDrag { NSItemProvider(object: image) }
                    .help("可拖到其它 App")
            } else if let err = model.genError {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundStyle(Color(red: 0.42, green: 0.42, blue: 0.44))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                }
            } else {
                VStack(spacing: 9) {
                    PlaceholderQRMark()
                        .frame(width: 58, height: 58)
                    Text("输入后自动生成")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(red: 0.55, green: 0.55, blue: 0.57))
                }
            }
        }
        .frame(width: 190, height: 190)
        .animation(.easeOut(duration: 0.15), value: model.genImage != nil)
    }

    // MARK: 操作

    private var actions: some View {
        VStack(spacing: 8) {
            Button {
                model.copyGeneratedImage()
            } label: {
                Label(model.genJustCopied ? "已复制" : "复制图片",
                      systemImage: model.genJustCopied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.genJustCopied ? .green : .accentColor)
            .disabled(model.genImage == nil)

            Button {
                model.saveGeneratedImage()
            } label: {
                Label("存为 PNG", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(model.genImage == nil)

            Button {
                model.copyGenText()
            } label: {
                Label("复制文字", systemImage: "textformat")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(model.genText.isEmpty)

            Spacer(minLength: 0)

            Text("\(model.genText.count) 字符")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

// MARK: - 通知

extension Notification.Name {
    static let switchToGenerate = Notification.Name("switchToGenerate")
}

// MARK: - 兼容 macOS 13 的呼吸动效

struct PulseModifier: ViewModifier {
    let active: Bool
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .opacity(active ? (on ? 0.45 : 1.0) : 1.0)
            .animation(active ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default,
                       value: on)
            .onChange(of: active) { isActive in
                if isActive { on = true } else { on = false; }
            }
            .onAppear { if active { on = true } }
    }
}


// MARK: - 占位二维码图形（不依赖 SF Symbol，白底上也能看清）

struct PlaceholderQRMark: View {
    private let cells: [[Bool]] = [
        [true,true,true,true,true,false,true,false,false],
        [true,false,false,false,true,false,false,true,false],
        [true,false,true,false,true,false,true,false,true],
        [true,false,false,false,true,true,false,true,false],
        [true,true,true,true,true,false,true,false,true],
        [false,false,false,false,false,true,false,true,false],
        [true,false,true,true,false,false,true,false,true],
        [false,true,false,false,true,true,false,true,false],
        [true,false,false,true,false,true,true,false,true],
    ]

    var body: some View {
        GeometryReader { geo in
            let n = cells.count
            let unit = geo.size.width / CGFloat(n)
            Path { path in
                for (y, row) in cells.enumerated() {
                    for (x, on) in row.enumerated() where on {
                        path.addRect(CGRect(x: CGFloat(x) * unit,
                                            y: CGFloat(y) * unit,
                                            width: unit,
                                            height: unit))
                    }
                }
            }
            .fill(Color(red: 0.62, green: 0.62, blue: 0.64))
        }
    }
}

# 二维码互转器（macOS）

[![Build](https://github.com/naxiland/qr-converter-macos/actions/workflows/build.yml/badge.svg)](https://github.com/naxiland/qr-converter-macos/actions/workflows/build.yml)

两个方向：图片里的二维码 → 文字；文字 → 二维码。
原生 SwiftUI + Vision，零第三方依赖，全部本地计算，不联网、不上传、无提示音。

通用二进制，Intel 与 Apple Silicon 都能跑。需要 macOS 13 或更高版本。

## 装

**下载现成的**：到 [Releases](https://github.com/naxiland/qr-converter-macos/releases) 下载 `二维码互转器.zip`，解压后把 App 拖进「应用程序」。

**自己构建**：

```bash
./build.sh
```

产物在 `build/二维码互转器.app`。需要 Xcode 或 Command Line Tools。

首次打开若提示「无法验证开发者」，右键点图标 → 打开，或：

```bash
xattr -dr com.apple.quarantine "/Applications/二维码互转器.app"
```

## 用

顶部两个标签：**识别** / **生成**。

### 识别

| 操作 | 效果 |
|---|---|
| 拖图片进虚线框 | 自动识别，结果显示在下方 |
| 点虚线框 / ⌘O | 选文件（可多选） |
| ⌘V 或点「粘贴图片」 | 识别剪贴板里的图片或截图（有图时按钮会高亮） |
| 点结果卡片 | 复制该条内容 |
| 「自动复制」开关 | 识别完立刻复制第一条（默认开） |
| 结果卡片「再生成」 | 把这条内容转成二维码 |
| 右键结果卡片 | 复制 / 浏览器打开 / 生成二维码 / 显示来源 |

剪贴板里有图时，拖放区会提示「或点下面的「粘贴图片」」，粘贴按钮高亮。
截图、网页图片、Finder 里复制的图片文件都能直接粘进来。
剪贴板只有文字时会提示切到「生成」把文字变成二维码。

支持 PNG、JPG、HEIC、GIF、BMP、TIFF、WebP、PDF（多页逐页识别）。
一张图多个二维码会全部列出，重复内容自动去重。

对反色、小尺寸、低对比度、旋转倾斜、模糊噪点、照片里的二维码都做了专门处理。

### 生成

上方输入文字或网址，下方左侧实时出码，右侧三个导出：

- **复制图片** — 二维码进剪贴板，可直接粘贴到微信、文档
- **存为 PNG** — 存到磁盘，文件名自动用内容开头
- **复制文字** — 复制原始文字

二维码本身也能直接拖到其它 App。

纠错级别固定用最高档（H，约 30% 容错），保证扫得出来。
只有内容长到 H 装不下时，才自动逐级降级，确保任何输入都能生成。

## 两个踩过的坑

**Vision 读不了版本 24+ 的二维码。** 生成器把版本卡在 23 以内，超出就降纠错级别，而不是生成一个自己都读不了的码。50–1050 字符全部验证过能生成且能识别。

**SwiftUI 的 TextEditor 在 macOS 27 上绑定不回流。** 文字能显示，但 `@Published` 收不到变化，二维码不生成。改用 `NSTextView` 封装（`PlainTextEditor.swift`），靠 `textDidChange` 直接回调。

## 结构

```
Sources/
  QRReaderApp.swift     App 入口、窗口、菜单
  ContentView.swift     界面（识别页 + 生成页）
  PlainTextEditor.swift NSTextView 封装的输入框
  ScannerModel.swift    状态与流程
  QRDecoder.swift       Vision 识别 + 图像预处理
  QRGenerator.swift     二维码生成（标准静区重绘）
  DropTarget.swift      AppKit 拖放（能拿到真实文件名）
Tools/make_icon.py      图标生成（纯标准库）
build.sh                一键构建
.github/workflows/      CI：构建通用二进制 + 产物校验
```

改完源码执行 `./build.sh`，不需要 Xcode 工程。

推 `v*` 标签会自动构建并发布 Release。

## 许可

[MIT](LICENSE)

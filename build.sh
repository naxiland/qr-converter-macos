#!/bin/bash
# 一键构建「二维码识别器.app」
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP_NAME="二维码互转器"
EXEC_NAME="QRReader"
BUILD="$ROOT/build"
APP="$BUILD/$APP_NAME.app"

echo "==> 清理"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 生成图标"
python3 "$ROOT/Tools/make_icon.py"

# 生成 .icns
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
SRC="$ROOT/Resources/AppIcon_1024.png"
for s in 16 32 64 128 256 512 1024; do
  sips -z $s $s "$SRC" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null 2>&1
done
# Retina 变体
cp "$ICONSET/icon_32x32.png"     "$ICONSET/icon_16x16@2x.png"
cp "$ICONSET/icon_64x64.png"     "$ICONSET/icon_32x32@2x.png"
cp "$ICONSET/icon_256x256.png"   "$ICONSET/icon_128x128@2x.png"
cp "$ICONSET/icon_512x512.png"   "$ICONSET/icon_256x256@2x.png"
cp "$ICONSET/icon_1024x1024.png" "$ICONSET/icon_512x512@2x.png"
rm -f "$ICONSET"/icon_64x64.png "$ICONSET"/icon_1024x1024.png
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> 编译"
swiftc \
  -O \
  -whole-module-optimization \
  -target arm64-apple-macosx13.0 \
  -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
  -framework SwiftUI \
  -framework AppKit \
  -framework Vision \
  -framework CoreImage \
  -o "$APP/Contents/MacOS/$EXEC_NAME" \
  "$ROOT/Sources/"*.swift

echo "==> 打包"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 签名（ad-hoc）"
codesign --force --deep --sign - --timestamp=none "$APP" 2>/dev/null || \
  codesign --force --deep --sign - "$APP"

echo "==> 验证"
codesign -dv "$APP" 2>&1 | head -4
echo
echo "✅ 完成: $APP"
du -sh "$APP"

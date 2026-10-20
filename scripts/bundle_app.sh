#!/bin/bash
set -e

PROJECT_DIR="/Users/chang/Desktop/MacVoiceAI"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_NAME="MacVoiceAI"
APP_BUNDLE="$PROJECT_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_ICNS="$PROJECT_DIR/Assets/MacVoiceAI.icns"

echo "🔨 正在編譯 Release 版本..."
cd "$PROJECT_DIR"
swift build -c release

echo "📦 正在建立 $APP_NAME.app 應用程式封裝..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# 複製 Binary
cp "$BUILD_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# 複製 App Icon
if [ -f "$ICON_ICNS" ]; then
    cp "$ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"
    echo "🎨 已嵌入 AppIcon.icns"
else
    echo "⚠️  找不到 Assets/MacVoiceAI.icns，將使用系統預設圖示"
fi

# 建立 Info.plist
cat << 'PLIST' > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>MacVoiceAI</string>
    <key>CFBundleIdentifier</key>
    <string>com.user.MacVoiceAI</string>
    <key>CFBundleName</key>
    <string>MacVoiceAI</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleShortVersionString</key>
    <string>2.2.12</string>
    <key>CFBundleVersion</key>
    <string>8</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>MacVoiceAI 需要使用您的麥克風來進行即時語音輸入辨識。</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>MacVoiceAI 需要使用語音辨識功能將您的語音即時轉錄為文字。</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>MacVoiceAI 需要使用 Apple Events 來將語音轉錄的文字自動貼入您正在使用的應用程式。</string>
</dict>
</plist>
PLIST

echo "✍️ 正在進行 Ad-Hoc 程式碼簽署..."
if [ -f "$PROJECT_DIR/MacVoiceAI.entitlements" ]; then
    codesign --force --deep --sign - --entitlements "$PROJECT_DIR/MacVoiceAI.entitlements" "$APP_BUNDLE"
else
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

# 觸碰 bundle 以刷新 Finder 圖示快取
touch "$APP_BUNDLE"

echo "✅ $APP_NAME.app 打包與簽署完成！路徑：$APP_BUNDLE"

echo ""
echo "⚠️  請務必確認以下系統權限（僅需一次）："
echo "    1. 系統設定 > 隱私權與安全性 > 輔助使用 > 加入 MacVoiceAI.app 並打開"
echo "    2. 系統設定 > 隱私權與安全性 > 自動化 > 允許 MacVoiceAI 控制 System Events"
echo ""

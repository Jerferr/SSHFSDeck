#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SSHFS Deck"
BUNDLE_ID="local.sshfsdeck.app"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

echo "==> Cleaning build directory..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
export CLANG_MODULE_CACHE_PATH="/tmp/sshfsdeck-module-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

# Work around duplicate SwiftBridging modulemap in upgraded CommandLineTools without modifying system files.
SWIFT_VFS_FLAGS=()
CLT_SWIFT_INC="/Library/Developer/CommandLineTools/usr/include/swift"
if [ -f "$CLT_SWIFT_INC/module.modulemap" ] && [ -f "$CLT_SWIFT_INC/bridging.modulemap" ]; then
  if grep -q "module SwiftBridging" "$CLT_SWIFT_INC/module.modulemap" 2>/dev/null && grep -q "module SwiftBridging" "$CLT_SWIFT_INC/bridging.modulemap" 2>/dev/null; then
    VFS_DIR="$BUILD_DIR/.vfs"
    mkdir -p "$VFS_DIR"
    printf '// Shadow duplicate modulemap defining SwiftBridging\n' > "$VFS_DIR/empty.modulemap"
    cat > "$VFS_DIR/overlay.json" <<VFSJSON
{
  "version": 0,
  "use-external-names": false,
  "roots": [
    {
      "type": "directory",
      "name": "$CLT_SWIFT_INC",
      "contents": [
        {
          "type": "file",
          "name": "module.modulemap",
          "external-contents": "$VFS_DIR/empty.modulemap"
        }
      ]
    }
  ]
}
VFSJSON
    SWIFT_VFS_FLAGS=(-vfsoverlay "$VFS_DIR/overlay.json")
  fi
fi

echo "==> Generating app icon..."
swiftc -O -module-cache-path "$CLANG_MODULE_CACHE_PATH" "${SWIFT_VFS_FLAGS[@]}" "$PROJECT_DIR/scripts/generate_icon.swift" -o "$BUILD_DIR/generate_icon"
"$BUILD_DIR/generate_icon" "$RESOURCES_DIR/AppIcon.icns"
rm -f "$BUILD_DIR/generate_icon"

echo "==> Compiling Swift sources (arm64-apple-macosx14.0)..."
SOURCES=()
while IFS= read -r -d '' file; do
  SOURCES+=("$file")
done < <(find "$PROJECT_DIR/Sources/SSHFSDeck" -name '*.swift' -print0 | sort -z)

swiftc \
  -O \
  -parse-as-library \
  -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  "${SWIFT_VFS_FLAGS[@]}" \
  -target arm64-apple-macosx14.0 \
  -framework SwiftUI \
  -framework AppKit \
  -framework Foundation \
  -framework Combine \
  -framework Network \
  -framework UserNotifications \
  "${SOURCES[@]}" \
  -o "$MACOS_DIR/SSHFSDeck"

rm -rf "$BUILD_DIR/.vfs"

echo "==> Writing Info.plist..."
cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleExecutable</key>
  <string>SSHFSDeck</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.1.2</string>
  <key>CFBundleVersion</key>
  <string>4</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <false/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Done! App bundle built at:"
echo "    $APP_BUNDLE"
du -sh "$APP_BUNDLE"

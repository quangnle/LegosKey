#!/bin/zsh
# Chạy test rồi build LegosKey.app. Chỉ cần Command Line Tools, không tải gì từ mạng.
set -euo pipefail
cd "${0:A:h}"
mkdir -p build
# Test chạy song song với build; test hỏng thì không xuất app.
( swiftc -swift-version 5 -O Sources/Engine.swift Tests/main.swift -o build/tests && ./build/tests ) &
TESTS=$!

# Build ở thư mục tạm: Documents tự gắn thuộc tính phụ làm hỏng bước kiểm tra chữ ký.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/LegosKey.app"
mkdir -p "$APP/Contents/MacOS"
swiftc -swift-version 5 -O -target arm64-apple-macosx13.0 \
  Sources/Engine.swift Sources/main.swift -o "$APP/Contents/MacOS/LegosKey"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.legos.legoskey</string>
  <key>CFBundleName</key><string>LegosKey</string>
  <key>CFBundleExecutable</key><string>LegosKey</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.2</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
xattr -cr "$APP"
# Chứng chỉ riêng trong Keychain giúp quyền Trợ năng còn hiệu lực sau mỗi lần build.
IDENTITY=$(security find-identity -p codesigning | awk '/"LegosKey Local Signing"/ {print $2; exit}')
[[ -n "$IDENTITY" ]] || echo "Không thấy chứng chỉ, ký tạm: sẽ phải cấp quyền Trợ năng lại."
codesign --force --timestamp=none --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
wait $TESTS
rm -rf build/LegosKey.app
ditto "$APP" build/LegosKey.app
echo "Xong: $PWD/build/LegosKey.app"

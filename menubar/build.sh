#!/bin/bash
# Builds "Claude Awake.app" (the menu bar switch) into ./build. No Xcode project needed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/build/Claude Awake.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-macos13.0" \
  -o "$APP/Contents/MacOS/ClaudeAwake" "$HERE/ClaudeAwake.swift"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>      <string>local.claude-awake.menubar</string>
  <key>CFBundleName</key>            <string>Claude Awake</string>
  <key>CFBundleExecutable</key>      <string>ClaudeAwake</string>
  <key>CFBundlePackageType</key>     <string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key>         <string>1</string>
  <key>LSMinimumSystemVersion</key>  <string>13.0</string>
  <!-- Menu bar only: no Dock icon, no app menu. -->
  <key>LSUIElement</key>             <true/>
</dict>
</plist>
EOF

codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature so macOS will launch it
echo "Built: $APP"

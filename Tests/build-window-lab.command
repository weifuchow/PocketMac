#!/bin/zsh -f
set -eu
cd "${0:A:h}/.."
output=${POCKETMAC_LAB_DIR:-.build}
mkdir -p .build/cache "$output"
/usr/bin/swiftc -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library DesktopWeb/{Focus,WindowProfiles,RenderSettings}.swift Tests/WindowLab.swift -o "$output/WindowLab"
for kind in Target Probe; do
  app="$output/PocketMac-Window$kind.app"
  mkdir -p "$app/Contents/MacOS"
  cp "$output/WindowLab" "$app/Contents/MacOS/WindowLab"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pocketmac.window${kind:l}</string>
<key>CFBundleName</key><string>PocketMac Window $kind</string>
<key>CFBundleExecutable</key><string>WindowLab</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
  /usr/bin/codesign --force --sign - "$app"
  /usr/bin/codesign --verify --strict "$app"
done

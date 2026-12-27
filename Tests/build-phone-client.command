#!/bin/zsh -f
set -eu
cd "${0:A:h}/.."
app=.build/PocketMac-PhoneClient.app
mkdir -p "$app/Contents/MacOS" .build/cache
/usr/bin/swiftc -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library Tests/PhoneClient.swift -o "$app/Contents/MacOS/PhoneClient"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pocketmac.phoneclient</string>
<key>CFBundleName</key><string>PocketMac PhoneClient</string>
<key>CFBundleExecutable</key><string>PhoneClient</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"

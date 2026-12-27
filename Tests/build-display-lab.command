#!/bin/zsh -f
# Builds the visible, button-initiated test only. Running the build does not
# launch a display or open the user's live PocketMac Web service.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/cache
app=.build/PocketMac-ScreenLab.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
execdir="$app/Contents/MacOS"
/usr/bin/clang -O2 -Wall -Werror -fobjc-arc -mmacosx-version-min=15.2 -framework AppKit \
    -framework CoreGraphics DesktopWeb/PhoneDisplay.m -o "$execdir/PhoneDisplay"
/usr/bin/swiftc -O -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -warnings-as-errors \
    -module-cache-path .build/cache -parse-as-library \
    -D POCKETMAC_SCREEN_LAB -D LAB_UI DesktopWeb/{Frames,PhonePatch,PhoneScreen,RenderSettings}.swift \
    Tests/{ScreenLab,LabPanel}.swift -o "$execdir/ScreenLab"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pocketmac.screenlab</string>
<key>CFBundleName</key><string>PocketMac ScreenLab</string>
<key>CFBundleExecutable</key><string>ScreenLab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Use the production frame parser, decoder and canvas paint callback unchanged.
python3 -I -B - "$app" <<'PY'
import sys
from pathlib import Path
source=Path('DesktopWeb/Client/web.js').read_text()
body=source[source.index('let viewRevision='):source.index('function input(')]
html=Path('Tests/ScreenLab.html').read_text().replace('/*__PRODUCTION_FRAMES__*/',body)
(Path(sys.argv[1])/'Contents/Resources/Lab.html').write_text(html)
PY
/usr/bin/codesign --force --sign - "$execdir/PhoneDisplay"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict --deep "$app"

#!/bin/zsh -f
set -eu
cd "${0:A:h}/.."
mkdir -p .build/cache
node Tests/reconnect.js
# Keep the private test extension in the same source file without shipping it.
tmp=$(mktemp -d .build/recovery.XXXXXX)
trap 'rm -f "$tmp/Recovery.swift" "$tmp/RecoveryTest"; rmdir "$tmp"' EXIT
sed '/^struct Dashboard:View/,$d' DesktopWeb/WebHost.swift > "$tmp/Recovery.swift"
cat Tests/RecoveryTest.swift >> "$tmp/Recovery.swift"
swiftc -warnings-as-errors -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library Sources/HTTP.swift Sources/LAN.swift DesktopWeb/{Controls,DirectAccess,Focus,Frames,PhonePatch,KeyboardCheck,PhoneScreen,PhoneWindow,RenderSettings,Transport,WindowProfiles,WindowReader}.swift "$tmp/Recovery.swift" -o "$tmp/RecoveryTest"
"$tmp/RecoveryTest"

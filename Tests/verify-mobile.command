#!/bin/zsh -f
set -eu
cd "${0:A:h}/.."
mkdir -p .build/cache
app=${POCKETMAC_APP:-PocketMac-Web.app}
for file in DesktopWeb/Client/*.js; do node --check "$file"; done
node Tests/keyboard.js
node Tests/reconnect.js
node Tests/window_profiles.js
node Tests/frame_regions.js
node Tests/touch_events.js
node Tests/touch_geometry.js
common=(-warnings-as-errors -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library)
swiftc $common DesktopWeb/{Focus,WindowProfiles,DirectAccess,RenderSettings}.swift Tests/ProfilesTest.swift -o .build/ProfilesTest
.build/ProfilesTest
for pair in 'Focus FocusTest' 'Frames FrameQualityTest' 'Controls KeyboardCommandTest'; do
  extra=()
  if [[ "${pair% *}" == "Focus" ]]; then extra=(DesktopWeb/{WindowProfiles,RenderSettings}.swift); fi
  if [[ "${pair% *}" == "Frames" ]]; then extra=(DesktopWeb/{PhonePatch,RenderSettings}.swift); fi
  swiftc $common "${extra[@]}" "DesktopWeb/${pair% *}.swift" "Tests/${pair#* }.swift" -o ".build/${pair#* }"
  ".build/${pair#* }"
done
swiftc $common -typecheck Sources/HTTP.swift Sources/LAN.swift DesktopWeb/*.swift
/usr/bin/codesign --verify --strict "$app"
/usr/bin/codesign --verify --strict "$app/Contents/Helpers/PhoneDisplay"
cmp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"
icon=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$app/Contents/Info.plist")
[[ "$icon" == PocketMac.icns && -s "$app/Contents/Resources/$icon" ]]
for file in DesktopWeb/Client/*; do cmp "$file" "$app/Contents/Resources/${file:t}"; done
if [[ $# -eq 1 ]]; then python3 -I -B Tests/web_live.py "$1"; fi

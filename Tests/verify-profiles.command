#!/bin/zsh -f
# Offline profiles and mobile layout checks. Never build, sign, launch or stop a host.
set -eu
cd "${0:A:h}/.."
mkdir -p .build/cache
sources=(DesktopWeb/{Focus,WindowProfiles,DirectAccess,RenderSettings}.swift Tests/ProfilesTest.swift)
bin=.build/ProfilesTest
for src in "${sources[@]}"; do
    if [[ ! -x "$bin" || "$src" -nt "$bin" ]]; then
        swiftc -warnings-as-errors -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library "${sources[@]}" -o "$bin"
        break
    fi
done
"$bin" "$@"
POCKETMAC_UI_CHECK=1 node Tests/window_profiles.js
node Tests/frame_regions.js
if (( ${argv[(I)--check-tracking]} )); then
    node Tests/touch_events.js --scroll-report --check-tracking
fi
node Tests/touch_events.js
node Tests/touch_geometry.js

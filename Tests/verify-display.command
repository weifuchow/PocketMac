#!/bin/zsh -f
# Explicit desktop integration check. Not part of the unattended suite.
set -eu
cd "${0:A:h}/.."
if (( $# > 1 )) || [[ -n "${1:-}" && "${1:-}" != --window-only ]]; then exit 2; fi
mkdir -p .build/cache
dir=$(mktemp -d .build/display.XXXXXX)
trap 'rm -rf -- "$dir"' EXIT
/usr/bin/clang -O2 -Wall -Werror -fobjc-arc -mmacosx-version-min=15.2 -framework AppKit \
    -framework CoreGraphics DesktopWeb/PhoneDisplay.m -o "$dir/PhoneDisplay"
/usr/bin/swiftc -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -warnings-as-errors \
    -module-cache-path .build/cache -parse-as-library \
    -D POCKETMAC_SCREEN_LAB DesktopWeb/{Frames,PhonePatch,PhoneScreen,RenderSettings}.swift Tests/ScreenLab.swift -o "$dir/ScreenLab"
"$dir/ScreenLab" "$@"

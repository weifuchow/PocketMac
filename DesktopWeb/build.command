#!/bin/zsh -f
set -eu
cd "${0:A:h}/.."
if (( $# > 1 )) || [[ "${1:-}" != "" && "$1" != "--stage" ]]; then
    echo "Usage: $0 [--stage]" >&2
    exit 2
fi
mkdir -p .build/cache
tmp=$(mktemp -d .build/build.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
staging="$tmp/PocketMac-Web.app"
resources="$staging/Contents/Resources"
mkdir -p "$staging/Contents/MacOS" "$resources"
/usr/bin/swiftc -O -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library Sources/HTTP.swift Sources/LAN.swift DesktopWeb/*.swift -o "$staging/Contents/MacOS/PocketMacWeb"
cp DesktopWeb/Info.plist "$staging/Contents/Info.plist"
cp DesktopWeb/Client/* "$resources/"
icons="$tmp/PocketMac.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        px=$((size * scale))
        suffix=""
        if (( scale == 2 )); then suffix="@2x"; fi
        /usr/bin/sips -z "$px" "$px" DesktopWeb/Artwork/PocketMac.png \
            --out "$icons/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
/usr/bin/swift -module-cache-path .build/cache DesktopWeb/Artwork/PackIcon.swift "$icons" "$resources/PocketMac.icns"
/usr/bin/codesign --force --sign - "$staging"
/usr/bin/codesign --verify --strict "$staging"
out=.
if [[ "${1:-}" == "--stage" ]]; then
    out=${POCKETMAC_STAGE_DIR:-.build}
    mkdir -p "$out"
fi
/usr/bin/ditto "$staging" "$out/PocketMac-Web.app"
/usr/bin/codesign --verify --strict "$out/PocketMac-Web.app"

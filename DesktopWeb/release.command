#!/bin/zsh -f
# Build an isolated universal ZIP. Never launch or replace the installed Mac host.
set -eu
cd "${0:A:h}/.."
mkdir -p .build/releases
tmp=$(mktemp -d .build/release.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
package="$tmp/PocketMac"
app="$package/PocketMac-Web.app"
POCKETMAC_UNIVERSAL=1 POCKETMAC_STAGE_DIR="$package" /bin/zsh DesktopWeb/build.command --stage
/usr/bin/lipo "$app/Contents/MacOS/PocketMacWeb" -verify_arch arm64 x86_64
/usr/bin/codesign --verify --all-architectures --strict "$app"
/usr/bin/lipo "$app/Contents/Helpers/PhoneDisplay" -verify_arch arm64 x86_64
/usr/bin/codesign --verify --all-architectures --strict "$app/Contents/Helpers/PhoneDisplay"
cp WindowProfiles.json MotionPresets.json LICENSE THIRD_PARTY_NOTICES.md "$package/"
cp DesktopWeb/QuickStart.txt "$package/README.txt"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
name="PocketMac-Web-${version}-macOS-universal.zip"
(cd "$tmp" && /usr/bin/zip -X -q -r "$name" PocketMac)
/usr/bin/unzip -tq "$tmp/$name"
/usr/bin/unzip -q "$tmp/$name" -d "$tmp/verify"
unpacked="$tmp/verify/PocketMac/PocketMac-Web.app"
[[ -x "$unpacked/Contents/MacOS/PocketMacWeb" ]]
/usr/bin/codesign --verify --all-architectures --strict "$unpacked"
/usr/bin/diff -qr "$package" "$tmp/verify/PocketMac"
(cd "$tmp" && /usr/bin/shasum -a 256 "$name" > "$name.sha256")
mv "$tmp/$name" "$tmp/$name.sha256" .build/releases/
print ".build/releases/$name"

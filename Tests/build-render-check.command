#!/bin/zsh -f
set -eu
cd "${0:A:h}/.."
app=.build/PocketMac-RenderCheck.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/cache
common=(-warnings-as-errors -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macosx15.2" -module-cache-path .build/cache -parse-as-library)
/bin/zsh Tests/verify-profiles.command
swiftc $common DesktopWeb/{Frames,PhonePatch,RenderSettings}.swift Tests/FrameQualityTest.swift -o .build/FrameQualityTest
.build/FrameQualityTest --chart
swiftc $common -O -D RENDER_CHECK DesktopWeb/{Frames,PhonePatch,RenderSettings}.swift Tests/{FrameQualityTest,RenderCheck}.swift -o "$app/Contents/MacOS/RenderCheck"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pocketmac.rendercheck</string>
<key>CFBundleName</key><string>PocketMac RenderCheck</string>
<key>CFBundleExecutable</key><string>RenderCheck</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
python3 -I -B - <<'PY'
import base64,json,subprocess
from pathlib import Path
source=Path('DesktopWeb/Client')
dest=Path('.build/PocketMac-RenderCheck.app/Contents/Resources')
html=(source/'index.html').read_text().replace('src="/','src="').replace('href="/','href="')
html=html.replace('<head>',"""<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; style-src 'self' 'unsafe-inline'; script-src 'self'; img-src 'self' blob: data:">""")
(dest/'index.html').write_text(html)
for name in ['touch.js','web.css','keyboard.js','pocketmac.png']:
    (dest/name).write_bytes((source/name).read_bytes())
js=(source/'web.js').read_text().split("show('offline','远程桌面','正在检测主机…');connect();")[0]
assert js.rstrip().endswith('touch=createTouch();')
# All network entry points remain inert even when the calibration window is
# hidden then restored. The WebKit file also has connect-src 'none'.
js=js.replace('function connect(){','function connect(){return;')
cfg=json.loads(subprocess.check_output(['.build/ProfilesTest','--client-json']))
cfg['desktop']=base64.b64encode(Path('.build/desktop.jpg').read_bytes()).decode()
for size in (1920,2880):
    cfg[str(size)]=base64.b64encode(Path(f'.build/desk{size}.jpg').read_bytes()).decode()
for key,name in [('jpeg','motion'),('png','still')]:
    cfg[key]=base64.b64encode(Path(f'.build/{name}.pmr').read_bytes()).decode()
(dest/'web.js').write_text(js+'\nconst calibration='+json.dumps(cfg)+';\n'+Path('Tests/render_check.js').read_text())
PY
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"

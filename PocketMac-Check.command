#!/bin/zsh -f
# Inspect the installed host independently of local work in progress.
# No registrations, screen sharing, desktop events or app bundle modifications.
set -eu
cd "${0:A:h}"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
if (( $# > 1 )); then print -u2 "用法  ./PocketMac-Check.command [本机局域网 IPv4]"; exit 2; fi
mkdir -p .build
reports=$(mktemp -d .build/check.XXXXXX)
failures=0
check_step() {
    local label=$1 log="$reports/$2.log"
    shift 2
    printf '检查 %s … ' "$label"
    if "$@" > "$log" 2>&1; then
        print '通过'
    else
        print '未通过'
        tail -n 8 "$log"
        failures=$((failures+1))
    fi
}
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1" 2>/dev/null || print '未知'; }
installed=PocketMac-Web.app
localVersion=$(version_of "$installed/Contents/Info.plist")
sourceVersion=$(version_of DesktopWeb/Info.plist)
print "已安装 $localVersion    项目源码 $sourceVersion"
print '此检查不请求配对，不开启共享，不向其他应用发送输入。'
check_step '当前主机签名' signature /usr/bin/codesign --verify --strict "$installed"
check_step '本机和局域网页面、实时通道' live python3 -I -B Tests/web_live.py --installed "${1:---auto}"
grep '^http://' "$reports/live.log" || true
candidate=$installed
if [[ "$localVersion" != "$sourceVersion" ]]; then
    print '运行版与源码版本不同，后续离线测试使用候选包。'
    candidate="$reports/staged/PocketMac-Web.app"
    trap 'rm -rf -- "$reports/staged"' EXIT
    check_step '临时构建候选包' build env "POCKETMAC_STAGE_DIR=$reports/staged" /bin/zsh DesktopWeb/build.command --stage
fi
check_step '配置、整屏兼容、飞书双栏与滑动轨迹' layout /bin/zsh Tests/verify-profiles.command --check-phone-compat --check-feishu --check-tracking
check_step '断线恢复、过期和锁屏' recovery /bin/zsh Tests/verify-recovery.command
check_step '键鼠、窗口、画质及网页资源一致性' mobile env "POCKETMAC_APP=$candidate" /bin/zsh Tests/verify-mobile.command
print "日志保存在 $PWD/$reports"
print '真实选屏、第三方应用输入和手机无线链路需另行验证。'
if (( failures )); then print "有 $failures 项未通过，请查看对应日志。"; exit 1; fi
print '服务连通性与离线检查通过。'

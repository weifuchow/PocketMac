#!/bin/zsh -f
set -eu
cd "${0:A:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
print 'PocketMac · 画面设置'
print '仅切换画面参数，不影响配对、窗口、键鼠权限和滚动速度。'
print '手机端建议使用「自适应」画质。'
print
print '1  日常       30 帧，静止 170 毫秒后补高清帧'
print '2  弱网       24 帧，降低滑动时的传输量'
print '3  原版画质   恢复 0.25 最初的画面参数'
print
read -r 'choice?选 1、2 或 3 后按回车，直接回车取消  ' || exit 0
case "$choice" in
  1) selected=daily ;;
  2) selected=weak ;;
  3) selected=original ;;
  *) print '已取消，配置保持原样。'; exit 0 ;;
esac
print '正在校验配置和手机操作…'
log=$(mktemp -t PocketMacTune)
trap 'rm -f "$log"' EXIT
if python3 -I -B Tests/tune_window.py preset "$selected" --apply >"$log" 2>&1; then
  tail -n 1 "$log"
else
  tail -n 6 "$log" >&2
  print -u2 '校验未通过，未切换。请检查项目与测试工具是否完整。'
  exit 1
fi

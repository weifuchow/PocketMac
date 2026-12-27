"""Prepare and check one local profile change. Only --apply edits the active configuration."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIVE = ROOT / 'WindowProfiles.json'


def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('重复字段 ' + key)
        result[key] = value
    return result


def apply_patch(rule, patch):
    # Merge nested layout settings. Remove an individual override with null.
    for key, value in patch.items():
        if value is None:
            rule.pop(key, None)
        elif isinstance(value, dict) and isinstance(rule.get(key, {}), dict):
            apply_patch(rule.setdefault(key, {}), value)
        else:
            rule[key] = value


def main():
    parser = argparse.ArgumentParser(description='先验证全部布局和触摸测试，通过后可原子替换配置。')
    parser.add_argument('target', help='preset、stream、defaults、应用 Bundle ID、.app 路径、apps.ChatGPT 或 apps.Antigravity')
    parser.add_argument('patch', help='preset 用 daily、weak 或 original，其他目标只写需要改动的 JSON 字段。应用覆盖字段设置为 null 可恢复继承。')
    parser.add_argument('--apply', action='store_true', help='通过检查后写入当前配置')
    args = parser.parse_args()
    if LIVE.is_symlink() or not LIVE.is_file():
        parser.error('需要项目中的 WindowProfiles.json 普通文件。')
    before = LIVE.read_bytes()
    config = json.loads(before, object_pairs_hook=unique)
    target = args.target
    if target.endswith('.app') and Path(target).is_dir():
        target = plistlib.loads((Path(target) / 'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
    label = target
    if target == 'preset':
        presets = json.loads((ROOT / 'MotionPresets.json').read_bytes(), object_pairs_hook=unique)
        if args.patch not in ('daily', 'weak', 'original') or args.patch not in presets:
            parser.error('可用档位为 daily、weak、original。')
        patch = presets[args.patch]
        required = {'maxFPS', 'motionSide', 'motionQuality', 'fastHalfScale', 'motionMs', 'refineMs'}
        if not isinstance(patch, dict) or set(patch) != required or None in patch.values():
            parser.error('档位必须包含完整的六个画面参数。')
        target = 'stream'
        label = args.patch
    else:
        patch = json.loads(args.patch, object_pairs_hook=unique)
    if not isinstance(patch, dict) or not patch:
        parser.error('请提供非空 JSON 对象。')
    if target == 'stream':
        if args.apply:
            version = plistlib.loads((ROOT / 'PocketMac-Web.app/Contents/Info.plist').read_bytes())['CFBundleVersion']
            if int(version) < 32 and 'phoneScroll' in patch:
                parser.error('手机扩展屏滚动复用需要主机 0.30 或更高版本。')
            if int(version) < 31 and 'phonePatches' in patch:
                parser.error('手机扩展屏增量画面需要主机 0.29 或更高版本。')
            if int(version) < 30 and 'phoneFPS' in patch:
                parser.error('独立手机屏帧率需要主机 0.28 或更高版本。')
            if int(version) < 29 and set(patch).intersection({'adaptive','slowAckMs','slowSide','phoneScreenWidth'}):
                parser.error('自适应画质和手机扩展屏参数需要主机 0.27 或更高版本。')
            if int(version) < 26 and 'resumePreview' in patch:
                parser.error('重连预览需要主机 0.26 或更高版本。')
            if int(version) < 25:
                parser.error('当前主机暂不支持整屏性能配置，请先切换到 0.25。')
        rule = config.setdefault('stream', {})
    elif target == 'defaults':
        rule = config.setdefault('defaults', {})
    elif target in ('apps.ChatGPT', 'apps.Antigravity'):
        rule = config['apps'][target[5:]]
        keys = set(rule) | ({'y', 'yFraction'} if target == 'apps.ChatGPT' else set())
        if not set(patch).issubset(keys):
            parser.error('未识别的应用侧栏字段。')
        if target == 'apps.ChatGPT' and 'trigger' in patch:
            # A mode change must not reuse the other mode's X coordinate.
            if patch['trigger'] == 'hoverLeft' and rule['trigger'] != 'hoverLeft':
                rule.pop('y', None)
                rule.update(x=1, yFraction=0.5)
            elif patch['trigger'] == 'toggleLeft' and rule['trigger'] != 'toggleLeft':
                rule.pop('yFraction', None)
                rule.update(x=102, y=23)
    else:
        rule = config.setdefault('overrides', {}).setdefault(target, {})
    apply_patch(rule, patch)
    data = (json.dumps(config, ensure_ascii=False, indent=2, allow_nan=False) + '\n').encode()
    with tempfile.TemporaryDirectory(dir=ROOT) as temporary:
        draft = Path(temporary) / 'candidate.json'
        draft.write_bytes(data)
        checked = subprocess.run(['/bin/zsh', 'Tests/verify-profiles.command'], cwd=ROOT,
                                 env={**os.environ, 'POCKETMAC_PROFILES': str(draft)})
        if checked.returncode:
            raise SystemExit('验证未通过，保持原配置。')
        if args.apply:
            if LIVE.is_symlink() or LIVE.read_bytes() != before or draft.read_bytes() != data:
                raise SystemExit('验证期间文件已被修改，保留最新内容。')
            if config == json.loads(before):
                print(label, '已是当前配置，无需替换。')
                return
            draft.chmod(LIVE.stat().st_mode & 0o777)
            os.replace(draft, LIVE)
    print(label, '已写入配置，等待主机加载。' if args.apply else '验证通过，未修改当前配置。')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, KeyError, plistlib.InvalidFileException) as error:
        sys.exit(f'未写入配置。{error}')

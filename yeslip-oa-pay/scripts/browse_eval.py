#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
browse_eval.py — 通过 OpenCode Browse 在 Edge 页面主世界执行 JS（中文/引号/JSON 安全）。

为什么需要它：Windows PowerShell / cmd 直接把含引号、换行、中文的表达式传给 `browse eval`
很容易被 cmd 外壳或参数解析破坏；本脚本用 Python subprocess 的参数列表直接调用 Node +
@opencode/browse 的 cli.mjs，并用 `--world main` 执行页面主世界 JS（可访问 window.WfForm
等页面全局变量）。

用法：
  python browse_eval.py <tab> <js文件> [--timeout 120000]
  echo 'JS代码' | python browse_eval.py <tab> [--timeout 120000]

参数：
  tab        Browse 标签页 id（数字或 tabs new --id 指定的自定义 id）
  js文件     要执行的 JS（文件编码 UTF-8）；省略时从 stdin 读取
  --timeout  毫秒，默认 120000（脚本里的 await/轮询也受此限制）
  --world    默认 main（page 自身 JS 世界）；只有确认不需要页面全局变量时才用 isolated
  --frame    可选：iframe 的 CSS 选择器（在 iframe 内执行）

返回值会解析 JSON 后格式化输出；如果 JS 返回 JSON.stringify(...)，会再展开一层。
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path


def find_cli():
    home = Path.home()
    candidates = [
        Path(os.environ.get('APPDATA', '')) / 'npm' / 'node_modules' / '@opencode' / 'browse' / 'dist' / 'cli.mjs',
        home / 'AppData' / 'Roaming' / 'npm' / 'node_modules' / '@opencode' / 'browse' / 'dist' / 'cli.mjs',
    ]
    cli = next((p for p in candidates if p.exists()), None)
    node = shutil.which('node') or r'C:\Program Files\nodejs\node.exe'
    if not cli or not Path(node).exists():
        raise SystemExit('ERROR: 找不到 node 或 @opencode/browse 的 cli.mjs；请确认已运行 npm i -g @opencode/browse')
    return node, str(cli)


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument('tab')
    ap.add_argument('script', nargs='?')
    ap.add_argument('--timeout', type=int, default=120000)
    ap.add_argument('--world', default='main')
    ap.add_argument('--frame')
    args = ap.parse_args()

    if args.script:
        code = Path(args.script).read_text(encoding='utf-8')
    else:
        code = sys.stdin.read()
    if not code.strip():
        raise SystemExit('ERROR: empty JS script')

    node, cli = find_cli()
    cmd = [
        node, cli, 'eval',
        '--tab', args.tab,
        '--world', args.world,
        '--timeout', str(args.timeout),
        '--expression', code,
    ]
    if args.frame:
        cmd += ['--frame', args.frame]

    r = subprocess.run(cmd, capture_output=True, text=True, encoding='utf-8', errors='replace')
    out = (r.stdout or '').strip()
    if r.returncode != 0:
        msg = (r.stderr or out or 'browse eval failed').strip()
        print('ERROR:', msg[:2000], file=sys.stderr)
        sys.exit(r.returncode or 1)

    try:
        val = json.loads(out)
    except json.JSONDecodeError:
        print(out)
        return

    if isinstance(val, str):
        try:
            inner = json.loads(val)
            print(json.dumps(inner, ensure_ascii=False, indent=2))
            return
        except json.JSONDecodeError:
            print(val)
            return
    print(json.dumps(val, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()

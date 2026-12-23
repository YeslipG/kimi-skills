#!/usr/bin/env python
# -*- coding: utf-8 -*-
r"""
browse_ready.py — 确认 OpenCode Browse 可用；自动以正确文件根目录启动/重启后台 relay 并等待 Edge 扩展连接。

为什么需要它：
  1. relay 未运行时直接调用 CLI 可能因 relay 继承 stdout 管道而挂住，所以这里用分离进程启动。
  2. screenshot/upload 需要 OPENCODE_BROWSER_FILE_ROOTS（桌面、下载、文档、D:\DaliyWork、D:\YeslipW）；
     relay 只在启动时读取该环境变量，因此若现有 relay 不是本脚本用该配置启动的，会后台重启 relay（保留 agent 标签）。

用法：
  python browse_ready.py

退出码 0：Relay running、Extension connected、Browser Edge、文件根目录已配置。
退出码 1：Relay 或扩展不可用，按 stderr 提示处理（例如请用户在 Edge 启用 browse 扩展/重新配对）。
"""
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

CREATE_NEW_PROCESS_GROUP = 0x00000200
DETACHED_PROCESS = 0x00000008
DEFAULT_ROOTS = r'C:\Users\yesli\Desktop;C:\Users\yesli\Downloads;C:\Users\yesli\Documents;D:\DaliyWork;D:\YeslipW'


def find_paths():
    home = Path.home()
    pkg = Path(os.environ.get('APPDATA', '')) / 'npm' / 'node_modules' / '@opencode' / 'browse'
    if not (pkg / 'dist' / 'cli.mjs').exists():
        pkg = home / 'AppData' / 'Roaming' / 'npm' / 'node_modules' / '@opencode' / 'browse'
    cli = pkg / 'dist' / 'cli.mjs'
    exe = pkg / 'node_modules' / '@opencode' / 'browse-windows-x64' / 'bin' / 'browse.exe'
    node = shutil.which('node') or r'C:\Program Files\nodejs\node.exe'
    if not cli.exists() or not Path(node).exists():
        raise SystemExit('ERROR: 找不到 node 或 @opencode/browse；请确认已运行 npm i -g @opencode/browse')
    data_dir = Path(os.environ.get('USERPROFILE', str(home))) / '.local' / 'share' / 'browse'
    data_dir.mkdir(parents=True, exist_ok=True)
    return node, str(cli), str(exe), data_dir


def roots_value():
    return os.environ.get('OPENCODE_BROWSER_FILE_ROOTS') or DEFAULT_ROOTS


def get_status(node, cli):
    r = subprocess.run([node, cli, 'status', '--json'], capture_output=True, text=True,
                       encoding='utf-8', errors='replace', timeout=20)
    if r.returncode != 0:
        return None, (r.stderr or r.stdout or '').strip()
    try:
        return json.loads(r.stdout), ''
    except json.JSONDecodeError:
        return None, r.stdout.strip()[:500]


def summarize(st):
    relay = st.get('relay') or {}
    ext = st.get('extension') or {}
    if 'running' in relay:
        relay_up = bool(relay.get('running'))
    else:
        relay_up = bool(relay.get('pid') or relay.get('instanceId') or st.get('connected'))
    connected = bool(st.get('connected') and (ext.get('connected') or ext.get('browserConnected')))
    return relay_up, connected, relay, ext


def launch_relay(exe, roots):
    env = dict(os.environ)
    env['OPENCODE_BROWSER_FILE_ROOTS'] = roots
    return subprocess.Popen(
        [exe, 'serve'],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        creationflags=CREATE_NEW_PROCESS_GROUP | DETACHED_PROCESS,
        close_fds=True,
        env=env,
    )


def kill_pid(pid):
    if not pid:
        return
    try:
        subprocess.run(['taskkill', '/PID', str(pid), '/T', '/F'], capture_output=True, timeout=10)
    except Exception:
        pass


def main():
    node, cli, exe, data_dir = find_paths()
    roots = roots_value()
    marker = data_dir / 'x2-relay-roots.json'

    st, err = get_status(node, cli)
    if st is None:
        print('ERROR:', err[:1000], file=sys.stderr)
        sys.exit(1)

    relay_up, connected, relay, ext = summarize(st)
    marker_ok = False
    if relay_up and relay.get('pid') and marker.exists():
        try:
            m = json.loads(marker.read_text(encoding='utf-8'))
            marker_ok = int(m.get('pid', 0)) == int(relay['pid']) and m.get('roots') == roots
        except Exception:
            marker_ok = False

    if relay_up and not marker_ok:
        # 让 relay 以带文件根目录的环境重启（relay 会保存并恢复 agent 标签）
        kill_pid(relay.get('pid'))
        for _ in range(20):
            time.sleep(0.25)
            st2, _ = get_status(node, cli)
            if st2 and not (st2.get('relay') or {}).get('running'):
                break
        relay_up = False

    if not relay_up:
        if not Path(exe).exists():
            print('ERROR: 找不到 browse relay 可执行文件:', exe, file=sys.stderr)
            sys.exit(1)
        launch_relay(exe, roots)

    deadline = time.time() + 15
    last = None
    while True:
        last, err = get_status(node, cli)
        if last:
            relay_up, connected, relay, ext = summarize(last)
            if relay_up and connected:
                if relay.get('pid'):
                    try:
                        marker.write_text(json.dumps({'pid': relay['pid'], 'roots': roots}), encoding='utf-8')
                    except Exception:
                        pass
                browsers = ext.get('browsers') or []
                names = ', '.join(b.get('name', str(b)) if isinstance(b, dict) else str(b) for b in browsers)
                print('browse ready: Relay running, extension connected, browser =', names or 'Edge',
                      '| file roots =', roots)
                return
        if time.time() > deadline:
            break
        time.sleep(0.5)

    if not last:
        print('ERROR: 无法读取 browse status:', err[:1000], file=sys.stderr)
    else:
        relay_up, connected, relay, ext = summarize(last)
        print('ERROR: browse 未就绪。'
              f" relay.running={relay_up},"
              f" extension.connected={ext.get('connected')}, pairingState={ext.get('pairingState')}. "
              '请确认 Edge 已打开并启用 browse 扩展；尚未配对时运行 browse install 或 browse pair。',
              file=sys.stderr)
    sys.exit(1)


if __name__ == '__main__':
    main()

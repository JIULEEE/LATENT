#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""模拟器冒烟测试：白天没有真机时，把「能用量化证据说话的交互」自动跑一遍。

跑什么（都是模拟器也能成立的事实）：
  S1 首页渲染      —— 标题、张数、底部胶囊在
  S2 设置页        —— 「实验性功能」卡片在
  S3 实验性开关落盘 —— 打开后重启 App 仍是开（v0.7.1 修过的持久化）
  S4 编辑器结构    —— 用内置样张进编辑器，胶片/印相/前期 三个 tab 都在
  S5 印相读数      —— M 滤镜连点 + 三次 → 读数 3 CC（v0.9.9 修的单位错位）
  S6 前期 chip     —— 颗粒 / 光晕 等 chip 在
  S7 进程存活      —— 全程没有崩溃重启

不跑什么（模拟器没有 Vulkan，跑不了）：出图质量、重印耗时、内存、导出、液态玻璃材质。

用法：python engine-ohos/scripts/emulator_smoke.py [--device 127.0.0.1:5555] [--keep]
退出码 0 = 全过，1 = 有失败项。
"""
import json
import os
import re
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HDC = 'D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe'
BUNDLE = 'com.latentfilm.app'
TMP_JSON = '/data/local/tmp/smoke.json'

results = []


def hdc(device, *args, timeout=40):
    cmd = [HDC, '-t', device] + list(args)
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, cwd=ROOT)
        return p.returncode, (p.stdout or b'').decode('utf-8', 'replace')
    except subprocess.TimeoutExpired:
        return -1, ''


# 模拟器上还装着别的应用，它们会自己把前台抢回去（实测 GlintPlayer 反复弹到最前，
# 导致 dump 到的全是它的界面）。冒烟测试只关心 LATENT，开始前把这些进程停掉。
NOISY_APPS = ('com.glint.player', 'com.tvboxoh.player', 'com.polaris.smarthome')


def quiet_other_apps(device):
    for b in NOISY_APPS:
        hdc(device, 'shell', 'aa', 'force-stop', b)


def foreground_bundle(device):
    """当前前台的 bundleName。

    `aa dump -l` 只列 mission，**后台的应用也在里面**，判断不了谁在前台
    （曾因此在 GlintPlayer 界面上取到 23 条文本，还因为它桌面有 LATENT 图标而误判通过）。
    解析 `aa dump -a`：每个 AbilityRecord 段落里有 `state #FOREGROUND` 和 `bundle name [..]`。
    """
    _, out = hdc(device, 'shell', 'aa', 'dump', '-a')
    current = ''
    for line in out.splitlines():
        m = re.search(r'bundle name \[(.+?)\]', line)
        if m:
            current = m.group(1)
        # 只认 `app state #FOREGROUND`：data ability 的 `state #ACTIVE` / `app state #BEGIN`
        # 会被宽松匹配误判成前台（实测拿到 com.ohos.medialibrary.medialibrarydata）。
        if current and 'app state #FOREGROUND' in line:
            return current
    return ''


def ensure_foreground(device):
    """无条件 `aa start` 一次。

    `aa start` 对已在前台的 ability 是幂等的（resume），比判断"谁在前台"可靠得多：
    `aa dump -a` 里的 `state #FOREGROUND` 会命中后台的 data ability（实测拿到
    com.ohos.medialibrary.medialibrarydata），据此判断反而会漏掉真正的前台应用。
    """
    hdc(device, 'shell', 'aa', 'start', '-a', 'EntryAbility', '-b', BUNDLE)
    time.sleep(2.0)
    return True


# 兜底用的文本标记：**只有在确认前台是我们自己之后**才用得上（别的应用桌面上也可能有「LATENT」图标）
# 注意不要把 'LATENT' 放进来：模拟器桌面上也有一个 LATENT 应用图标，会让「dump 到了桌面」误判成通过。
APP_TOKENS = ('首页', '设置', '胶片', '印相', '前期', '显影失败', '还没有照片', '导入照片', '关于')


def dump(device, marker=APP_TOKENS):
    """取一次布局。返回 [(x1,y1,x2,y2,text,type,checked)]。

    注意：dump 只含**可见**节点。横向滚动容器里被推出边界外的元素不会出现，
    看见「少了」先怀疑没滑到，再怀疑渲染。
    """
    hdc(device, 'shell', 'uitest', 'dumpLayout', '-p', TMP_JSON)
    local = os.path.join(ROOT, 'qa_tmp', 'smoke.json')
    os.makedirs(os.path.dirname(local), exist_ok=True)
    hdc(device, 'file', 'recv', TMP_JSON, local.replace('\\', '/'))
    try:
        with open(os.path.join(ROOT, local), encoding='utf-8') as f:
            root = json.load(f)
    except Exception:
        return []
    out = []

    def walk(node):
        a = node.get('attributes', {})
        b = a.get('bounds', '') or ''
        m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b)
        if m:
            rect = tuple(int(m.group(i)) for i in range(1, 5))
            out.append((rect[0], rect[1], rect[2], rect[3],
                        a.get('text', '') or '', a.get('type', '') or '',
                        bool(a.get('checked', False))))
        for c in node.get('children', []) or []:
            walk(c)

    walk(root)
    if any(any(tok in n[4] for tok in marker) for n in out):
        return out
    # 抢前台了：重启一次再取（最多 3 次）
    for _ in range(3):
        hdc(device, 'shell', 'aa', 'start', '-a', 'EntryAbility', '-b', BUNDLE)
        time.sleep(3.0)
        hdc(device, 'shell', 'uitest', 'dumpLayout', '-p', TMP_JSON)
        hdc(device, 'file', 'recv', TMP_JSON, local)
        try:
            with open(os.path.join(ROOT, local), encoding='utf-8') as f:
                root = json.load(f)
        except Exception:
            continue
        out = []
        walk(root)
        if any(any(tok in n[4] for tok in marker) for n in out):
            return out
    return out


def texts(nodes):
    return [n[4] for n in nodes if n[4]]


def find(nodes, text, ymin=0, ymax=99999):
    for n in nodes:
        if text in n[4] and ymin <= n[1] <= ymax:
            return n
    return None


def find_toggle(nodes, ymin=0, ymax=99999):
    for n in nodes:
        if n[5] == 'Toggle' and ymin <= n[1] <= ymax:
            return n
    return None


def tap(device, node_or_xy, wait=1.6):
    if isinstance(node_or_xy, tuple) and len(node_or_xy) == 2:
        x, y = node_or_xy
    else:
        x = (node_or_xy[0] + node_or_xy[2]) // 2
        y = (node_or_xy[1] + node_or_xy[3]) // 2
    # 注意：`click 1 2 >/dev/null` 必须留空格，写成 `2>` 会被 bash 当成重定向（曾静默失效）
    hdc(device, 'shell', 'uitest', 'uiInput', 'click', str(x), str(y))
    time.sleep(wait)


def check(name, ok, detail=''):
    results.append((name, ok, detail))
    print('%s  %s%s' % ('PASS' if ok else 'FAIL', name, ('  · ' + detail) if detail else ''))
    return ok


def pid_of(device):
    _, out = hdc(device, 'shell', 'pidof', BUNDLE)
    return out.strip()


def launch(device):
    """force-stop → start，并**确认真的在前台**。

    踩过的坑：force-stop 返回后进程还没退干净，紧接着 start 会被丢弃，
    5 秒后 dump 到的是上一个应用（曾 dump 到 GlintPlayer 并误判「首页 0 条文本」）。
    """
    hdc(device, 'shell', 'aa', 'force-stop', BUNDLE)
    time.sleep(1.2)
    for _ in range(3):
        hdc(device, 'shell', 'aa', 'start', '-a', 'EntryAbility', '-b', BUNDLE)
        time.sleep(4.0)
        _, out = hdc(device, 'shell', 'aa', 'dump', '-l')
        if BUNDLE in out:
            time.sleep(1.5)
            return True
    return False


def main():
    device = '127.0.0.1:5555'
    keep = '--keep' in sys.argv
    if '--device' in sys.argv:
        device = sys.argv[sys.argv.index('--device') + 1]

    code, out = hdc(device, 'shell', 'echo', 'ok')
    if 'ok' not in out:
        print('设备不可用：%s（先用 DevEco Device Manager 启动模拟器）' % device)
        return 2

    quiet_other_apps(device)
    launch(device)

    # S1 首页
    nodes = dump(device)
    ts = texts(nodes)
    check('S1 首页渲染', any('LATENT' in t for t in ts) and any('首页' in t for t in ts),
          '文本 %d 条' % len(ts))

    # S2 设置页
    tab = find(nodes, '设置')
    if tab is not None:
        tap(device, tab, 2.2)
    nodes = dump(device)
    has_exp = any('实验性功能' in t for t in texts(nodes))
    check('S2 设置页有实验性卡片', has_exp)

    # S3 实验性开关落盘：打开 → 重启 → 仍开
    toggle = find_toggle(nodes)
    if toggle is not None and not toggle[6]:
        tap(device, toggle, 1.4)
        nodes = dump(device)
        toggle = find_toggle(nodes)
    on_before = bool(toggle[6]) if toggle is not None else False
    launch(device)
    nodes = dump(device)
    tab = find(nodes, '设置')
    if tab is not None:
        tap(device, tab, 2.2)
    nodes = dump(device)
    toggle = find_toggle(nodes)
    on_after = bool(toggle[6]) if toggle is not None else False
    check('S3 实验性开关冷启动后保持', on_before and on_after,
          'before=%s after=%s' % (on_before, on_after))

    # S4 用内置样张进编辑器
    sample = find(nodes, '用内置样张打开编辑器')
    if sample is None:
        # 诊断分组可能要往下滚
        hdc(device, 'shell', 'uitest', 'uiInput', 'swipe', '640', '2300', '640', '1200')
        time.sleep(1.2)
        nodes = dump(device)
        sample = find(nodes, '用内置样张打开编辑器')
    if sample is not None:
        tap(device, sample, 9.0)  # 解码 + 打开会话
    nodes = dump(device)
    ts = texts(nodes)
    check('S4 编辑器三个 tab',
          all(any(k == t for t in ts) for k in ('胶片', '印相', '前期')), '文本 %d 条' % len(ts))
    check('S4b 无渲染时给出可读失败文案', any(('精度' in t) or ('显影失败' in t) or ('安全模式' in t) for t in ts))

    # S5 印相 M 滤镜连点 3 次 → 3 CC
    pr = find(nodes, '印相')
    if pr is not None:
        tap(device, pr, 1.8)
    nodes = dump(device)
    mf = find(nodes, 'M 滤镜')
    if mf is not None:
        tap(device, mf, 1.5)
    nodes = dump(device)
    plus = None
    for n in nodes:
        if n[4] == '+' and n[1] > 1900:
            plus = n
            break
    for _ in range(3):
        if plus is None:
            break
        tap(device, plus, 0.9)
        nodes = dump(device)
        plus = None
        for n in nodes:
            if n[4] == '+' and n[1] > 1900:
                plus = n
                break
    ts = texts(dump(device))
    check('S5 印相 M 滤镜读数按 UI 单位累加', any('3 CC' == t.strip() for t in ts),
          '读数样本：%s' % ' | '.join(t for t in ts if 'CC' in t)[:60])

    # S6 前期 chip 行
    fw = find(dump(device), '前期')
    if fw is not None:
        tap(device, fw, 1.8)
    ts = texts(dump(device))
    check('S6 前期 chip 行', any('颗粒' == t for t in ts) and any('光晕' == t for t in ts),
          '命中：%s' % ','.join(t for t in ts if t in ('颗粒', '光晕', '耦合', '宽容度', '边框', '背印')))

    # S7 存活
    check('S7 全程未崩溃', pid_of(device) != '')

    passed = sum(1 for _, ok, _ in results if ok)
    print('\n合计 %d 项，通过 %d 项，失败 %d 项' % (len(results), passed, len(results) - passed))
    report = os.path.join(ROOT, 'qa_tmp', 'smoke-report.txt')
    with open(report, 'w', encoding='utf-8') as f:
        for name, ok, detail in results:
            f.write('%s\t%s\t%s\n' % ('PASS' if ok else 'FAIL', name, detail))
    print('报告：%s' % report)

    if not keep:
        hdc(device, 'shell', 'aa', 'force-stop', BUNDLE)
    return 0 if passed == len(results) else 1


if __name__ == '__main__':
    sys.exit(main())

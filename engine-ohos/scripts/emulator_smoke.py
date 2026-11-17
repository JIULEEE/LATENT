#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""模拟器冒烟测试：白天没有真机时，把「能用量化证据说话的交互」自动跑一遍。

跑什么（都是模拟器也能成立的事实，对齐 0.59.x UI）：
  S1 首页渲染      —— 标题「潜影」、底部胶囊（首页/市场/设置）在
  S2 设置页        —— 「胶片边框与日期背印」实验性开关入口在，并读出当前状态
  S3 实验性开关落盘 —— 真改一次状态 → 冷启动 → 仍是改后的状态（v0.7.1 修过的持久化）
  S4 编辑器结构    —— 用内置样张进编辑器（设置 → 关于 → 高级与诊断），
                      底部胶囊 材料/印相/前期/调色 四个 tab 都在
  S5 印相读数      —— 滤镜组 M 滤镜 + 连点三次 → 读数 0→3 CC（v0.9.9 修的单位错位）
  S6 前期 chip     —— 颗粒 / 光晕 等 chip 在
  S7 进程存活      —— 全程没有崩溃重启

不跑什么（模拟器没有 Vulkan，跑不了）：出图质量、重印耗时、内存、导出、液态玻璃材质。

历史断言为何改（0.59.1）：
  - 设置页已无「实验性功能」卡片：开关改名为「胶片边框与日期背印」，仍在设置页
    （AboutDetailPage 里没有实验性开关；`S6Settings.ets` 注释里的「关于」清单是旧注释）。
  - 编辑器顶部 tab 由 胶片/印相/前期 改为 材料/印相/前期/调色（胶片降为材料页的子 tab）。
  - 「用内置样张打开编辑器」从设置页搬进了 关于 → 高级与诊断，导航路径相应变长。
  - 印相页读数把数值与单位拆成两个 Text（'3' + ' CC'），不再是一整串 '3 CC'。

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

# dumpLayout 必须落到 qa_tmp 下。**不能给 hdc 绝对 Windows 路径**：
# hdc 会把它拼到 cwd 后面（D:\...\D:/...），返回码仍是 0、只打印一行 [Fail]，
# 于是 json.load 读到上一次留下的旧文件 —— 曾让 S1 拿 11 月 4 日的首页假绿。
LOCAL_REL = 'qa_tmp/smoke.json'
LOCAL_ABS = os.path.join(ROOT, 'qa_tmp', 'smoke.json')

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
# 不要把 'LATENT' / '潜影' 放进来：模拟器桌面上的应用图标标签就叫「潜影」（2026-11 实测 dump 到
# 桌面时 texts = ['联系人','聆境','闻啼','听隅','潜影',...]），放进来会让「dump 到了桌面」误判成通过。
# 这里只放**应用内部才有**的导航/标题词：桌面上没有「首页 / 市场 / 设置」这三个页签。
APP_TOKENS = ('首页', '市场', '设置', '胶片', '印相', '前期', '显影失败', '还没有照片', '导入照片', '关于')


def _parse_nodes(root):
    """把 dumpLayout 的树拍平成 [(x1,y1,x2,y2,text,type,checked)]。"""
    out = []

    def walk(node):
        a = node.get('attributes', {})
        b = a.get('bounds', '') or ''
        m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b)
        if m:
            rect = tuple(int(m.group(i)) for i in range(1, 5))
            out.append((rect[0], rect[1], rect[2], rect[3],
                        a.get('text', '') or '', a.get('type', '') or '',
                        as_bool(a.get('checked', False))))
        for c in node.get('children', []) or []:
            walk(c)

    walk(root)
    return out


def as_bool(v):
    """dumpLayout 的 checked 是**字符串** 'true'/'false'。

    直接 `bool('false')` 是 True（非空字符串）——原脚本因此把所有开关都读成开，
    S3「冷启动后仍为开」永远假绿。这里统一转换。
    """
    if isinstance(v, str):
        return v.strip().lower() == 'true'
    return bool(v)


def _recv_layout(device):
    """取回 /data/local/tmp/smoke.json。失败返回 None，绝不读旧文件。"""
    os.makedirs(os.path.dirname(LOCAL_ABS), exist_ok=True)
    if os.path.exists(LOCAL_ABS):
        try:
            os.remove(LOCAL_ABS)
        except OSError:
            return None
    _, out = hdc(device, 'file', 'recv', TMP_JSON, LOCAL_REL)
    if 'FileTransfer finish' not in out or not os.path.exists(LOCAL_ABS):
        return None
    try:
        with open(LOCAL_ABS, encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return None


def _has_marker(nodes, marker):
    return any(any(tok in n[4] for tok in marker) for n in nodes)


def dump(device, marker=APP_TOKENS):
    """取一次布局。返回 [(x1,y1,x2,y2,text,type,checked)]。

    注意：dump 只含**可见**节点。横向滚动容器里被推出边界外的元素不会出现，
    看见「少了」先怀疑没滑到，再怀疑渲染。
    """
    hdc(device, 'shell', 'uitest', 'dumpLayout', '-p', TMP_JSON)
    root = _recv_layout(device)
    if root is None:
        return []
    out = _parse_nodes(root)
    if _has_marker(out, marker):
        return out
    # 抢前台了：重启一次再取（最多 3 次）
    for _ in range(3):
        hdc(device, 'shell', 'aa', 'start', '-a', 'EntryAbility', '-b', BUNDLE)
        time.sleep(3.0)
        hdc(device, 'shell', 'uitest', 'dumpLayout', '-p', TMP_JSON)
        root = _recv_layout(device)
        if root is None:
            continue
        out = _parse_nodes(root)
        if _has_marker(out, marker):
            return out
    return out


def texts(nodes):
    return [n[4] for n in nodes if n[4]]


def find(nodes, text, ymin=0, ymax=99999):
    for n in nodes:
        if text in n[4] and ymin <= n[1] <= ymax:
            return n
    return None


def find_exact(nodes, text, ymin=0, ymax=99999):
    for n in nodes:
        if n[4].strip() == text and ymin <= n[1] <= ymax:
            return n
    return None


def find_toggle(nodes, ymin=0, ymax=99999):
    for n in nodes:
        if n[5] == 'Toggle' and ymin <= n[1] <= ymax:
            return n
    return None


def toggle_for(nodes, label):
    """取 label 所在行右侧的 Toggle。

    Toggle 节点没有 text，只能按纵向重叠匹配：设置页每行左侧是标题/副标题，
    右侧是开关，同一行的 y 区间一定相交。
    """
    t = find(nodes, label)
    if t is None:
        return None
    for n in nodes:
        if n[5] == 'Toggle' and not (n[3] < t[1] or n[1] > t[3]):
            return n
    return None


def swipe_up(device, wait=1.2):
    """内容向上滑（看页面下半部分）。"""
    hdc(device, 'shell', 'uitest', 'uiInput', 'swipe', '640', '2400', '640', '900')
    time.sleep(wait)


def scroll_until(device, text, max_swipes=8, ymin=120, ymax=2400):
    """滑到 text 出现在可点区域（标题下方、底部胶囊上方）。

    返回 (nodes, node)；找不到时 node 为 None。
    """
    nodes = dump(device)
    node = find(nodes, text, ymin, ymax)
    for _ in range(max_swipes):
        if node is not None:
            return nodes, node
        swipe_up(device)
        nodes = dump(device)
        node = find(nodes, text, ymin, ymax)
    return nodes, node


def tap_tab(device, nodes, label, wait=1.8):
    """点底部胶囊。底部导航文本 y≈2633，标题同名文本 y≈148，用 y>2400 区分。"""
    tab = find_exact(nodes, label, ymin=2400)
    if tab is None:
        tab = find(nodes, label, ymin=2400)
    if tab is not None:
        tap(device, tab, wait)
    return tab is not None


def tap(device, node_or_xy, wait=1.6):
    if isinstance(node_or_xy, tuple) and len(node_or_xy) == 2:
        x, y = node_or_xy
    else:
        x = (node_or_xy[0] + node_or_xy[2]) // 2
        y = (node_or_xy[1] + node_or_xy[3]) // 2
    # 注意：`click 1 2 >/dev/null` 必须留空格，写成 `2>` 会被 bash 当成重定向（曾静默失效）
    hdc(device, 'shell', 'uitest', 'uiInput', 'click', str(x), str(y))
    time.sleep(wait)


def tap_toggle(device, toggle, label='胶片边框与日期背印', wait=1.6):
    """点开关并**回读**，没变化就重试（最多 3 次）。

    坑：滚动惯性还没停就点，点击会落在滚动容器上被吃掉（实测点开关中心毫无反应，
    截图确认状态没动）。回读重试比猜坐标可靠。
    """
    before = toggle[6]
    for _ in range(3):
        tap(device, toggle, wait)
        nodes = dump(device)
        current = toggle_for(nodes, label)
        if current is None:
            return None
        if current[6] != before:
            return current
        toggle = current
    return toggle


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


def open_settings(device):
    """回首页 → 点「设置」页签 → 返回设置页 nodes。"""
    nodes = dump(device)
    if not tap_tab(device, nodes, '设置', 2.2):
        # 可能停在别的页：再 dump 一次重试
        nodes = dump(device)
        tap_tab(device, nodes, '设置', 2.2)
    return dump(device)


def open_experimental_rows(device):
    """在设置页滑到「胶片边框与日期背印」，返回 (nodes, row, toggle)。"""
    nodes = open_settings(device)
    nodes, row = scroll_until(device, '胶片边框与日期背印')
    toggle = toggle_for(nodes, '胶片边框与日期背印') if row is not None else None
    return nodes, row, toggle


def read_m_filter_value(nodes):
    """读滤镜读数。0.59.x 把数值与单位拆成两个 Text：('3', ' CC')。

    返回 (数值文本, 单位文本)；找不到时单位文本为 ''。
    """
    unit = None
    for n in nodes:
        if n[4].strip() == 'CC':
            unit = n
            break
    if unit is not None:
        best = None
        for n in nodes:
            s = n[4].strip()
            if not re.match(r'^-?\d+(\.\d+)?$', s):
                continue
            # 与单位同一行，且在单位左侧。
            # 注意布尔别写反：不重叠（无纵向交集）或跑到单位右侧的都要跳过，
            # 否则会把状态栏时钟的「53」当成读数（0.59.1 实测踩过）。
            no_overlap = n[3] < unit[1] or n[1] > unit[3]
            if no_overlap or n[2] > unit[0] + 4:
                continue
            if best is None or n[2] > best[2]:
                best = n
        return ((best[4].strip() if best is not None else ''), 'CC')
    # 兼容单位与数值写在同一 Text 的版本
    for n in nodes:
        m = re.match(r'^\s*(-?\d+(?:\.\d+)?)\s*CC\s*$', n[4])
        if m:
            return (m.group(1), 'CC')
    return ('', '')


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
    check('S1 首页渲染', any('潜影' in t for t in ts) and any('首页' in t for t in ts),
          '文本 %d 条' % len(ts))

    # S2 设置页：实验性开关入口（0.59.x 标题为「胶片边框与日期背印」）
    nodes, row, toggle = open_experimental_rows(device)
    has_entry = row is not None and toggle is not None
    check('S2 设置页有实验性开关入口', has_entry,
          '行=%s 开关=%s' % ('有' if row is not None else '无',
                           ('on' if toggle is not None and toggle[6] else
                            'off') if toggle is not None else '无'))

    # S3 实验性开关落盘：真改状态 → 冷启动 → 仍是改后的状态
    original = bool(toggle[6]) if toggle is not None else False
    changed = original
    after = original
    if toggle is not None:
        toggle = tap_toggle(device, toggle, wait=1.8)
        changed = bool(toggle[6]) if toggle is not None else original
        launch(device)
        nodes, row, toggle = open_experimental_rows(device)
        after = bool(toggle[6]) if toggle is not None else changed
        # 还原现场，避免把用户设置留在测试值
        if toggle is not None and after != original:
            tap_toggle(device, toggle, wait=1.6)
    check('S3 实验性开关冷启动后保持',
          toggle is not None and changed != original and after == changed,
          'original=%s changed=%s after_restart=%s' % (original, changed, after))

    # S4 用内置样张进编辑器：设置 → 关于 → 高级与诊断 → 用内置样张打开编辑器
    nodes = open_settings(device)
    nodes, about = scroll_until(device, '关于')
    if about is not None:
        tap(device, about, 2.2)
    nodes, sample = scroll_until(device, '用内置样张打开编辑器', max_swipes=10)
    if sample is not None:
        tap(device, sample, 12.0)  # 解码 + 打开会话
    nodes = dump(device)
    ts = texts(nodes)
    check('S4 编辑器四个 tab',
          all(any(k == t.strip() for t in ts) for k in ('材料', '印相', '前期', '调色')),
          '文本 %d 条' % len(ts))
    check('S4b 无渲染时给出可读失败文案',
          any(('精度' in t) or ('显影失败' in t) or ('安全模式' in t) or ('不支持引擎渲染' in t)
              for t in ts))

    # S5 印相 M 滤镜连点 3 次 → 3 CC
    nodes = dump(device)
    tap_tab(device, nodes, '印相', 1.8)
    nodes = dump(device)
    group = find_exact(nodes, '滤镜', ymin=2400, ymax=2600)
    if group is not None:
        tap(device, group, 1.6)
    nodes = dump(device)
    zero = find_exact(nodes, '归零', ymin=1800, ymax=2300)
    if zero is not None:
        tap(device, zero, 1.2)
    value, unit = read_m_filter_value(dump(device))
    for _ in range(3):
        nodes = dump(device)
        plus = find_exact(nodes, '+', ymin=1800, ymax=2300)
        if plus is None:
            break
        tap(device, plus, 0.9)
    nodes = dump(device)
    value, unit = read_m_filter_value(nodes)
    check('S5 印相 M 滤镜读数按 UI 单位累加', value == '3' and unit == 'CC',
          '读数=%s %s（期望 3 → CC）' % (value or '?', unit or '?'))

    # S6 前期 chip 行
    nodes = dump(device)
    tap_tab(device, nodes, '前期', 1.8)
    ts = texts(dump(device))
    check('S6 前期 chip 行', any('颗粒' == t.strip() for t in ts) and any('光晕' == t.strip() for t in ts),
          '命中：%s' % ','.join(t for t in ts if t.strip() in ('颗粒', '光晕', '高光阴影', '光学', '局部')))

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

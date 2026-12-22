#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""pins 派生器（T-20261204-12 · 舰长 2026-12-04 §12-① 乙案）

================================================================
这个脚本是什么
================================================================
`pins.json` 是注入面全部 `len + fnv` 冻结值的**单一真源**。本脚本负责
把它从 `lib/` 当次重算出来（`--write`），或验证盘上的它仍可复现（`--check`）。

================================================================
为什么「乙案」是跑 6 个 anchor 测试，而不是新写一个 dart 工具
================================================================
`progressive_diagnosis.dart` / `chunk_prompt.dart` 依赖 Flutter（`dart:ui`），
纯 `dart run` 起不来（`tool/dump_chunk_prompt_runner.dart:3-8` 已踩过）。
现有 6 个 `test/services/*_anchor_test.dart` 的**写模式**已经是「从 lib 当次
重算 + 序列化落盘」的现成计算臂 ⇒ 复用它，不新增第二套计算逻辑。

================================================================
★ 汇总源为什么要读「刚写出的快照」而不是 stdout（与 §12-① 字面的偏差，已在回执点名）
================================================================
写模式的打印串**不含**逐键 `len/fnv`：
  - `skill_prompt_anchor_test.dart:665-674` 只打路径 + 计数 + 告警；
  - `l3_entry_anchor_test.dart:383-393` 同上；
  - 唯一逐键串在 `prompt_const_anchor_test.dart:725`（8 条常量）。
264 键里 256 键在 stdout 上**根本不存在**，硬解析会得到一份残缺的 pins.json。
⇒ 汇总源 = **同一条命令里刚被写模式重算并写出的快照**（本次运行产物），
   而不是「上一代人写的冻结值」。区别是可判定的：
     · pins 的输入是「本命令第 1 步刚算出来的东西」；
     · 恒真判据的输入是「盘上早就在的旧文件」。
   两条臂的独立性由 `--check` 保证（见下）。

================================================================
`--check` 的语义（fail-closed · 复现面 = 等值键）
================================================================
两段，任一不过即 rc=1：
  ① **read 臂**：跑同样 6 个测试的**只读模式**（不设 UPDATE_SNAPSHOTS）⇒ 测试自己
     拿 lib 当次算出的值与快照比 ⇒ 绿 ⇒ `lib == 快照`（254+ 键）。
  ② **真源臂**：`pins.json` 的等值键 vs 快照值逐键比 ⇒ 绿 ⇒ `pins == 快照`。
  合起来 `lib == pins`；`non_equality` 的键**不在复现面**（它们的 pin 是限额/派生，
  语义上不等于实测，见报批稿 §2.2-b）。
  ★ 手改快照 ⇒ ① 红；手改 pins.json ⇒ ② 红。两处都改而 lib 不变 ⇒ ① 红。
  ★ 本批**不**承诺「改 lib 不重冻 ⇒ 门禁 18 红」——那是 `T-20261204-10`
    （门禁 18 改读当次实测）的事，§12 已裁本批不动（216 条缺口见 `T-20261204-17`）。

================================================================
60 s 门槛（§12-① 绝对秒数）
================================================================
`--write` 实测墙钟 > 60 s ⇒ **不写 pins.json**、rc=2、把读数打进 meta 供事后核。
门槛是「人工重钉一次愿意等」的经验线；`--write` 不进 `gate.sh`，故不用相对口径。

================================================================
`--write` 变更审计（T-20261204-18 · 舰长 2026-12-04「不回退，补审计」）
================================================================
【为什么要有】`--write` 没有批准守卫：一条命令就能把 pins 刷成当前 lib 值。
这不是新漏洞（重冻通路本就得经人手），而是 `-12` 把「判据面」收拢到 pins.json 后
**风险等级上升**——盘上 pins 与 lib 之间不再有人工可核的中间层。
故让「这次改了什么」**必然可见**，而不是禁止重算（禁不了，也不该禁）。

四条纪律（对应卡面 AC）：
  ① 逐键打印 `旧值 → 新值` + 按组计数（组 = 键的第一段，如 skill_prompt / chunk_message）。
  ② `meta.last_write` 记 `ts / keys_changed / 变更清单 sha256 + 路径`；完整清单落
     `outputs/pins_write/`（`.gitignore` 的 `outputs/` 已覆盖，不入库）。
  ③ **幂等**：三处（pins / derived / non_equality）零差异 ⇒ **不写 pins.json、不重打
     快照指纹**。理由：`meta.derive_wall_s` 每轮都变，若「总写」则每次 `--write` 都把
     `pins.json` 弄脏、「什么都没改」与「改了一堆」在 diff 上无从区分。
  ④ 0 变更**必须明说**（`0 变更`），不许静默——静默的「没变」与「没跑」同形。

★ 审计不是守卫：它不判断改动该不该批准，只让改动**可被复核**。
  批准仍然靠人看这份 diff 与清单（本脚本不提供 `--yes` / 环境变量跳过口）。
"""

import hashlib
import io
import json
import os
import shutil
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PINS_PATH = os.path.join(ROOT, 'pins.json')
SNAPSHOT_DIR = os.path.join(ROOT, 'test', 'snapshots')
THRESHOLD_S = 60.0
# 变更清单落点：`yuesheng-flutter/.gitignore:75` 的 `outputs/` 已覆盖 ⇒ 不入库。
AUDIT_DIR = os.path.join(ROOT, 'outputs', 'pins_write')

# 6 个 anchor 测试 = 计算臂（乙案）。teaching_loop_snapshot.json 无 pinfield，
# 不在本表；injection_segments_anchor.json 由 msg-seq 测试同批写出。
TESTS = [
    'test/services/skill_prompt_anchor_test.dart',
    'test/services/chat_service_message_sequence_anchor_test.dart',
    'test/services/l3_entry_anchor_test.dart',
    'test/services/prompt_const_anchor_test.dart',
    'test/services/chunk_message_anchor_test.dart',
    'test/services/student_profile_anchor_test.dart',
]

# 派生覆盖的 7 份快照（teaching_loop 无数值 pin ⇒ 排除）
SNAPSHOTS = [
    'skill_prompt_anchor.json',
    'message_sequence_anchor.json',
    'prompt_const_anchor.json',
    'l3_entry_anchor.json',
    'injection_segments_anchor.json',
    'chunk_message_anchor.json',
    'student_profile_anchor.json',
]

# §2.2-b 登记的 9 条「pin ≠ 实测」键：它们的 pin 是**限额**（上限/下限），不是冻结读数，
# 故不进等值面。值取**盘上现行限额**（不改判据强度：64428 仍是 64428）。
NON_EQUALITY = {
    'skill_prompt.prompt.beginner_gentle': {'kind': 'ceiling', 'limit': 64428},
    'skill_prompt.prompt.beginner_yuesheng': {'kind': 'ceiling', 'limit': 64394},
    'skill_prompt.prompt.beginner_sensei': {'kind': 'ceiling', 'limit': 64262},
    'skill_prompt.prompt.beginner_p1_yuesheng': {'kind': 'ceiling', 'limit': 64085},
    'skill_prompt.prompt.beginner_p3_yuesheng': {'kind': 'ceiling', 'limit': 65868},
    'skill_prompt.prompt.beginner_p4_yuesheng': {'kind': 'ceiling', 'limit': 65868},
    'skill_prompt.prompt.none_p0_yuesheng': {'kind': 'ceiling', 'limit': 30052},
    'prompt_const.kChunkSystemPrompt': {'kind': 'floor', 'limit': 3000},
    'prompt_const.chunkExceptionGuideBlock': {'kind': 'floor', 'limit': 2000},
}

# §12-附注2：MERGE 是全脚本唯一「从源码算」的判据 ⇒ 进 pins 用 derived_from 指针。
MERGE_KEY = '_kMergeOutputRequirement'
MERGE_SRC = 'lib/services/progressive_diagnosis.dart'
# T-20261221-01（2026-12-22）：`_kMergeOutputRequirement` 的顶层字段名改由
# DiagnosisFields 声明插值后，**源码字面量 ≠ 运行期串** ⇒ derive_merge 改读
# **运行期**产物快照的「输出结构说明」段（与 check_prompt_volume.py 的
# MERGE_REDLINE 同一通道、同一对锚点）；快照由
# test/services/merge_prompt_runtime_snapshot_test.dart 逐字符 fail-closed 校验。
MERGE_PROMPT_SNAPSHOT = os.path.join(
    ROOT, 'test', 'snapshots', 'merge_prompt_runtime.txt')
_MERGE_SECTION_HEAD = '输出结构说明（下面两部分缺任一，合并解析会失败）：'
_MERGE_SECTION_TAIL = '请输出标准诊断格式，包含 [YS_DIAGNOSIS] 和 [/YS_DIAGNOSIS] 标记。'


def _kv(node, lk, fk):
    return (node.get(lk), node.get(fk))


def flatten(name, node, out, prefix=''):
    """把一个快照摊成 `键 -> (len, fnv)`；blocks 面挂在同一键的 `blocks` 子对象上
    （不另算一键：264 键的口径里，一条消息就是一条 pin）。"""
    base = name[:-len('_anchor.json')] if name.endswith('_anchor.json') else name[:-5]
    if isinstance(node, dict):
        if 'len' in node and 'fnv' in node:
            key = f'{base}.{prefix}' if prefix else base
            rec = {'len': node['len'], 'fnv': node['fnv']}
            if 'blocksLen' in node and 'blocksFnv' in node:
                rec['blocks'] = {'len': node['blocksLen'], 'fnv': node['blocksFnv']}
            out[key] = rec
            return
        if 'length' in node and 'hash' in node:  # student_profile 的字段名
            key = f'{base}.{prefix}' if prefix else base
            out[key] = {'len': node['length'], 'fnv': node['hash']}
            return
        for k, v in node.items():
            if k == 'meta':
                continue
            flatten(name, v, out, f'{prefix}.{k}' if prefix else k)
    elif isinstance(node, list):
        for i, v in enumerate(node):
            flatten(name, v, out, f'{prefix}[{i}]')


def collect():
    pins = {}
    for name in SNAPSHOTS:
        path = os.path.join(SNAPSHOT_DIR, name)
        with io.open(path, encoding='utf-8') as f:
            flatten(name, json.load(f), pins)
    return pins


def run_tests(update):
    env = dict(os.environ)
    if update:
        env['UPDATE_SNAPSHOTS'] = 'true'
    else:
        env.pop('UPDATE_SNAPSHOTS', None)
    # Windows 上 flutter 是 .bat 垫片，CreateProcess 不能直接起 ⇒ 走 shell 形式
    exe = shutil.which('flutter') or 'flutter'
    cmd = [exe, 'test'] + TESTS
    t0 = time.time()
    p = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, shell=(os.name == 'nt'))
    dt = time.time() - t0
    out = p.stdout.decode('utf-8', 'replace')
    return p.returncode, dt, out


def stamp_generator(pins_fnv):
    """给 7 份快照的 meta 打生成器指纹（只加字段，不删键、不动值）。"""
    changed = 0
    for name in SNAPSHOTS:
        path = os.path.join(SNAPSHOT_DIR, name)
        with io.open(path, encoding='utf-8') as f:
            d = json.load(f)
        meta = d.setdefault('meta', {})
        gen = {
            'tool': 'tool/pins_derive.py',
            'pins_schema': 1,
            'pins_keys_fnv': pins_fnv,
        }
        if meta.get('generator') != gen:
            meta['generator'] = gen
            # newline='' ：按 '\n' 原样写（不要让 Windows 文本模式翻成 CRLF，
            # 否则每份快照都会整文件变行尾 ⇒ diff 里出现与被测值无关的噪声）
            with io.open(path, 'w', encoding='utf-8', newline='') as f:
                f.write(json.dumps(d, ensure_ascii=False, indent=2) + '\n')
            changed += 1
        # 回读：写坏了立刻报（写入成功 ≠ 内容完整）
        with io.open(path, encoding='utf-8') as f:
            json.load(f)
    return changed


def fnv_hex(s):
    h = 0xcbf29ce484222325
    for b in s.encode('utf-8'):
        h ^= b
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return format(h, 'x')


def fnv1a64_dart(s):
    """与 check_prompt_volume.py:_fnv1a64_dart 逐位同实现（UTF-16 codeUnits 口径）。"""
    h = 0xcbf29ce484222325
    for ch in s:
        cu = ord(ch)
        if cu > 0xFFFF:
            cp = cu - 0x10000
            for su in (0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF)):
                h ^= su
                h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
            continue
        h ^= cu
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return hex(h & 0x7FFFFFFFFFFFFFFF)[2:]


def derive_merge():
    """MERGE 常量：全脚本唯一的派生判据（§12-附注2）。

    存进 `derived` 的是**已批准读数 + derived_from 指针**：判据需要一个比较对象
    （上限 + 字节指纹），只存指针会让这一条**失去判据**（= 把门禁改松），
    而 `derived_from` 让「这个数从哪来」第一次可机器核对。

    T-20261221-01：改读**运行期** merge prompt 快照的「输出结构说明」段
    （旧实现用正则从源码抠 `const String _kMergeOutputRequirement = '''…'''`
    字面量；字段名改为 `${DiagnosisFields.…}` 插值后源码串 ≠ 运行期串，
    会算出错的 len/fnv）。缺快照 / 锚点不命中 ⇒ fail-closed。
    """
    if not os.path.exists(MERGE_PROMPT_SNAPSHOT):
        raise SystemExit('[pins] MERGE 运行期快照缺失：%s ⇒ 派生不可判（fail-closed）'
                         % MERGE_PROMPT_SNAPSHOT)
    with io.open(MERGE_PROMPT_SNAPSHOT, encoding='utf-8') as f:
        s = f.read()
    i = s.find(_MERGE_SECTION_HEAD)
    j = s.find(_MERGE_SECTION_TAIL)
    if i < 0 or j < 0 or j < i:
        raise SystemExit('[pins] MERGE 运行期快照锚点未命中（head=%d tail=%d）⇒ 派生不可判（fail-closed）'
                         % (i, j))
    body = s[i:j + len(_MERGE_SECTION_TAIL)]
    return {'derived_from': MERGE_SRC, 'len': len(body), 'fnv': fnv1a64_dart(body)}


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def snapshot_digest():
    """7 份快照的 sha256 —— 判断「写模式这一跑，把盘上快照改了吗」。

    为什么需要：写模式会**重写**快照（从 lib 重算）。若有人手改过快照，
    这一跑会把它修回去，而 pins 三处可能零差异 ⇒「0 变更」不等于
    「盘上一个字节都没动」。这行读数就是那句免责。
    """
    out = {}
    for name in SNAPSHOTS:
        path = os.path.join(SNAPSHOT_DIR, name)
        if os.path.exists(path):
            with open(path, 'rb') as f:
                out[name] = sha256_bytes(f.read())
    return out


def _canon(rec):
    return json.dumps(rec, ensure_ascii=False, sort_keys=True)


def diff_section(old, new):
    """逐键 diff：返回 [(key, 旧值|None, 新值|None)]，键有序。"""
    out = []
    for k in sorted(set(old) | set(new)):
        a, b = old.get(k), new.get(k)
        if a is None:
            out.append((k, None, b))
        elif b is None:
            out.append((k, a, None))
        elif _canon(a) != _canon(b):
            out.append((k, a, b))
    return out


def _group(key):
    return key.split('.')[0] if '.' in key else '(derived)'


def _fmt_rec(rec):
    if rec is None:
        return '（无）'
    parts = []
    for f in ('len', 'fnv', 'kind', 'limit', 'derived_from'):
        if f in rec:
            parts.append('%s=%s' % (f, rec[f]))
    blk = rec.get('blocks')
    if isinstance(blk, dict):
        parts.append('blocks(len=%s,fnv=%s)' % (blk.get('len'), blk.get('fnv')))
    return ' '.join(parts) if parts else _canon(rec)


def report_changes(title, changes):
    """打印一段 diff：分组计数（哪几组各几键）+ 逐键 `旧值 → 新值`。"""
    groups = {}
    for k, _, _ in changes:
        g = _group(k)
        groups[g] = groups.get(g, 0) + 1
    added = sum(1 for _, a, _ in changes if a is None)
    removed = sum(1 for _, _, b in changes if b is None)
    print('[pins]   %s：%d 键变更（新增 %d / 删除 %d / 改值 %d）'
          % (title, len(changes), added, removed, len(changes) - added - removed))
    for g in sorted(groups):
        print('[pins]     组 %-18s %d 键' % (g, groups[g]))
    for k, a, b in changes:
        print('[pins]     %s: %s → %s' % (k, _fmt_rec(a), _fmt_rec(b)))
    return groups


def write_manifest(ts, sections):
    """完整变更清单落 outputs/pins_write/（gitignore 覆盖），返回 (相对路径, sha256)。"""
    os.makedirs(AUDIT_DIR, exist_ok=True)
    name = 'pinwrite-%s.jsonl' % ts
    rel = 'outputs/pins_write/%s' % name
    lines = []
    for section, changes in sections:
        for k, a, b in changes:
            lines.append(json.dumps({'section': section, 'key': k,
                                     'old': a, 'new': b},
                                    ensure_ascii=False, sort_keys=True))
    data = ('\n'.join(lines) + '\n').encode('utf-8') if lines else b''
    with open(os.path.join(AUDIT_DIR, name), 'wb') as f:
        f.write(data)
    return rel, sha256_bytes(data)


def report_snapshots(snap_before):
    """收尾读数：盘上 7 份快照相对本次运行前，**最终**有没有变。

    为什么是「最终」：写模式会先把快照整体重写（那一版不含 `meta.generator`），
    再由 `stamp_generator` 盖章恢复 ⇒ 中途必然全变。只有终态字节能回答
    「盘上到底改没改」，也只有它配得上「逐字节一致」这句话。
    """
    final = snapshot_digest()
    changed = sorted(n for n in SNAPSHOTS if snap_before.get(n) != final.get(n))
    if changed:
        print('[pins] 快照盘上终态：%d 份被改动（%s）'
              % (len(changed), '、'.join(changed)))
    else:
        print('[pins] 快照盘上终态：%d 份逐字节一致' % len(SNAPSHOTS))
    return changed


def do_write():
    old_body = None
    if os.path.exists(PINS_PATH):
        with io.open(PINS_PATH, encoding='utf-8') as f:
            old_body = json.load(f)
    snap_before = snapshot_digest()

    rc, dt, out = run_tests(update=True)
    if rc != 0:
        print(out[-4000:])
        print(f'[pins] 写模式失败 rc={rc}，pins.json **未写**')
        return 2
    print(f'[pins] 写模式完成，墙钟 {dt:.1f}s（门槛 {THRESHOLD_S:.0f}s）')
    if dt > THRESHOLD_S:
        print(f'[pins] ★ 超门槛 {dt:.1f}s > {THRESHOLD_S:.0f}s ⇒ 按 §12-① 不落盘')
        return 2

    pins = collect()
    derived = {MERGE_KEY: derive_merge()}
    print(f'[pins] 汇总 {len(pins)} 键')

    d_pins = diff_section((old_body or {}).get('pins') or {}, pins)
    d_derived = diff_section((old_body or {}).get('derived') or {}, derived)
    d_ne = diff_section((old_body or {}).get('non_equality') or {}, NON_EQUALITY)
    total = len(d_pins) + len(d_derived) + len(d_ne)

    print('[pins] 变更审计（本次从 lib 重算 vs 盘上 pins.json）：')
    g_pins = report_changes('pins 段', d_pins)
    report_changes('derived 段', d_derived)
    report_changes('non_equality 段', d_ne)

    if total == 0 and old_body is not None:
        # A3 幂等：三处零差异 ⇒ 一个字节都不写。
        #   meta.derive_wall_s 每轮都变，若照样落盘，每次 --write 都会弄脏 pins.json，
        #   「什么都没改」与「改了一堆」在 diff 上不可区分。
        print('[pins] 0 变更：pins / derived / non_equality 三处与盘上一致 '
              '⇒ pins.json 逐字节未改写')
        eff_fnv = (old_body.get('meta') or {}).get('pins_fnv')
        if eff_fnv:
            gen = stamp_generator(eff_fnv)
            if gen:
                print('[pins] 快照 generator 指纹补写 %d 份（pin 值未变）' % gen)
        report_snapshots(snap_before)
        return 0

    ts_h = time.strftime('%Y-%m-%dT%H:%M:%S%z')
    ts_f = time.strftime('%Y%m%d-%H%M%S')
    rel, man_sha = write_manifest(
        ts_f,
        [('pins', d_pins), ('derived', d_derived), ('non_equality', d_ne)])
    body = {
        'schema': 1,
        'meta': {
            'generator': 'tool/pins_derive.py',
            'mode': 'write',
            'derive_wall_s': round(dt, 1),
            'threshold_s': THRESHOLD_S,
            'source': '6 个 test/services/*_anchor_test.dart 写模式（乙案：从 lib 当次重算）',
            'non_equality_keys': len(NON_EQUALITY),
            'check_face': len(pins) - len(NON_EQUALITY),
            # A2：本次改了什么 —— 只记指针与指纹，完整清单在 outputs/（不入库）。
            'last_write': {
                'ts': ts_h,
                'keys_changed': len(d_pins),
                'derived_changed': len(d_derived),
                'non_equality_changed': len(d_ne),
                'changed_groups': g_pins,
                'manifest': rel,
                'manifest_sha256': man_sha,
            },
        },
        'pins': dict(sorted(pins.items())),
        'non_equality': dict(sorted(NON_EQUALITY.items())),
        'derived': derived,
    }
    text = json.dumps(body, ensure_ascii=False, indent=1) + '\n'
    body['meta']['pins_fnv'] = fnv_hex(text)
    text = json.dumps(body, ensure_ascii=False, indent=1) + '\n'
    with io.open(PINS_PATH, 'w', encoding='utf-8', newline='') as f:
        f.write(text)
    changed = stamp_generator(body['meta']['pins_fnv'])
    print(f'[pins] 已写 pins.json（{len(pins)} 键 / '
          f'non_equality {len(NON_EQUALITY)} / derived 1）；'
          f'共 {total} 项变更（pins {len(d_pins)} / derived {len(d_derived)} / '
          f'non_equality {len(d_ne)}）；快照 generator 指纹更新 {changed} 份')
    print(f'[pins] 变更清单：{rel}（sha256 {man_sha}）')
    report_snapshots(snap_before)
    return 0


def do_check():
    with io.open(PINS_PATH, encoding='utf-8') as f:
        body = json.load(f)
    pins = body['pins']
    non_eq = body['non_equality']
    face = [k for k in pins if k not in non_eq]
    # 自洽臂（fail-closed）：meta 里记的规模必须与实际键数对得上。
    # 否则「某个 case 整体消失」会连 meta 一起被重写，外部没有第二个数可比 ⇒
    # 手工删键 / 结构性缩水都会静默过关。改前手写清单会在缺 case 处红。
    meta = body.get('meta', {})
    exp_face = meta.get('check_face')
    exp_ne = meta.get('non_equality_keys')
    if exp_face != len(face) or exp_ne != len(non_eq):
        print(f'[pins][FAIL] meta 自洽臂红：meta.check_face={exp_face} / '
              f'non_equality_keys={exp_ne}，实测 face={len(face)} / non_eq={len(non_eq)}'
              ' ⇒ pins.json 被手工改过或结构性缩水')
        return 1

    rc, dt, out = run_tests(update=False)
    if rc != 0:
        print(out[-4000:])
        print(f'[pins][FAIL] read 臂红：lib 与快照不一致（rc={rc}）')
        return 1
    print(f'[pins] read 臂绿（lib == 快照），墙钟 {dt:.1f}s')
    fresh = collect()
    bad = []
    for k in face:
        if k not in fresh:
            bad.append((k, 'pins 有、快照无'))
        elif {kk: vv for kk, vv in fresh[k].items()} != {
                kk: vv for kk, vv in pins[k].items()}:
            bad.append((k, f'值不符：pins={pins[k]} 快照={fresh[k]}'))
    if bad:
        for k, why in bad[:20]:
            print(f'[pins][FAIL] {k}: {why}')
        print(f'[pins][FAIL] 复现面 {len(face)} 键中 {len(bad)} 键不符 ⇒ pins.json 与快照脱钩')
        return 1
    print(f'[pins] 真源臂绿：复现面 {len(face)} 键逐键一致'
          f'（{len(pins)} 键 − non_equality {len(non_eq)}）')
    return 0


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else '--check'
    if mode == '--write':
        return do_write()
    if mode == '--check':
        return do_check()
    print('用法：python tool/pins_derive.py [--write|--check]')
    return 64


if __name__ == '__main__':
    sys.exit(main())

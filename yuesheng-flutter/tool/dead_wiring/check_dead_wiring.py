#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_dead_wiring.py — 「只写不读 / 只读不写」静态接线检测（只测不拆）。

背景
----
月笙产品里反复出现一类隐性退化：某个 KV 键 / drift 列 / Provider 状态 / 回调
参数，一侧写了（或声明了），另一侧在人工代码里零消费。这类问题没有编译错误，
只能靠走查；本脚本把它落成机械判据（声明面近似，不是调用图，局限见 README）。

扫描基准
--------
脚本只读 ``--root`` 指向的**目录快照**（约定为 git 提交 90f01918 的导出，
不是工作区——工作区可能被别的施工方改脏）。默认取脚本同目录下
``snapshot\\yuesheng-flutter``（仓根是 ``D:\\ai-teacher``，产品代码在 commit
树里带前缀 ``yuesheng-flutter/``，快照解出来是 ``<root>\\yuesheng-flutter\\lib``）。

四类目标
--------
1. kv       : app_state_repository.dart 里 app_state 表的键字面量 / 常量键。
2. db_column: tables_*.dart 声明的 drift 列，在表定义与 database.g.dart 之外的引用。
3. provider : providers/ 与 *_store.dart / *_controller.dart 里的 notifier 状态。
4. callback : 类构造函数 / 字段里声明的 onXxx / Function(...) 回调参数。

输出
----
每条：type / name / verdict(write_only|read_only|unwired_callback) /
confidence(high|medium|low) / writes[file:line] / reads[file:line]。
``low`` 一律进「存疑」区，默认不进判据（撞名误报集中在这一档）。

用法
----
    python check_dead_wiring.py --root <快照目录>
    python check_dead_wiring.py --root <快照目录> --json out.json
    python check_dead_wiring.py --baseline base.json   # 存量豁免，只卡新增
    python check_dead_wiring.py --selftest             # 内置夹具正反断言

退出码：无判据内问题 → 0；有基线外新增（或全量模式有 high/medium 问题）→ 1；
        分母为 0 / 基线损坏等 fail-closed → 2。

红线：本脚本不写被扫目录、不联网、不引入第三方依赖；基线过滤只影响展示与
退出码，``--json`` 一律落全量（对齐 check_r019.py 的 V4.14 教训，防基线自清）。
"""

import argparse
import io
import json
import os
import shutil
import sys
import tempfile

import dw_scan as core

def load_baseline(path):
    """读基线；损坏 fail-closed（返回 None 由调用方判 2）。"""
    try:
        with io.open(path, encoding='utf-8') as f:
            data = json.load(f)
        base = {(e['type'], e['name']) for e in data['entries']}
        return base
    except (OSError, ValueError, KeyError, TypeError):
        return None


def main(argv=None):
    ap = argparse.ArgumentParser(description='只写不读 / 只读不写静态接线检测')
    # 入库后默认扫**本仓工作区**（tool/dead_wiring/ → 上两级 = yuesheng-flutter）。
    # 前提：推送前工作区已干净（dirty=0），此时工作区 == HEAD，扫它没有基准偏置；
    # 若工作区正被别的施工方改脏，显式传 --root 指向导出快照（见 README 第 2 节）。
    default_root = os.path.dirname(os.path.dirname(
        os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument('--root', default=default_root,
                    help='扫描根（默认 = 本仓 yuesheng-flutter 工作区）')
    ap.add_argument('--json', default='', help='全量结果落盘 JSON 路径')
    ap.add_argument('--baseline', default='',
                    help='基线 JSON；给出后只报基线外新增，存量豁免')
    ap.add_argument('--selftest', action='store_true',
                    help='内置夹具正反断言，断言失败 rc≠0')
    args = ap.parse_args(argv)

    if args.selftest:
        return selftest()

    if not os.path.isdir(args.root):
        print('DENOM root 不存在：%s（检查 --root 是否指向 90f01918 快照）'
              % args.root, file=sys.stderr)
        return 2

    files, entries = core.scan_root(args.root)
    if len(files) == 0:
        print('DENOM dart_files count=0（root=%s）—— 分母为 0 禁止判绿'
              % args.root, file=sys.stderr)
        return 2

    base_set = None
    baseline_errors = []
    if args.baseline:
        base_set = load_baseline(args.baseline)
        if base_set is None:
            baseline_errors.append('基线损坏：%s（读不到 entries/type/name）'
                                   % args.baseline)

    # 判据内条目 = high/medium；low 进存疑区，默认不卡
    criterion = [e for e in entries if e['confidence'] in ('high', 'medium')]
    doubtful = [e for e in entries if e['confidence'] == 'low']

    new_entries = criterion
    if base_set is not None:
        new_entries = [e for e in criterion
                       if (e['type'], e['name']) not in base_set]

    # 终端展示
    print('=' * 68)
    print('接线检测：root=%s  dart 文件=%d' % (args.root, len(files)))
    print('=' * 68)
    if not criterion:
        print('判据内无问题 ✓（存疑 low 档 %d 条单列，未进判据）' % len(doubtful))
    else:
        label = '基线外新增' if args.baseline else '判据内问题'
        print('★%s：%d 条（high/medium）；存疑 low：%d 条'
              % (label, len(new_entries), len(doubtful)))
        for e in new_entries:
            print('  [%s/%s] %s  写=%d 读=%d'
                  % (e['type'], e['confidence'], e['name'],
                     len(e['writes']), len(e['reads'])))
            for w in e['writes']:
                print('      写 %s' % w)
            for r in e['reads']:
                print('      读 %s' % r)
    if doubtful:
        print('')
        print('存疑（low，默认不进判据，多为撞名误报，需人工精核）：')
        for e in doubtful:
            print('  [%s] %s  写=%d 读=%d %s'
                  % (e['type'], e['name'], len(e['writes']), len(e['reads']),
                     e.get('note', '')))

    if args.json:
        # 落盘一律全量（基线过滤只影响展示/退出码），LF 换行、排序稳定
        payload = {
            'root': os.path.relpath(args.root),
            'dartFiles': len(files),
            'entries': entries,
            'doubtfulLow': [e['name'] for e in doubtful],
        }
        with io.open(args.json, 'w', encoding='utf-8', newline='\n') as f:
            f.write(json.dumps(payload, ensure_ascii=False, indent=2,
                               sort_keys=True))
        print('\n已落盘全量：%s（%d 条；判据内 %d，存疑 %d）'
              % (args.json, len(entries), len(criterion), len(doubtful)))

    if baseline_errors:
        for e in baseline_errors:
            print('★' + e, file=sys.stderr)
        return 2
    return 1 if new_entries else 0


# ─────────────────────────────────────────────────────────────────────
# 八、内置自测：四条正反夹具
#
# ① 只写不读的 KV 键   → 必须被检出（write_only）
# ② 写完又读的 KV 键   → 必须不被检出（防恒红）
# ③ 声明未接的回调     → 必须被检出（unwired_callback）
# ④ 读侧只在注释里的列 → 必须不被当成读点（防把注释当消费者）
# ─────────────────────────────────────────────────────────────────────
FIXTURE = {
    'lib/data/repositories/app_state_repository.dart': """
class AppStateRepository {
  // ① 只写不读：setValue 后全文件无 getValue / equals
  Future<void> seedDead() => setValue('probe_dead_key', 'x');
  // ② 写完又读：两侧都在，必须存活不报
  Future<String?> live() {
    setValue('probe_live_key', 'y');
    return getValue('probe_live_key');
  }
  Future<void> setValue(String k, String v) {}
  Future<String?> getValue(String k) => null;
}
""",
    'lib/data/database/tables_facts.dart': """
import 'package:drift/drift.dart';
class ProbeFacts extends Table {
  TextColumn get noteOnly => text()();
}
""",
    'lib/services/probe_service.dart': """
class ProbeService {
  // ④ noteOnly 只出现在这行注释里，掩码后应被掏空，不算读点
  // noteOnly 保留备用
  final String? other;
}
""",
    'lib/widgets/probe_dialog.dart': """
class ProbeDialog {
  // ③ onConfirm 声明后类体内既不 invoke 也不下传
  final VoidCallback? onConfirm;
  const ProbeDialog({this.onConfirm});
}
""",
}


def selftest():
    tmp = tempfile.mkdtemp(prefix='dead-wiring-selftest-')
    try:
        for rel, content in FIXTURE.items():
            p = os.path.join(tmp, rel.replace('/', os.sep))
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with io.open(p, 'w', encoding='utf-8', newline='\n') as f:
                f.write(content)
        _, entries = core.scan_root(tmp)
        by = {(e['type'], e['name']): e for e in entries}

        # ① 只写不读 KV 必须检出
        dead = by.get(('kv', 'probe_dead_key'))
        assert dead and dead['verdict'] == 'write_only', \
            '①失败：probe_dead_key 未被检出为 write_only：%r' % entries
        # ② 写完又读必须不报
        assert ('kv', 'probe_live_key') not in by, \
            '②失败：probe_live_key 被误报（防恒红）：%r' % entries
        # ③ 未接回调必须检出
        cb = by.get(('callback', 'ProbeDialog.onConfirm'))
        assert cb and cb['verdict'] == 'unwired_callback', \
            '③失败：onConfirm 未被检出为未接回调：%r' % entries
        # ④ 注释里的列名不得算读点：noteOnly 不应以 read 命中出现在死名单
        note = by.get(('db_column', 'noteOnly'))
        assert note is None or not note['reads'], \
            '④失败：注释被当成读点：%r' % entries

        print('selftest ✓ 四条夹具全部通过：① 只写不读检出；② 写完又读存活；'
              '③ 未接回调检出；④ 注释不算读点')
        return 0
    except AssertionError as e:
        print('selftest ✗ ' + str(e), file=sys.stderr)
        return 1
    finally:
        import shutil
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())


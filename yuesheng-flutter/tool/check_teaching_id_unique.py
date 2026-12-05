#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""教学编号唯一性扫描（T-20261204-09 甲案配套判据）。

问题：同一 `A###` 编号在库内被两套互不重合的「五问法」占用
（诊断五问 vs 复盘五问），学员按编号索引会撞到两套问题集。

判据（窄口径、可解释）：在 `lib/**/*.dart` 中逐行找「同一行既有 A 编号、
又命中某一问法族的词根集合」的行；按编号聚合「问法族」。
同一编号命中 **两个不同问法族** ⇒ 报红 rc=1，并逐处列出 `file:line`。

问法族词根（至少命中 N_FAMILY_HITS 个才算命中该族）：
  · 诊断五问：谁在 / 发生了什么 / 为什么 / 接下来 / 读者在等什么
  · 复盘五问：意图 / 目标 / 计划 / 反馈 / 自我调节

只扫 lib（教学内容真源）；docs/ 与 .ai/ 的历史文档不参与判定（会大量误报）。
用法：python tool/check_teaching_id_unique.py [--dir lib]
退出码：0 = 无冲突；1 = 存在同编号两族 / 扫描失败。
"""
import argparse
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FAMILIES = {
    'diagnostic': ['谁在', '发生了什么', '为什么', '接下来', '读者在等什么'],
    'reflect': ['意图', '目标', '计划', '反馈', '自我调节'],
}
N_FAMILY_HITS = 3
ID_RE = re.compile(r'A(\d{3})')


def scan(root):
    """返回 {id: [(family, file, line) ...]}。"""
    hits = {}
    for dirpath, _dirs, files in os.walk(root):
        for fn in files:
            if not fn.endswith('.dart'):
                continue
            path = os.path.join(dirpath, fn)
            try:
                text = io.open(path, encoding='utf-8').read()
            except (OSError, UnicodeDecodeError) as e:
                raise SystemExit('★扫描失败（不可读）：%s :: %r' % (path, e))
            for lineno, line in enumerate(text.splitlines(), 1):
                ids = set(ID_RE.findall(line))
                if not ids:
                    continue
                # 问句正文常紧跟在「### A003 五问法」标题下一行，故按 3 行窗口取词根，
                # 但编号归属只认**本行**出现的编号（避免把邻块编号算进来）。
                window = '\n'.join(text.splitlines()[lineno - 1:lineno + 2])
                for fam, words in FAMILIES.items():
                    if sum(1 for w in words if w in window) >= N_FAMILY_HITS:
                        for num in ids:
                            hits.setdefault('A' + num, []).append(
                                (fam, os.path.relpath(path, ROOT), lineno))
    return hits


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dir', default='lib')
    args = ap.parse_args()
    root = os.path.join(ROOT, args.dir)
    if not os.path.isdir(root):
        print('★扫描目录不存在：%s' % root)
        return 1

    hits = scan(root)
    conflicts = []
    for ident, rows in sorted(hits.items()):
        fams = {r[0] for r in rows}
        if len(fams) > 1:
            conflicts.append((ident, rows))

    print('教学编号唯一性扫描：目录=%s，出现编号 %d 个' % (args.dir, len(hits)))
    if not conflicts:
        print('[OK] 无「同一编号被两套问法族占用」')
        return 0
    for ident, rows in conflicts:
        print('[FAIL] %s 被多套问法族占用：' % ident)
        for fam, path, lineno in rows:
            print('   %-10s %s:%d' % (fam, path, lineno))
    return 1


if __name__ == '__main__':
    sys.exit(main())

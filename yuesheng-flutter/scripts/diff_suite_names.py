#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""对比两份 flutter test 的 JSON 报告，列出**用例级**新增 / 删除 / 疑似改名。

为什么需要它（T-20261209 · 舰长「第 2 条」）：
  门禁 2 的 P2 只判「例集指纹变了」，但**说不清是哪一例**——改例集的人得自己去日志里
  翻。半自动口径 = 把决策成本从「翻日志找哪条变了」降到「看一眼名单点确认」；
  **改基线仍是显式动作**（UPDATE_TEST_BASELINE=1），本脚本只打印事实。

用法：
  python scripts/diff_suite_names.py <上一轮.json> <本轮.json>
退出码：0 = 打印完毕（无论有无差异）；2 = 参数/文件问题。

名字来源与 P2 指纹同源：`testStart` 事件里的 `test.name` / `test.url`，
`loading <file>` 属 suite 加载事件必须剔除（与 `_ev_suite_fingerprint` 口径一致）。
"""
from __future__ import annotations

import json
import os
import sys


def read_cases(path):
    """返回 {(url, name)}；解不出的行跳过（报告可能被截断）。"""
    out = set()
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if '"type":"testStart"' not in line:
                continue
            try:
                o = json.loads(line)
            except Exception:
                continue
            t = o.get("test") or {}
            name = t.get("name") or ""
            if not name or name.startswith("loading "):
                continue
            # tearDown/setUp 的合成用例不是「用例」，跨文件分组会使它们时有时无 ⇒ 剔除
            # （实测：probe 单跑时凭空冒出 `(tearDownAll)`，看起来像「删了 6259 例」）。
            tail = name.rsplit(" ", 1)[-1]
            if tail in ("(tearDownAll)", "(tearDown)", "(setUpAll)", "(setUp)"):
                continue
            out.add((t.get("url") or "?", name))
    return out


def short_url(url):
    base = os.path.basename(url) if url else "?"
    return base or "?"


def main():
    if len(sys.argv) != 3:
        print("用法：python scripts/diff_suite_names.py <上一轮.json> <本轮.json>", file=sys.stderr)
        return 2
    prev_p, cur_p = sys.argv[1], sys.argv[2]
    if not os.path.isfile(prev_p) or not os.path.isfile(cur_p):
        print("[例集变更] 缺报告文件（prev=%s cur=%s）⇒ 无法列名单" % (prev_p, cur_p), file=sys.stderr)
        return 2
    prev = read_cases(prev_p)
    cur = read_cases(cur_p)
    if not prev or not cur:
        print("[例集变更] 报告里读不到用例（prev=%d cur=%d）⇒ 无法列名单" % (len(prev), len(cur)))
        return 0

    added = sorted(cur - prev, key=lambda x: (short_url(x[0]), x[1]))
    gone = sorted(prev - cur, key=lambda x: (short_url(x[0]), x[1]))

    # 疑似改名：同一文件里「删一条、加一条」且该文件两侧条数相等时才配（否则只报增删）。
    prev_by_url, cur_by_url = {}, {}
    for u, n in prev:
        prev_by_url.setdefault(short_url(u), set()).add(n)
    for u, n in cur:
        cur_by_url.setdefault(short_url(u), set()).add(n)
    pairs = []
    used_add, used_gone = set(), set()
    for url, pnames in prev_by_url.items():
        cnames = cur_by_url.get(url, set())
        if len(pnames) != len(cnames):
            continue
        p_only = sorted(pnames - cnames)
        c_only = sorted(cnames - pnames)
        if len(p_only) == 1 and len(c_only) == 1:
            pairs.append((url, p_only[0], c_only[0]))
            used_add.add((url, c_only[0]))
            used_gone.add((url, p_only[0]))
    pairs_add = [p for p in pairs if p[2] in {n for _, n in added}]
    rest_add = [x for x in added if (short_url(x[0]), x[1]) not in used_add]
    rest_gone = [x for x in gone if (short_url(x[0]), x[1]) not in used_gone]

    if not (added or gone):
        return 0  # 无差异 ⇒ 不占日志行（门禁日志本就长）

    print("[例集变更] 对照上一轮报告 %s：新增 %d / 删除 %d / 疑似改名 %d（本轮共 %d 例，上轮 %d 例）"
          % (os.path.basename(prev_p), len(rest_add), len(rest_gone), len(pairs_add), len(cur), len(prev)))
    for u, n in rest_add:
        print("  + %s · 「%s」" % (short_url(u), n.replace("\n", "⏎")))
    for u, n, nn in pairs_add:
        print("  ~ %s · 「%s」 ⇒ 「%s」（疑似改名）" % (u, n.replace("\n", "⏎"), nn.replace("\n", "⏎")))
    for u, n in rest_gone:
        print("  - %s · 「%s」" % (short_url(u), n.replace("\n", "⏎")))
    if added or gone:
        print("  ⚠ 若上述变更是**有意**的：确认名单后执行 "
              "`UPDATE_TEST_BASELINE=1 bash scripts/gate-run.sh full`（脚本自动重钉，禁手编）；"
              "若不打算改基线，请恢复被删/被改名的用例。")
        print("  ⚠ 门禁 2 P2 会因例集指纹变化判红 —— 这是**提醒**，不是自动放行。")
    return 0


if __name__ == "__main__":
    sys.exit(main())

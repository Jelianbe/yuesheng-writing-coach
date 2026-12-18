#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""scripts/_selftest_check_hook_sync.py — 门禁 16 多 hook 返回码聚合自测。

【测什么】
  `check_hook_sync.py` 把 `pre-commit` / `post-commit` 两个 hook 的返回码聚合为
  整道门禁的退出码。聚合**不是数值大小**（也不是 `max()`）：
      3（源缺失） > 1（漂移） > 2（未安装） > 0（一致）
  仅当全部为 2（或 0+2 混合）才 SKIP；任一 1/3 即 FAIL。

【为什么必须有】
  2026-12-18 复核发现：旧实现 `worst = max(...)` 下，
  「pre-commit 漂移(1) + post-commit 未安装(2)」聚合成 **2**，
  wrapper 记 SKIP ⇒ **真实漂移被静默降级**。返回码不是可排序的严重度，
  这个坑只有把聚合表钉成断言才防得住。

【怎么跑】
  python3 scripts/_selftest_check_hook_sync.py

【退出码】0 = 全部断言符合预期；1 = 至少一条不符（打印失败项）。
"""
from __future__ import annotations

import contextlib
import importlib.util
import io
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _load():
    path = os.path.join(HERE, "check_hook_sync.py")
    spec = importlib.util.spec_from_file_location("check_hook_sync", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# (输入返回码, 期望聚合码, 说明)
CASES = [
    ([1, 2], 1, "漂移 + 未安装 ⇒ FAIL（旧 max() 会误成 2=SKIP，本用例即回归钉）"),
    ([3, 2], 3, "源缺失 + 未安装 ⇒ FAIL"),
    ([0, 2], 2, "一致 + 未安装 ⇒ SKIP（未安装不是漂移）"),
    ([0, 0], 0, "全部一致 ⇒ PASS"),
    ([1, 3], 3, "漂移 + 源缺失 ⇒ 3（3 优先）"),
    ([3, 1], 3, "源缺失 + 漂移（逆序）⇒ 3（与顺序无关）"),
    ([2, 2], 2, "全部未安装 ⇒ SKIP"),
    ([0, 1], 1, "一致 + 漂移 ⇒ FAIL"),
    ([2, 3, 1], 3, "三 hook 混合 ⇒ 3"),
    ([2, 0, 2], 2, "三 hook 混合 ⇒ SKIP"),
]


def main() -> int:
    chs = _load()
    failures: list[str] = []

    def check(name: str, ok: bool, detail: str) -> None:
        print(f"/ {'PASS' if ok else 'FAIL'}  {name:<28} {detail}")
        if not ok:
            failures.append(name)

    # ① 纯聚合表
    for rcs, want, why in CASES:
        got = chs.aggregate_rc(list(rcs))
        check(f"aggregate{rcs}", got == want, f"期望 {want}，实得 {got}；{why}")

    # ② 回归哨兵：必须与旧 max() 语义分叉（证明修的是真问题，不是改名）
    check(
        "no-max-regression",
        chs.aggregate_rc([1, 2]) != max([1, 2]),
        f"aggregate([1,2])={chs.aggregate_rc([1, 2])} 必须 ≠ max([1,2])={max([1, 2])}",
    )

    # ③ 接线：main() 必须真的走 aggregate_rc（防「函数对了但没人调」）
    original = chs._check_one
    try:
        for rcs, want in (([1, 2], 1), ([3, 2], 3), ([0, 2], 2), ([0, 0], 0)):
            seq = iter(rcs)
            chs._check_one = lambda name, quiet, _seq=seq: next(_seq)
            with contextlib.redirect_stdout(io.StringIO()):
                got = chs.main()
            check(
                f"main{rcs}",
                got == want,
                f"期望 {want}，实得 {got}（HOOK_NAMES={list(chs.HOOK_NAMES)}）",
            )
    finally:
        chs._check_one = original

    print("-" * 60)
    if failures:
        print(f"FAIL: {len(failures)} 条断言不符：{failures}")
        return 1
    print(f"OK: {len(CASES) + 1 + 4} 条断言全部符合预期（聚合表 / 回归哨兵 / main 接线）")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""守卫：git hook **生效副本**必须与仓内源文件一致（md5 相同）。

★ 为什么需要这条守卫（2026-10-07 实踩）：
  `scripts/git-hooks/pre-commit` 是**源文件**（受版本控制），
  而 git 实际执行的是 `<git-dir>/hooks/pre-commit`（**安装副本**，不受版本控制）。
  二者靠手工跑 `scripts/install-git-hooks.ps1`的 `Copy-Item` 同步 ——
  **无任何自动机制，也无守卫**。
  实踩：改了源文件里的门禁道数文案（十二道→十四道）并提交，
  提交输出里 pre-commit 提醒**仍显示旧文案** ⇒ 改了不生效，
  而一切检查都绿（源文件本身没问题）。
  ⇒ 「源文件改了但生效副本没同步」是一个**静默失效**的坑，必须有机器执行点。

用法：
  python scripts/check_hook_sync.py            # 校验，不一致则 exit 1
  python scripts/check_hook_sync.py --quiet    # 只在不一致时输出

退出码：0 = 一致；1 = 不一致（漂移）；2 = 环境不可判定（非 git 仓库 / git 不可用 /
  副本未安装）；3 = 源 hook 缺失（仓内真源缺失，属仓库缺陷，必须红）。
  ★ 2026-12-18 契约统一：gate.sh 注释此前写「副本未安装判 SKIP/0」，而本脚本
    return 2、wrapper 又一律记 FAIL —— 三处口径不一致。现统一为：**副本未安装 =
    rc 2 = 环境不可判定 = 网关记 SKIP（不冒充 PASS，仍计入 DEGRADED）**；
    源 hook 缺失 = rc 3 = 真缺陷 = FAIL。这样「首次 clone 没装 hook」不再被误报
    成漂移，而「源文件没了」也不会被降级成 SKIP。
  ★ 多 hook 聚合优先级 **3 > 1 > 2 > 0**（[aggregate_rc]，2026-12-18 修复混合态）：
    任一 1/3 即 FAIL；仅当全部为 2 或 0+2 混合才 SKIP；1 与 3 同现按 3。"""
from __future__ import annotations

import hashlib
import os
import subprocess
import sys

# 仓内源 hook（相对本文件的上级目录 = yuesheng-flutter/）
_SCRIPTS_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts"
)


def _src_of(name: str) -> str:
    return os.path.join(_SCRIPTS_DIR, "git-hooks", name)


# ★ 2026-12-09（舰长「第 1 条」）：交付面从 1 个 hook 扩到 2 个。
#   pre-commit 负责 ≤10s 的本地前置；**跳过留痕**必须由 post-commit 落盘
#   （git 不会把 `--no-verify` 传给 hook，钩子根本没运行，只能在提交后比对痕迹）。
#   ⇒ 两个 hook 都是真源，都必须与生效副本逐字节一致。
HOOK_NAMES = ("pre-commit", "post-commit")
HOOK_NAME = "pre-commit"  # 兼容旧引用（单 hook 时代的名字）


def _git(*args: str) -> str | None:
    """跑 git 并返回 stdout；失败返回 None。"""
    try:
        r = subprocess.run(
            ["git", *args],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    return r.stdout.strip()


def _md5(path: str) -> str | None:
    try:
        with open(path, "rb") as fh:
            return hashlib.md5(fh.read()).hexdigest()
    except OSError:
        return None


def _check_one(name: str, quiet: bool) -> int:
    src = _src_of(name)
    src_md5 = _md5(src)
    if src_md5 is None:
        print(f"[FAIL] 源 hook 不存在或不可读：{src}")
        return 3

    git_dir = _git("rev-parse", "--absolute-git-dir")
    if not git_dir:
        if not quiet:
            print("[SKIP] 非 git 仓库或 git 不可用，跳过 hook 同步校验")
        return 2

    dst = os.path.join(git_dir, "hooks", name)
    dst_md5 = _md5(dst)
    if dst_md5 is None:
        # 副本未安装：不是漂移（首次 clone 常见），但值得提示。
        if not quiet:
            print(f"[SKIP] {name} 副本未安装（{dst} 不存在）——非漂移。")
            print(f"       安装：bash <repo>/yuesheng-flutter/scripts/install-git-hooks.ps1"
                  f"（PowerShell: pwsh -File ...）")
        return 2

    if dst_md5 == src_md5:
        if not quiet:
            print(f"[PASS] {name} 副本与源一致 md5={src_md5}")
            print(f"       源   {src}")
            print(f"       副本 {dst}")
        return 0

    # ★ 方向必须判（2026-10-20 实证补）：本检查只能证明「两个文件不同」，
    #   但**谁才是新的它不知道**。旧文案只写「重装副本」——
    #   若副本比源新（有人直接改了 `.git/hooks/`），照做会**静默覆盖丢失那些改动**。
    #   实测：W-43 的 eval 闸自检 45 行只写在副本里，本检查报红后若按旧文案重装，
    #   这段代码就没了。**报红是对的，但「怎么修」必须带方向。**
    try:
        with open(src, encoding="utf-8", errors="replace") as f:
            _a = f.read().splitlines()
        with open(dst, encoding="utf-8", errors="replace") as f:
            _b = f.read().splitlines()
    except OSError:
        _a = _b = None

    added = removed = 0
    if _a is not None and _b is not None:
        import difflib

        # 用 get_opcodes 而非 unified_diff 文本：后者靠 `+`/`-` 前缀计数，
        # 内容行本身以 `---` 开头时会被误当成 diff 头部而漏计。结构化判据无此歧义。
        _sm = difflib.SequenceMatcher(None, _a, _b, autojunk=False)
        for tag, i1, i2, j1, j2 in _sm.get_opcodes():
            if tag == "delete":
                removed += i2 - i1
            elif tag == "insert":
                added += j2 - j1
            elif tag == "replace":
                removed += i2 - i1
                added += j2 - j1

    print(f"[FAIL] {name} 生效副本与仓内源不一致 —— 二者的改动都不会完整生效")
    print(f"       源   {src}")
    print(f"           md5={src_md5}")
    print(f"       副本 {dst}")
    print(f"           md5={dst_md5}")

    hk = f"yuesheng-flutter/scripts/git-hooks/{name}"
    hkp = f".git/hooks/{name}"
    if _a is None or _b is None:
        print("       方向：无法判定（读取失败）⇒ 先手工 diff 两个文件再决定")
        print(f"       diff {hk} {hkp}")
    elif added > 0 and removed == 0:
        print(f"       方向：**副本更新**（副本多 {added} 行，源一行不缺）")
        print(f"       ⚠️ 有人直接改了 .git/hooks/{name}，没有回源。")
        print("       **不要直接重装** —— 重装会用旧源覆盖副本，那 " + str(added) + " 行会丢失。")
        print("       修复：先把副本差异并入源，再重装：")
        print(f"         diff {hk} {hkp}")
        print("         pwsh yuesheng-flutter/scripts/install-git-hooks.ps1")
    elif removed > 0 and added == 0:
        print(f"       方向：源更新（源多 {removed} 行，副本是旧版）—— 常见的正常情形")
        print("       修复：pwsh yuesheng-flutter/scripts/install-git-hooks.ps1")
    else:
        print(f"       方向：**双方分叉**（副本 +{added} / 源 +{removed}）—— 改动都还在，但各有各的")
        print("       修复：逐段合并两边差异到源，**再**重装副本；不要直接二选一覆盖。")
    return 1


def aggregate_rc(rcs: list[int]) -> int:
    """多 hook 返回码聚合（优先级 3 > 1 > 2 > 0）。

    ★ 2026-12-18 修复混合态降级：此前用 `max(rcs)`，而 rc=2（未安装）在数值上
      大于 rc=1（漂移）⇒ `pre-commit 漂移(1) + post-commit 未安装(2)` 聚合成 2，
      wrapper 记 SKIP，**真实漂移被静默降级**。返回码不是可排序的严重度，
      必须按语义聚合：
        · 任一 3（源缺失）⇒ 3（1 与 3 同时出现时按 3，源都没了优先暴露）；
        · 否则任一 1（漂移）⇒ 1；
        · 否则任一 2（未安装）⇒ 2（0+2 混合仍是 2：未安装不等于漂移）；
        · 全 0 ⇒ 0（全部一致，唯一可记 PASS 的情形）。
    """
    if 3 in rcs:
        return 3
    if 1 in rcs:
        return 1
    if 2 in rcs:
        return 2
    return 0


def main() -> int:
    """逐个 hook 校验后**按语义聚合**；任一不一致即 rc=1，源缺失即 rc=3，
    仅当全部不可判定（未安装）时 rc=2。

    ★ 与 gate.sh / scripts/lib/gate_checks.sh 的统一契约（2026-12-18）：
      聚合优先级 **3 > 1 > 2 > 0**（见 [aggregate_rc]）：
      · 任一 rc=1（漂移）或 rc=3（源 hook 缺失）⇒ 整道 FAIL；
      · 仅当所有 hook 都是 rc=2（副本未安装）或 0+2 混合 ⇒ 整道 SKIP；
      · 全 0 ⇒ PASS。
      `max()` 不能用于此聚合：2 在数值上大于 1，会把「漂移 + 未安装」误降级为
      SKIP（2026-12-18 复核发现的混合态降级）。
      为什么「未安装」不记 PASS：PASS 意味着「已验证一致」，而副本根本不存在时
      没有任何东西被验证过 —— 那是 SKIP，不是 PASS。为什么也不记 FAIL：首次
      clone 没跑安装脚本是常见且非漂移状态，报红只会被当噪音绕过。
    """
    quiet = "--quiet" in sys.argv
    rcs = [_check_one(name, quiet) for name in HOOK_NAMES]
    rc = aggregate_rc(rcs)
    if len(HOOK_NAMES) > 1:
        pairs = " / ".join(f"{n}={r}" for n, r in zip(HOOK_NAMES, rcs))
        print(f"[聚合] {pairs} ⇒ rc={rc}（优先级 3>1>2>0：任一 1/3 即 FAIL，仅全 2 或 0+2 才 SKIP）")
    return rc


if __name__ == "__main__":
    sys.exit(main())
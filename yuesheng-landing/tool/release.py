#!/usr/bin/env python3
"""发版台账工具 —— 强制写 RELEASES.md（舰长 2026-12-10 派：「不许手填、不许事后补」）。

三条子命令：
  record <apk> [--ver X] [--build N] [--dry]
      校验工作树干净 → 读 pubspec 版本 → 量 APK（大小 / sha256）→ 取 commit7
      → 按 §三 规则把包复制进 site/downloads/ → 追加 RELEASES.md §二 一行。
  switch <版本> [--dry]
      把两个站点的下载文件名换成该版本当前包名（只换文件名与 build，不动 sharecode）。
  tag <版本> [--commit <hash>] [--dry]
      annotated tag `v<版本>`，默认指向 HEAD（**发布提交**，不是构建时的工作树）。

设计约束（照 RELEASES.md §一）：
  · 版本名 = pubspec `version:` 的 `+` 前段；build = `+` 后段；
  · 包名自 0.6.5 起必须带 commit7；历史文件不改名；
  · 缺字段写「未留痕」，不许留空、不许编；
  · 出包前 `git status` 必须干净（否则台账行会指向一个「混合工作树」的包）。
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

LANDING = Path(__file__).resolve().parent.parent          # yuesheng-landing/
REPO = LANDING.parent                                     # D:/ai-teacher
PUBSPEC = REPO / "yuesheng-flutter" / "pubspec.yaml"
RELEASES = LANDING / "RELEASES.md"
DOWNLOAD_DIR = LANDING / "site" / "downloads"
SITE_HTMLS = [LANDING / "site" / "index.html", LANDING / "site-2mqh" / "index.html"]
UNDOWN = "未留痕"
APK_TOKEN = re.compile(r"yuesheng-v\d+\.\d+\.\d+(?:-b\d+)?(?:-[0-9a-f]{7})?-arm64\.apk")


# ---------------------------------------------------------------- 基础读取
def _git_exe() -> str:
    """python 的 PATH 里常常没有 Git（本机实测 WinError 2）⇒ 显式定位。"""
    cand = [shutil.which("git"), r"C:\Program Files\Git\cmd\git.exe",
            r"C:\Program Files\Git\bin\git.exe"]
    for c in cand:
        if c and os.path.exists(c):
            return c
    sys.exit("FAIL 找不到 git.exe —— 发版台账必须能读 git，拒绝在无版本坐标下写行")


GIT_EXE = None


def git(*args: str) -> str:
    global GIT_EXE
    if GIT_EXE is None:
        GIT_EXE = _git_exe()
    return subprocess.run([GIT_EXE, *args], cwd=str(REPO), capture_output=True,
                          text=True, check=True).stdout.strip()


def read_pubspec() -> tuple[str, str, str]:
    """→ (版本名, build, 完整 version 行)。"""
    if not PUBSPEC.exists():
        sys.exit("FAIL 找不到 pubspec：%s" % PUBSPEC)
    m = re.search(r"^\s*version:\s*(\d+\.\d+\.\d+)(?:b|ab)?\+(\d+)\s*$",
                  PUBSPEC.read_text(encoding="utf-8"), re.M)
    if not m:
        sys.exit("FAIL pubspec 的 version 行不是 `x.y.z+N` 形态")
    return m.group(1), m.group(2), m.group(0).strip()


def sha256_of(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def tree_clean() -> bool:
    return git("status", "--porcelain", "-uall") == ""


def commit7() -> str:
    return git("rev-parse", "--short=7", "HEAD")


def fmt_time(ts: float) -> str:
    return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(ts))


def mb(n: int) -> str:
    return "%.1f MB" % (n / 1_000_000.0)


# ---------------------------------------------------------------- record
def build_pkg_name(ver: str, build: str, c7: str) -> str:
    return "yuesheng-v%s-b%s-%s-arm64.apk" % (ver, build, c7)


def append_row(row: str, dry: bool) -> None:
    text = RELEASES.read_text(encoding="utf-8")
    anchor = "\n## 三、文件名规则"
    if anchor not in text:
        sys.exit("FAIL RELEASES.md 结构变了（找不到 §三 锚点），拒绝盲插")
    # 幂等：按「| v{版本} | {build} |」整键查，不能用裸版本号（§一 正文里出现过 `0.6.5`）
    cell = row.split("|")
    key = "| %s | %s |" % (cell[1].strip(), cell[2].strip())
    if key in text:
        print("SKIP 台账已有该版本+build 行（幂等）：%s" % key)
        return
    # 插在 §二 最后一行之后、§三 之前
    head, tail = text.split(anchor, 1)
    head = head.rstrip("\n") + "\n" + row + "\n"
    if dry:
        print("[dry] 将追加行：\n" + row)
        return
    RELEASES.write_text(head + anchor + tail, encoding="utf-8")
    print("OK 已写台账一行：%s" % row.split("|")[1].strip())


def cmd_record(a) -> int:
    apk = Path(a.apk).resolve()
    if not apk.exists():
        sys.exit("FAIL APK 不存在：%s" % apk)
    if not a.dry and not tree_clean():
        sys.exit("FAIL 工作树不干净（`git status` 非空）—— 台账号会指向混合工作树，拒绝写行。先提交再出包。")
    ver, build, ver_line = read_pubspec()
    if a.ver and a.ver != ver:
        sys.exit("FAIL 传入版本 %s ≠ pubspec %s" % (a.ver, ver))
    if a.build and a.build != build:
        sys.exit("FAIL 传入 build %s ≠ pubspec %s" % (a.build, build))
    c7 = commit7()
    name = build_pkg_name(ver, build, c7)
    size = apk.stat().st_size
    digest = sha256_of(apk)
    when = fmt_time(apk.stat().st_mtime)
    # 站点是否已引用（决定「下载路径」列）
    ref = UNDOWN
    for html in SITE_HTMLS:
        if html.exists() and name in html.read_text(encoding="utf-8", errors="ignore"):
            site = "site" if html.parent.name == "site" else "site-2mqh"
            ref = "`downloads/%s`（%s 已引用；sharecode 未留痕）" % (name, site)
            break
    row = ("| v%s | %s | `%s`（HEAD） | %s | `%s` | %s B（≈%s） | `%s` | %s |"
           % (ver, build, c7, when, name, f"{size:,}", mb(size), digest, ref))
    if not a.dry:
        DOWNLOAD_DIR.mkdir(parents=True, exist_ok=True)
        dst = DOWNLOAD_DIR / name
        if dst.exists() and sha256_of(dst) != digest:
            sys.exit("FAIL downloads/ 已有同名文件但内容不同：%s" % dst)
        if not dst.exists():
            shutil.copy2(apk, dst)
            print("OK 已复制入 downloads：%s" % dst.relative_to(REPO))
    print("版本 %s / build %s / %s（%s）" % (ver, build, name, ver_line))
    append_row(row, a.dry)
    print("提醒：切站 + 打 tag 未做 —— 依次跑 `release.py switch %s`、`release.py tag %s`" % (ver, ver))
    return 0


# ---------------------------------------------------------------- switch
def cmd_switch(a) -> int:
    ver, build, _ = read_pubspec()
    name = build_pkg_name(ver, build, commit7())
    if a.ver and a.ver != ver:
        sys.exit("FAIL 传入版本 %s ≠ pubspec %s" % (a.ver, ver))
    changed = 0
    for html in SITE_HTMLS:
        if not html.exists():
            print("WARN 缺文件：%s" % html)
            continue
        text = html.read_text(encoding="utf-8")
        hits = APK_TOKEN.findall(text)
        if not hits:
            print("WARN %s 里找不到包名 token，跳过" % html)
            continue
        new = APK_TOKEN.sub(name, text)
        if new != text:
            changed += 1
            if a.dry:
                print("[dry] %s：%s → %s（共 %d 处）"
                      % (html.name, sorted(set(hits)), name, len(hits)))
            else:
                html.write_text(new, encoding="utf-8")
                print("OK %s 已切到 %s（%d 处）" % (html, name, len(hits)))
    if not changed:
        print("无改动")
    if changed and not a.dry:
        print("提醒：sharecode 需由分享渠道回填；改完重启 `site/server.py` 才对外生效")
    return 0


# ---------------------------------------------------------------- tag
def cmd_tag(a) -> int:
    ver, _, _ = read_pubspec()
    if a.ver and a.ver != ver:
        sys.exit("FAIL 传入版本 %s ≠ pubspec %s" % (a.ver, ver))
    tag = "v%s" % ver
    target = a.commit or "HEAD"
    target7 = git("rev-parse", "--short=7", target)
    msg = ("%s 发布点\n\n"
           "tag 点 = 发布提交（%s），不等于包构建时刻；包名见 RELEASES.md 对应行。"
           % (ver, target7))
    if a.dry:
        print("[dry] 将打 annotated tag %s → %s" % (tag, target7))
        return 0
    if tag in git("tag", "--list", tag):
        sys.exit("FAIL tag %s 已存在 —— 发布点已定，不许改指（要改须先人工确认）" % tag)
    global GIT_EXE
    if GIT_EXE is None:
        GIT_EXE = _git_exe()
    subprocess.run([GIT_EXE, "tag", "-a", tag, target, "-m", msg],
                   cwd=str(REPO), check=True)
    print("OK 已打 tag %s → %s" % (tag, target7))
    print("提醒：`git push origin %s` 才算发出" % tag)
    return 0


def cmd_candidate(a) -> int:
    """登记「可发点」：dirty=0 + full rc=0 的绿轮。**不构建、不切站、不打 tag**。"""
    ver, build, _ = read_pubspec()
    if a.ver and a.ver != ver:
        sys.exit("FAIL 传入版本 %s ≠ pubspec %s" % (a.ver, ver))
    if not tree_clean() and not a.dry:
        sys.exit("FAIL 工作树不干净 —— 候选点必须对应一个确定的提交")
    c7 = commit7()
    row = ("| v%s | %s | `%s` | %s | %s | %s |"
           % (ver, build, c7, a.full, fmt_time(time.time()), a.note or ""))
    text = RELEASES.read_text(encoding="utf-8")
    anchor = "\n## 三、文件名规则"
    if anchor not in text:
        sys.exit("FAIL RELEASES.md 结构变了（找不到 §三 锚点）")
    head, tail = text.split(anchor, 1)
    marker = "| （暂无）"
    if marker in head:
        head = head.replace(
            "| （暂无） | — | — | — | — | 0.6.5+4024 的门禁 full 尚未跑绿，按「未绿不写行」规则不登记 |",
            row.rstrip("\n"))
    else:
        head = head.rstrip("\n") + "\n" + row + "\n"
    if a.dry:
        print("[dry] 将登记候选点：%s" % row)
        return 0
    RELEASES.write_text(head + anchor + tail, encoding="utf-8")
    print("OK 候选点已登记（未发版）：%s" % row)
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description="发版台账（强制写 RELEASES.md）")
    sub = p.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("record")
    r.add_argument("apk")
    r.add_argument("--ver")
    r.add_argument("--build")
    r.add_argument("--dry", action="store_true")
    s = sub.add_parser("switch")
    s.add_argument("ver", nargs="?")
    s.add_argument("--dry", action="store_true")
    t = sub.add_parser("tag")
    t.add_argument("ver", nargs="?")
    t.add_argument("--commit")
    t.add_argument("--dry", action="store_true")
    c = sub.add_parser("candidate", help="登记可发点（dirty=0 full 绿轮；不构建不切站不打 tag）")
    c.add_argument("ver", nargs="?")
    c.add_argument("--full", required=True, help="full 读数，例 rc=0/1200s/head=xxxxxxx/dirty=0")
    c.add_argument("--note", default="")
    c.add_argument("--dry", action="store_true")
    a = p.parse_args()
    return {"record": cmd_record, "switch": cmd_switch, "tag": cmd_tag,
            "candidate": cmd_candidate}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())

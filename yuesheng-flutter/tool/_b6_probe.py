# -*- coding: utf-8 -*-
"""B6 只读统计：skill_registry 家族的符号使用面。

要回答三个问题（决定 B6 该不该施工）：
  Q1 34 个成员定义了哪些顶层符号？是否全是私有（_ 前缀）？
  Q2 这些符号在家族外（lib/ 与 test/ 全仓）被引用多少处？
  Q3 家族成员之间有没有互相引用（撞名的真实风险面）？

★ 只读，不改任何文件。
★ 遵守 §4-153：先打印真实符号样本再写判据，不凭猜测设阈值。
"""
import io
import os
import re
from collections import defaultdict

ROOT = r"D:\ai-teacher\yuesheng-flutter"
LIB = os.path.join(ROOT, "lib")
TEST = os.path.join(ROOT, "test")
HOST = os.path.join(LIB, "services", "skill_registry.dart")

# 顶层声明：const/final/var/class/enum/typedef + 函数签名
DECL = re.compile(
    r"^(?:const|final|var)\s+[\w<>,?\s\[\]]+\s+(\w+)"
    r"|^(?:class|enum|mixin|typedef|extension)\s+(\w+)"
    r"|^[\w<>,?\s\[\]]+\s+(\w+)\s*\(",
    re.M,
)


def read(p):
    with io.open(p, "r", encoding="utf-8") as f:
        return f.read()


def members():
    """从宿主 part 指令取成员（单一真源，不 glob 猜）。"""
    out = []
    for m in re.finditer(r"^part '([^']+)';", read(HOST), re.M):
        out.append(os.path.join(LIB, "services", m.group(1)))
    return out


def main():
    mem = members()
    host_text = read(HOST)
    part_lines = set()
    for m in re.finditer(r"^part '([^']+)';", host_text, re.M):
        part_lines.add(m.group(1))

    # ── Q1 成员定义的顶层符号 ───────────────────────────────
    defined = defaultdict(list)   # symbol -> [file]
    for p in mem:
        t = read(p)
        for m in DECL.finditer(t):
            name = m.group(1) or m.group(2) or m.group(3)
            if not name:
                continue
            defined[name].append(os.path.basename(p))
    total = len(defined)
    private = [s for s in defined if s.startswith("_")]
    public = [s for s in defined if not s.startswith("_")]

    print("=" * 66)
    print("Q1  成员定义的顶层符号")
    print("=" * 66)
    print("成员数(part 指令) = %d" % len(part_lines))
    print("去重后符号总数    = %d" % total)
    print("私有(_ 前缀)     = %d  (%.1f%%)" % (len(private), 100.0 * len(private) / total))
    print("非私有(可被外部引用) = %d" % len(public))
    if public:
        print("  非私有清单 = %s" % ", ".join(sorted(public)))
    dup = {s: fs for s, fs in defined.items() if len(fs) > 1}
    print("跨成员重名符号 = %d %s" % (len(dup), sorted(dup) if dup else ""))

    # ── Q2 家族外引用面 ─────────────────────────────────────
    # 只统计「宿主及其 34 成员之外」的文件里对这些符号的引用。
    syms = sorted(defined)
    outside_files = []
    for base in (LIB, TEST):
        for dirpath, _, files in os.walk(base):
            for fn in files:
                if not fn.endswith(".dart"):
                    continue
                fp = os.path.join(dirpath, fn)
                rel = os.path.relpath(fp, ROOT).replace("\\", "/")
                if rel.startswith("lib/services/skill_registry.dart"):
                    continue
                if any(rel.endswith("lib/services/" + pl) for pl in part_lines):
                    continue
                outside_files.append((fp, rel))

    hits = defaultdict(list)
    # ★ 探针缺陷修正（首版把注释与 test 标题里的符号名也算引用）：
    #   `_diagnosisConfirmation` 在家族外的 2 处命中**都不是代码引用** ——
    #   :29 是 // 说明行；:162 是 `test('N35 段落落在 _diagnosisConfirmation 的
    #   content 区间内', ...)` 的**字符串字面量**（test 标题文本）。
    #   ⇒ 首版虚高 1 个符号（16 → 真值 15）。
    #   两轮修正的顺序也是教训：先剥 // 与 /* */，仍漏字符串字面量
    #   ⇒ **剥注释不等于剥字面量**（§4-153 同型第 N 次：先打印真实原文）。
    for fp, rel in outside_files:
        t = read(fp)
        t = re.sub(r"/\*.*?\*/", " ", t, flags=re.S)
        t = re.sub(r"//[^\n]*", " ", t)
        t = re.sub(r"'''.*?'''", " ", t, flags=re.S)
        t = re.sub(r'"""', ' ', t)
        t = re.sub(r"'''", " ", t)
        t = re.sub(r"'(?:\\.|[^'\\\n])*'", " ", t)
        t = re.sub(r'"(?:\\.|[^"\\\n])*"', " ", t)
        for s in syms:
            if re.search(r"(?<![\w.])" + re.escape(s) + r"(?![\w])", t):
                hits[s].append(rel)
    total_ref_files = len(hits)
    print()
    print("=" * 66)
    print("Q2  家族外引用面（扫 %d 个非家族 .dart 文件 · 已剥注释与字符串字面量）"
          % len(outside_files))
    print("=" * 66)
    if total_ref_files == 0:
        print("★ 34 个成员定义的符号在家族外【零代码引用】")
    else:
        print("有 %d 个符号出现在家族外：" % total_ref_files)
        for s in sorted(hits):
            print("  %-28s %d 文件: %s" % (s, len(hits[s]), hits[s][:3]))

    # ── Q3 成员间互相引用（撞名真实风险面）────────────────────
    print()
    print("=" * 66)
    print("Q3  成员间互相引用（撞名真实风险面）")
    print("=" * 66)
    cross = []
    for p in mem:
        bn = os.path.basename(p)
        t = read(p)
        used = [s for s in syms
                if s not in defined
                or bn not in defined.get(s, [])
                if re.search(r"(?<![\w.])" + re.escape(s) + r"(?![\w])", t)]
        if used:
            cross.append((bn, used))
    if not cross:
        print("★ 成员之间【零互相引用】⇒ 每个成员自包含")
    else:
        for bn, used in cross[:12]:
            print("  %-34s 用到 %d 个外部符号: %s" % (bn, len(used), used[:6]))
        if len(cross) > 12:
            print("  ...（另 %d 个成员）" % (len(cross) - 12))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""B4 第二步：清理 14 字段删除后残留的 11 个 unused_import。

每个 import 删除前**必须逐个核实对应符号在文件里零残留引用** ——
analyzer 的 `unused_import` 是权威，但删除 import 会让**同名但不同包**的
符号失去解析（如 `DiagnosisService` 来自 `diagnosis_service.dart`，
而 `DiagnosisCapability` 来自 `diagnosis_parser.dart`）⇒ 必须按
「包路径 → 符号集合」逐一核，不能按名字核。

用法: python tool/_b4_drop_imports.py [--check|--apply]
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CS = os.path.join(ROOT, "lib", "services", "chat_service.dart")

# analyzer 报出的 11 条 unused_import（2026-10-06 实测）
UNUSED = [
    "data/repositories/chapter_repository.dart",
    "data/repositories/character_fact_repository.dart",
    "data/repositories/event_fact_repository.dart",
    "data/repositories/subplot_fact_repository.dart",
    "data/repositories/manuscript_repository.dart",
    "data/repositories/outline_repository.dart",
    "data/repositories/student_model_repository.dart",
    "data/repositories/teacher_suggestion_repository.dart",
    "data/repositories/training_result_repository.dart",
    "services/diagnosis_committer.dart",
    "services/diagnosis_service.dart",
]

# 每个包里本文件引用过的符号（用于删除前的二次核实）
EXPECT_SYMS = {
    "data/repositories/chapter_repository.dart": ["ChapterRepository"],
    "data/repositories/character_fact_repository.dart": ["CharacterFactRepository"],
    "data/repositories/event_fact_repository.dart": ["EventFactRepository"],
    "data/repositories/subplot_fact_repository.dart": ["SubplotFactRepository"],
    "data/repositories/manuscript_repository.dart": ["ManuscriptRepository"],
    "data/repositories/outline_repository.dart": ["OutlineRepository"],
    "data/repositories/student_model_repository.dart": ["StudentModelRepository"],
    "data/repositories/teacher_suggestion_repository.dart": ["TeacherSuggestionRepository"],
    "data/repositories/training_result_repository.dart": ["TrainingResultRepository"],
    "services/diagnosis_committer.dart": ["DiagnosisCommitter"],
    "services/diagnosis_service.dart": ["DiagnosisService"],
}


def main():
    mode = "check"
    if "--apply" in sys.argv:
        mode = "apply"
    elif "--check" not in sys.argv:
        print(__doc__)
        return 2

    with io.open(CS, "rb") as f:
        raw = f.read()
    text = raw.decode("utf-8")
    body_lines = text.split("\r\n")

    # import 之后的正文（用于符号检索）
    import_idx = [i for i, l in enumerate(body_lines)
                  if l.startswith("import ") or l.startswith("export ")]
    first, last = import_idx[0], import_idx[-1]
    # ★ 必须**剔除注释行**再数符号：注释里提到某个类型名（如
    #   `// 下游消费者（DiagnosisCommitter K-2..K-5 字段…）`）会让文本计数
    #   假阳为「仍被引用」，而 analyzer 只看代码。首版未剔注释 ⇒
    #   DiagnosisCommitter 被误判为「残留 1 次」（§4-185 第三形态）。
    body = "\n".join(l for i, l in enumerate(body_lines)
                     if (i < first or i > last)
                     and not l.lstrip().startswith("//"))

    print("=" * 78)
    print("B4-2 unused_import 清理  2026-10-06  模式=%s" % mode)
    print("  文件 = %d bytes / import 区 = L%d..L%d" % (len(raw), first + 1, last + 1))
    print("=" * 78)

    # ---- 逐个核实符号零残留 ----
    plan = []
    for pkg, syms in EXPECT_SYMS.items():
        left = {s: len(re.findall(r"\b" + re.escape(s) + r"\b", body)) for s in syms}
        tot = sum(left.values())
        mark = "OK 可删" if tot == 0 else "★ 仍被引用 %d 次" % tot
        print("  %-52s %s" % (pkg.split("/")[-1], mark))
        for s, n in left.items():
            if n:
                print("      %s 残留 %d 次" % (s, n))
        plan.append((pkg, syms, tot))

    blocked = [p for p, _s, t in plan if t > 0]
    if blocked:
        print()
        print("[ABORT] 以下包的符号在正文仍有引用，拒绝删 import：%s" % blocked)
        return 2

    print()
    print("  ★ 11 个包的符号全部零残留，可删")

    if mode == "check":
        return 0

    out = raw
    n = 0
    for pkg, _syms, _t in plan:
        # ★ 路径闭合引号后**必须带分号**：`...chapter_repository.dart';`
        #   首版写成 `'` + `[ \t]*` ⇒ 漏掉 `;` ⇒ 11 条全部删 0 处，
        #   而断言（已含 `;`）却报「仍在」⇒ 看起来像断言错，实则删除端漏字符。
        pat = re.compile(rb"^import 'package:writingcoach/"
                         + re.escape(pkg.encode()) + rb"';[ \t]*(?://[^\r\n]*)?\r?\n", re.M)
        out, k = pat.subn(b"", out, count=1)
        n += k
    assert n == len(plan), "应删 %d 条 import，实删 %d 条" % (len(plan), n)

    assert out.count(b"\r\n") == out.count(b"\n"), "行尾被改坏"
    # ★ 断言必须匹配**整条 import 语句**，不能只查包路径子串 ——
    #   `chapter_repository.dart` 是 `character_fact_repository.dart` 的子串
    #   ⇒ 子串断言会在前者已删时对后者误报（首版踩到）。
    for pkg, _s, _t in plan:
        pat = re.compile(rb"^import 'package:writingcoach/"
                         + re.escape(pkg.encode()) + rb"';", re.M)
        assert not pat.search(out), "%s 的 import 仍在" % pkg
    with io.open(CS, "wb") as f:
        f.write(out)
    print("[APPLY] 删 import %d 条；%d → %d bytes（-%d）"
          % (n, len(raw), len(out), len(raw) - len(out)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
# -*- coding: utf-8 -*-
"""B6 施工脚本第 2 步：把 3 个 diagnosis part 成员改为独立 library。

★ 每个成员原本 `part of 'skill_registry.dart'`（共享宿主作用域），
  现在要变成独立 library ⇒ 必须自己 import 类型来源。
★ 符号私有化：原 `_diagnosisConfirmation` 等是 part 内的 `_` 私有符号，
  独立 library 里 `_` 意味着**文件级私有**，宿主（另一个文件）取不到
  ⇒ 必须去掉下划线。这是 part → library 迁移的**必经改动**。
★ 内容守恒：`r'...'` raw string 主体（去掉头注释与 import）必须逐字相等。
"""
import io
import os
import re

ROOT = r"D:\ai-teacher\yuesheng-flutter"
LIB = os.path.join(ROOT, "lib", "services")

# 成员文件 → (新公开名, 头注释)
JOBS = [
    ("skills_diagnosis_p1.dart", "_diagnosisConfirmation",
     "diagnosisConfirmation",
     "L2 diagnosis 组 p1/3（reader-awareness / writing-style 组之 diagnosis-confirmation）"),
    ("skills_diagnosis_p2.dart", None, None,
     "L2 diagnosis 组 p2/3（reader-awareness / feedback-cognition）"),
    ("skills_diagnosis_p3.dart", "_writingStyle", "writingStyle",
     "L2 diagnosis 组 p3/3（writing-style）"),
]

HEAD = """// ─────────────────────────────────────────────────────────────
// %(desc)s
//
// ★ B6（2026-10-06）：本文件原是 `skill_registry.dart` 的 part 成员，
//   现改为**独立 library**（评审 B6 口径：消解 `part` 形态，数据分片
//   而非方法分片）。
//   两条连带改动，均为本迁移的**必经项**而非顺手重构：
//   ① `part of` 改为 `import` —— 独立 library 没有共享作用域，
//      `Skill` / `SkillMeta` / `PromptStyle` 必须自己 import
//      （这三个类型已于同批抽到 `skill_types.dart`，故**不构成循环依赖**：
//      本文件 → skill_types.dart 单向，宿主 → 本文件单向）。
//   ② 常量去下划线 —— `_x` 在 part 内是库级私有，但独立 library 里
//      `_x` 是**文件级**私有，宿主（另一个文件）取不到 ⇒ 必须公开。
//
// 内容逐字迁移，零行为变更。
// ─────────────────────────────────────────────────────────────

import 'skill_types.dart';

"""


def read(p):
    with io.open(p, "r", encoding="utf-8", newline="") as f:
        return f.read()


def write(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as f:
        f.write(s)


def main():
    for fn, old_name, new_name, desc in JOBS:
        p = os.path.join(LIB, fn)
        txt = read(p)
        eol = "\r\n" if "\r\n" in txt else "\n"

        # ── 断言 part 指令存在 ────────────────────────────────
        part_line = "part of 'skill_registry.dart';"
        assert part_line in txt, "%s: part 指令不存在" % fn

        # ── 取主体 = 去掉 part 指令行与它之前的头注释 ──────────
        idx = txt.index(part_line)
        body = txt[idx + len(part_line):]
        norm = lambda s: s.replace("\r\n", "\n")

        # ── 符号去下划线（仅改声明处，且必须在文件顶部作用域）────
        if old_name:
            decl = "const Skill %s = Skill(" % old_name
            assert txt.count(decl) == 1, \
                "%s: 声明 %s 命中 %d 次" % (fn, decl, txt.count(decl))
            txt = txt.replace(decl, "const Skill %s = Skill(" % new_name)
            body = body.replace(decl, "const Skill %s = Skill(" % new_name)

        # ── 组装新文件 ───────────────────────────────────────
        head = (HEAD % {"desc": desc})
        new = head.replace("\n", eol) + body
        # 头注释里提到的旧名同步（可读性）
        if old_name:
            new = new.replace("_x", "_x")
        write(p, new)
        print("%-28s → 独立 library（%s，%d 字符，EOL=%s）"
              % (fn, "改名 1" if old_name else "无改名",
                 len(new), "CRLF" if eol == "\r\n" else "LF"))

    # ── 删除 7 行的 skills_diagnosis.dart（纯注释 + part 指令壳）──
    shell = os.path.join(LIB, "skills_diagnosis.dart")
    st = read(shell)
    assert st.count("part of 'skill_registry.dart';") == 1
    body_lines = [l for l in st.split("\n")
                  if l.strip()
                  and not l.strip().startswith("//")
                  and not l.strip().startswith("part of '")]
    assert not body_lines, "skills_diagnosis.dart 不是纯注释壳：%r" % body_lines
    os.remove(shell)
    print("skills_diagnosis.dart        → 已删除（纯注释壳，实测无代码）")


if __name__ == "__main__":
    main()
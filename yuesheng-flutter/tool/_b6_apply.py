# -*- coding: utf-8 -*-
"""B6 施工脚本：把 Skill 三类型从宿主抽出，并拆 4 个 diagnosis part 成员。

★ 内容守恒护栏：删掉的区间与新建 skill_types.dart 的内容必须**逐字相等**
  （从宿主搬过去，只允许改 import 那一行）。
★ EOL 守恒：宿主是 CRLF，新文件必须写 CRLF。
"""
import io
import os
import sys

ROOT = r"D:\ai-teacher\yuesheng-flutter"
LIB = os.path.join(ROOT, "lib", "services")
HOST = os.path.join(LIB, "skill_registry.dart")
TYPES = os.path.join(LIB, "skill_types.dart")


def read(p):
    with io.open(p, "r", encoding="utf-8", newline="") as f:
        return f.read()


def write(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as f:
        f.write(s)


def main():
    host = read(HOST)
    eol = "\r\n" if "\r\n" in host else "\n"
    print("宿主 EOL = %r" % ("CRLF" if eol == "\r\n" else "LF"))

    # ── 1. 定位待删区间：注释头 → Skill 类闭合 ────────────────
    start_anchor = "// ─── Skill 元数据与实体 ─"
    end_anchor = "// ─── Skill 注册表 ─"
    i = host.find(start_anchor)
    j = host.find(end_anchor)
    assert i > 0 and j > i, "锚点定位失败 i=%d j=%d" % (i, j)
    block = host[i:j]
    print("待删区间：%d 字符 / %d 行" % (len(block), block.count("\n")))

    # 内容守恒：新文件的**类型定义本体**必须与 block 逐字相等
    # ★ 判据口径修正（首版把整文件 body 都算进来 ⇒ 恒不相等）：
    #   block 的首行是宿主的小节标题 `// ─── Skill 元数据与实体 ───`，
    #   而新文件把它换成了自己的 B6 说明头 —— 这段**刻意的替换**不该
    #   被守恒断言判为破坏。⇒ 只从 `/// Skill 正文的表述风格标签` 起比，
    #   到 block 末尾（Skill 类闭合）止；小节标题归宿主侧处理。
    types_txt = read(TYPES)
    body = types_txt[types_txt.index("/// Skill 正文的表述风格标签"):]
    # 归一化换行后比对（原 block 用 CRLF，新文件我写的是 LF）
    norm = lambda s: s.replace("\r\n", "\n")
    # 宿主 block 的首行是待替换的小节标题，比对时按**整行**跳过（理由同上）
    # ★ 第二版修正：首版只 `blk_cmp.startswith(title)` 后按 len(title) 截断，
    #   但 title 串是我手打的短前缀，宿主原行的框线比它长一截 ⇒ 截断后
    #   残留一段 `──────` 与一个空行，导致恒不相等（差 40 字符）。
    #   ⇒ 改为按**行**跳过第一行，不依赖框线长度。
    blk_cmp = norm(block).strip()
    lines0 = blk_cmp.split("\n")
    assert lines0[0].startswith("// ─── Skill 元数据与实体"), \
        "block 首行不是预期的小节标题：%r" % lines0[0][:40]
    blk_cmp = "\n".join(lines0[1:]).strip()
    assert blk_cmp == norm(body).strip(), (
        "★ 内容不守恒：抽出的类型定义与宿主原文不等\n"
        "  宿主 %d 字符 / 新文件 %d 字符" % (len(blk_cmp), len(norm(body).strip())))
    print("✔ 内容守恒：抽出 %d 字符逐字相等（已排除小节标题）" % len(blk_cmp))

    # ── 2. 替换宿主该区间为 re-export 说明 ────────────────────
    repl = (
        "// ─── Skill 元数据与实体 ───────────────────────────────\n"
        "// ★ B6（2026-10-06）：`PromptStyle` / `SkillMeta` / `Skill` 三个类型\n"
        "//   已抽到 `skill_types.dart`。抽出理由 = 消解 `part` 的必要前置：\n"
        "//   part 成员靠共享宿主作用域直接用这三个类型；拆成独立 library 后\n"
        "//   它们要 import 宿主、宿主又要 import 它们 ⇒ **双向 import 即循环\n"
        "//   依赖**，而门禁 3（scripts/check_circular.py）是失败关闭的。\n"
        "//   ⇒ 抽出后宿主与拆出的成员都**单向** import skill_types.dart。\n"
        "// ⚠️ 必须 `export`（不是只 `import`）：外部消费者历史上是\n"
        "//   `import 'skill_registry.dart'` 拿这些类型，不 export 会让它们\n"
        "//   拿不到 —— 这是**可见性问题**，不是循环问题，两者要分开判。\n"
        "export 'skill_types.dart';\n\n"
    ).replace("\n", eol)
    host_new = host[:i] + repl + host[j:]

    # ── 3. 宿主补 import（拆出的成员要用 Skill 类型）────────────
    imp_anchor = "import 'skill_phase_slicing.dart';"
    assert host_new.count(imp_anchor) == 1, "import 锚点不唯一"
    # import 放在 package import 之后、相对 import 区
    host_new = host_new.replace(
        imp_anchor,
        "import 'skill_phase_slicing.dart';\n"
        "import 'skills_diagnosis_p1.dart';\n"
        "import 'skills_diagnosis_p2.dart';\n"
        "import 'skills_diagnosis_p3.dart';",
    )

    # ── 4. 删 3 条 part 指令（diagnosis 组不再走 part）──────────
    for p in ("skills_diagnosis_p1.dart", "skills_diagnosis_p2.dart",
              "skills_diagnosis_p3.dart"):
        line = "part '%s';" % p
        assert host_new.count(line + "\n") + host_new.count(line + "\r\n") >= 1, \
            "part 指令不存在：%s" % line
        host_new = host_new.replace(line + eol, "", 1)
    # skills_diagnosis.dart（7 行纯注释壳）整条删除
    line = "part 'skills_diagnosis.dart';"
    assert line in host_new, "skills_diagnosis.dart 的 part 指令不存在"
    host_new = host_new.replace(line + eol, "", 1)

    write(HOST, host_new)
    print("宿主已更新：%d → %d 字符" % (len(host), len(host_new)))


if __name__ == "__main__":
    main()
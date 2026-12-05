#!/usr/bin/env python3
"""B4 死字段清理前的**只读取证**：核实 14 个字段的真实消费面。

2026-10-06。起因：analyzer（临时删 `ignore_for_file: unused_field` 后）
报 14 条 `unused_field`，而早前一次 grep 统计说 `_diagnosis` 在 extension 区
出现 6 次 ⇒ **两个工具结论矛盾**。按 §4-153「探针与被测脚本矛盾时先信被测脚本」，
本脚本用**三种独立口径**复核，并解释矛盾来源。

三种口径（互相独立，不共用正则）：
  口径1 analyzer  —— 唯一权威（Dart 语义级），由调用方跑
  口径2 词边界计数 —— 类内 `_field` 出现次数（区分声明/赋值/消费）
  口径3 构造点解析 —— 逐个 `ChatService(` 调用块解析出实参名集合

★ 本脚本要防的具体陷阱：**具名参数的文本搜索会跨类误匹配**。
`grep 'diagnosis:'` 会同时命中 `ChatService(diagnosis: ...)`、
`DiagnosisCommitter(diagnosis: ...)`、`TeacherSession(diagnosis: ...)` 等
⇒ 「test=38」这类数字**不能**当作 ChatService 的传参面。
只有口径3（限定在 ChatService( ... ) 的括号块内）才作数。

只读：不写任何文件。
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FIELDS = [
    "_studentModelRepo", "_chapterRepo", "_manuscriptRepo", "_diagnosisService",
    "_teacherSuggestionRepo", "_trainingResultRepo", "_genUi", "_material",
    "_diagnosis", "_characterFactRepo", "_eventFactRepo", "_subplotFactRepo",
    "_outlineRepo", "_diagnosisCommitter",
]

CS = os.path.join(ROOT, "lib", "services", "chat_service.dart")


def read(p):
    with io.open(p, encoding="utf-8", newline="") as f:
        return f.read()


def find_call_blocks(text):
    """逐个提取 `ChatService(` 的括号块（支持嵌套括号 + 跨行 + 注释粗筛）。"""
    blocks = []
    for m in re.finditer(r"(?<![\w.])ChatService\s*\(", text):
        i = m.end()          # 指向 '(' 之后
        depth = 1
        j = i
        n = len(text)
        while j < n and depth > 0:
            c = text[j]
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
            elif c in "\"'":
                q = c
                j += 1
                while j < n and text[j] != q:
                    j += 2 if text[j] == "\\" else 1
            j += 1
        blocks.append((m.start(), i, j, text[i:j - 1]))
    return blocks


def named_args(block):
    """从实参块里取 `name:` 形式的具名参数（只看顶层逗号分隔的片段）。"""
    out = []
    depth = 0
    cur = []
    k = 0
    n = len(block)
    while k < n:
        c = block[k]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "," and depth == 0:
            seg = "".join(cur).strip()
            m = re.match(r"^([A-Za-z_]\w*)\s*:", seg)
            if m:
                out.append(m.group(1))
            cur = []
        else:
            cur.append(c)
        k += 1
    seg = "".join(cur).strip()
    m = re.match(r"^([A-Za-z_]\w*)\s*:", seg)
    if m:
        out.append(m.group(1))
    return out


def walk(exts):
    for base, _dirs, files in os.walk(ROOT):
        rel = os.path.relpath(base, ROOT)
        if any(part in rel.split(os.sep) for part in
               (".git", "build", ".dart_tool", "outputs", "node_modules")):
            continue
        for f in files:
            if f.endswith(exts):
                yield os.path.join(base, f)


def main():
    print("=" * 84)
    print("B4 死字段取证  2026-10-06（只读）")
    print("=" * 84)

    cs = read(CS)
    cs_norm = cs.replace("\r\n", "\n")

    # ---- 口径2：类内词边界计数 ----
    print()
    print("【口径2】类内出现次数（词边界）")
    print("  %-24s %6s %6s %6s  %s" % ("字段", "总次", "声明", "赋值", "消费(=总-声明-赋值)"))
    consume = {}
    for f in FIELDS:
        total = len(re.findall(r"\b" + re.escape(f) + r"\b", cs_norm))
        # ★ 声明形态是 `final <Type> _name;`（**带类型**），
        #   不是 `final _name;`。首版正则写 `final\s+_name` 漏掉全部声明
        #   ⇒ 声明数全 0 ⇒ 「消费 = 总 − 声明 − 赋值」全被算成 1（假消费）。
        decl = len(re.findall(r"^\s*(?:late\s+)?final\s+[\w<>,?\s]+?\s+" +
                              re.escape(f) + r"\s*;", cs_norm, re.M))
        assign = len(re.findall(r"^\s*" + re.escape(f) + r"\s*=", cs_norm, re.M))
        real = total - decl - assign
        consume[f] = real
        flag = "" if real == 0 else "  ← 有消费！"
        print("  %-24s %6d %6d %6d  %d%s" % (f, total, decl, assign, real, flag))

    # ---- 口径3：ChatService 构造点实参 ----
    print()
    print("【口径3】ChatService( ... ) 构造点的具名实参")
    files = list(walk((".dart",)))
    call_sites = []
    arg_counter = {}
    for p in files:
        if os.path.normpath(p) == os.path.normpath(CS):
            continue                      # 类自己声明不算调用点
        t = read(p).replace("\r\n", "\n")
        for (s, i, j, block) in find_call_blocks(t):
            args = named_args(block)
            call_sites.append((os.path.relpath(p, ROOT), t[:s].count("\n") + 1, args))
            for a in args:
                arg_counter[a] = arg_counter.get(a, 0) + 1

    print("  构造点总数 = %d（已排除类声明自身）" % len(call_sites))
    print()
    print("  %-24s %s" % ("字段", "作为 ChatService 实参出现的次数"))
    to_remove = []
    for f in FIELDS:
        pub = f.lstrip("_")
        cnt = arg_counter.get(pub, 0)
        mark = "" if cnt == 0 else "  ← 传参面 %d 处" % cnt
        if cnt == 0:
            to_remove.append((f, pub, 0))
        print("  %-24s %6d%s" % (f, cnt, mark))

    # ---- 汇总 ----
    print()
    print("=" * 84)
    print("汇总：可删 / 需留")
    print("=" * 84)
    keep = [f for f in FIELDS if consume[f] > 0]
    drop = [f for f in FIELDS if consume[f] == 0]
    print("  类内有消费（必须留）= %d: %s" % (len(keep), keep or "无"))
    print("  类内零消费        = %d: %s" % (len(drop), ", ".join(drop)))

    # 构造实参面：删字段会让调用方多传/少传参数
    print()
    print("  ★ 删字段的连带面（按实参出现次数）:")
    zero_arg = [f for f, p, c in to_remove if c == 0]
    nonzero_arg = [(f, p, c) for f, p, c in to_remove if c > 0]
    print("    实参面为 0（删字段不影响任何调用点）= %d" % len(zero_arg))
    if nonzero_arg:
        print("    ★ 实参面 > 0，删除需同步改调用点:")
        for f, p, c in nonzero_arg:
            print("        %-24s %d 处" % (p, c))

    print()
    print("  矛盾解释：「grep 统计说 _diagnosis 出现 6 次」——")
    print("    实测 _diagnosis 类内词边界计数 = %d" % consume["_diagnosis"])
    hits = [c for c in call_sites if "diagnosis" in " ".join(c[2])]
    print("    原因：旧统计按文本 'diagnosis' 搜（含 _diagnosisCommitter 等前缀、")
    print("          以及其他类的 diagnosis: 实参）⇒ 跨类/跨前缀误匹配。")
    print("    按 §4-153：analyzer 与 grep 矛盾时先信 analyzer（Dart 语义级）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
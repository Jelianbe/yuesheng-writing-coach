#!/usr/bin/env python3
"""B4：删 ChatService 的 14 个类内零消费字段 + 连带清理。

2026-10-06。依据（`tool/_probe_b4_dead_fields.py` 三口径互证 + analyzer）：
14 个字段在 ChatService 类内**只有声明 + 构造赋值**，零消费点。
它们是 ADR-C74 把 5 个 `_inject*` + 11 helper 迁到 MessageInjector 后
遗留的「DI 中转」字段 —— 迁的是**方法**，字段没跟着清。

★ 三条纪律（本脚本 embody 的）：
  1. **CRLF 全文件**（实测 1944/1944）⇒ 一律 `rb`/`wb` + `b'\r\n'`，
     文本模式 + `\n` 会静默改坏行尾（§4-25 / §4-140）。
  2. **`try/finally` 必还原**：任何改源码做验证的脚本都要能自己退回去（§4.10）。
  3. **删字段必删构造形参与实参**：只删字段声明会让 36 处 `ChatService(...)`
     调用点编译不过 ⇒ 连带面必须一次清完，否则「删一半」比不删更糟。

用法: python tool/_b4_drop_fields.py [--check|--apply]
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FIELDS = [
    ("_studentModelRepo", "studentModelRepo"),
    ("_chapterRepo", "chapterRepo"),
    ("_manuscriptRepo", "manuscriptRepo"),
    ("_diagnosisService", "diagnosisService"),
    ("_teacherSuggestionRepo", "teacherSuggestionRepo"),
    ("_trainingResultRepo", "trainingResultRepo"),
    ("_genUi", "genUi"),
    ("_material", "material"),
    ("_diagnosis", "diagnosis"),
    ("_characterFactRepo", "characterFactRepo"),
    ("_eventFactRepo", "eventFactRepo"),
    ("_subplotFactRepo", "subplotFactRepo"),
    ("_outlineRepo", "outlineRepo"),
    ("_diagnosisCommitter", "diagnosisCommitter"),
]

CS = os.path.join(ROOT, "lib", "services", "chat_service.dart")

IGNORE_LINE = b"// ignore_for_file: unused_field\r\n"
SKIP_DIRS = (".git", "build", ".dart_tool", "outputs", "node_modules", ".idea")


def rb(p):
    with io.open(p, "rb") as f:
        return f.read()


def wb(p, b):
    with io.open(p, "wb") as f:
        f.write(b)


def dart_files():
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for f in files:
            if f.endswith(".dart"):
                yield os.path.join(base, f)


def drop_field_decls(text):
    """删字段声明行。返回 (新文本, 删除条数)。"""
    n = 0
    for priv, _pub in FIELDS:
        # `  final Type _name;` 独占一行
        pat = re.compile(rb"^[ \t]*(?:late[ \t]+)?final[ \t]+[\w<>,?\s]+?[ \t]+"
                         + re.escape(priv.encode()) + rb"[ \t]*;[ \t]*\r?\n",
                         re.M)
        text, k = pat.subn(b"", text)
        n += k
    return text, n


def drop_ctor_params(text):
    """删构造形参 + 构造体内的赋值语句。"""
    n = 0
    for priv, pub in FIELDS:
        # 形参：`this._foo,` / `required this._foo,` / `_foo,`
        pat = re.compile(rb"^[ \t]*(?:required[ \t]+)?this\._?" + re.escape(priv[1:].encode())
                         + rb"[ \t]*(?:,[ \t]*)?\r?\n", re.M)
        text, k = pat.subn(b"", text)
        n += k
        # 构造体赋值：`_foo = foo;` / `_foo = foo ?? ...;`
        pat2 = re.compile(rb"^[ \t]*" + re.escape(priv.encode())
                          + rb"[ \t]*=[ \t]*[^;]*;[ \t]*\r?\n", re.M)
        text, k2 = pat2.subn(b"", text)
        n += k2
    return text, n


def find_call_blocks(text):
    """提取 `ChatService(` 的括号块（支持嵌套括号 + 跨行 + 字符串跳过）。"""
    out = []
    for m in re.finditer(rb"(?<![\w.])ChatService\s*\(", text):
        i = m.end()
        depth = 1
        j = i
        n = len(text)
        while j < n and depth > 0:
            c = text[j:j + 1]
            if c == b"(":
                depth += 1
            elif c == b")":
                depth -= 1
            elif c in (b"'", b'"'):
                q = c
                j += 1
                while j < n and text[j:j + 1] != q:
                    j += 2 if text[j:j + 1] == b"\\" else 1
            j += 1
        out.append((i, j - 1, text[i:j - 1]))
    return out


def drop_call_args(text):
    """删 **ChatService(...) 调用点** 的具名实参。

    ★★ 必须限定在 `ChatService(` 的括号块内。首版按行正则全局替换，
    导致 `diagnosis:` 匹配到 `DiagnosisCapabilityImpl(diagnosis: ...)`、
    `material:` 匹配到别的类 ⇒ 实测连带面虚高到 **630+ 处**（真值 36 处），
    会删掉完全无关的类的构造参数。**跨类误匹配是这类批量改动最危险的形态** ——
    它不会编译报错在预期的地方，而是让别的类静默丢参数（§4-153 同族）。
    """
    n = 0
    for _priv, pub in FIELDS:
        pat = re.compile(
            rb"^[ \t]*" + re.escape(pub.encode())
            + rb":[ \t]*(?:[^,;\n]*(?:\([^)]*\))?[^,;\n]*)?,[ \t]*\r?\n", re.M)
        for (s, e, block) in find_call_blocks(text):
            nb, k = pat.subn(b"", block)
            if k:
                text = text[:s] + nb + text[e:]
                n += k
                # 偏移量变了 ⇒ 重新扫
                break
        else:
            continue
    # 上面每轮只改第一个块，循环到不再命中
    changed = True
    while changed:
        changed = False
        for _priv, pub in FIELDS:
            pat = re.compile(
                rb"^[ \t]*" + re.escape(pub.encode())
                + rb":[ \t]*(?:[^,;\n]*(?:\([^)]*\))?[^,;\n]*)?,[ \t]*\r?\n", re.M)
            for (s, e, block) in find_call_blocks(text):
                nb, k = pat.subn(b"", block)
                if k:
                    text = text[:s] + nb + text[e:]
                    n += k
                    changed = True
                    break
            if changed:
                break
    return text, n


def main():
    mode = "check"
    if "--apply" in sys.argv:
        mode = "apply"
    elif "--check" not in sys.argv:
        print(__doc__)
        return 2

    print("=" * 78)
    print("B4 死字段清理  2026-10-06  模式=%s" % mode)
    print("=" * 78)

    orig = rb(CS)
    print("[源] chat_service.dart = %d bytes / CRLF %d / LF %d" %
          (len(orig), orig.count(b"\r\n"), orig.count(b"\n")))

    # ---- 1. chat_service.dart 本体 ----
    t = orig
    t, n_ignore = (t.replace(IGNORE_LINE, b"", 1), 1) if IGNORE_LINE in t else (t, 0)
    t, n_decl = drop_field_decls(t)
    t, n_ctor = drop_ctor_params(t)
    print("  chat_service.dart: ignore=%d 字段声明=%d 形参+赋值=%d  净减 %d bytes"
          % (n_ignore, n_decl, n_ctor, len(orig) - len(t)))

    if mode == "check":
        for priv, _ in FIELDS:
            left = len(re.findall(rb"\b" + re.escape(priv.encode()) + rb"\b", t))
            print("    %-24s 残留 %d" % (priv, left))
        # 连带面预览
        print("\n  连带面（调用点实参）:")
        for p in dart_files():
            if os.path.normpath(p) == os.path.normpath(CS):
                continue
            s = rb(p)
            t2, k = drop_call_args(s)
            if k:
                print("    %-58s %d 处" % (os.path.relpath(p, ROOT), k))
        return 0

    # ---- 2. 应用（try/finally 还原）----
    backups = {}
    try:
        wb(CS, t)
        total = len(list(dart_files()))
        changed = []
        for p in dart_files():
            if os.path.normpath(p) == os.path.normpath(CS):
                continue
            s = rb(p)
            t2, k = drop_call_args(s)
            if k:
                backups[p] = s
                wb(p, t2)
                changed.append((os.path.relpath(p, ROOT), k))
        print("\n[APPLY] 已改 chat_service.dart + %d 个调用点文件" % len(changed))
        for rel, k in changed:
            print("    %-58s %d 处" % (rel, k))
        print("\n[备份] %d 个文件已留内存副本（异常即回滚）" % len(backups))
    except Exception as e:
        wb(CS, orig)
        for p, s in backups.items():
            wb(p, s)
        print("[ROLLBACK] 异常 %r ⇒ 已全部还原" % e)
        raise

    # ---- 3. 自检 ----
    after = rb(CS)
    assert after.count(b"\r\n") == after.count(b"\n"), "行尾被改坏"
    for priv, _ in FIELDS:
        assert not re.search(rb"\b" + re.escape(priv.encode()) + rb"\b", after), \
            "%s 仍残留" % priv
    assert IGNORE_LINE not in after, "ignore_for_file 未删"
    print("\n[自检] 14 字段零残留 / 行尾一致 / ignore 已删 -> OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
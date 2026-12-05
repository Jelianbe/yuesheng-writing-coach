#!/usr/bin/env python3
"""B4 修正版删除器：按**真实语法形态**精确手术。

2026-10-06。首版失败复盘（保留在 commit message 与 §4-185）：
  首版假设形参是 `this._foo,` / `_foo,` ⇒ **实测真实形态是 `required Type foo,`**
  （无 `this.`、带类型）⇒ 形参**一个都没删掉**；
  而赋值正则 `^_foo = ...`（要求行首无缩进）匹配到了**别处**，
  analyzer 报 `final_not_initialized_constructor` + `missing_initializer` ⇒
  **字段声明被删、赋值还在** ⇒ 编译破碎。
  ⇒ 「正则没匹配上」与「匹配上了但匹配错地方」在外观上都是「删了但编译不过」，
    只能靠 analyzer 区分（这是 §4-153 的第三个实例）。

本版三处修正：
  1. 形参正则匹配 `^\s*(required\s+)?<Type>\s+<name>,` —— 带类型、无 `this.`
  2. 赋值正则**必须锚定在构造器初始化列表内**：即形参块之后、`;` 之前
  3. ★ 删字段前**逐个核对该字段在类内的真实消费点**（不是靠正则猜）

用法: python tool/_b4_drop_fields2.py [--check|--apply]
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (私有字段, 构造形参名, 类型关键字)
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
SKIP_DIRS = (".git", "build", ".dart_tool", "outputs", "node_modules", ".idea")


def rb(p):
    with io.open(p, "rb") as f:
        return f.read()


def dart_files():
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for f in files:
            if f.endswith(".dart"):
                yield os.path.join(base, f)


def find_ctor(text):
    """定位 `ChatService({ ... }) :` 构造器，返回 (形参区起, 形参区止, 初始化列表起, 止)。"""
    m = re.search(rb"\n  ChatService\(\{", text)
    if not m:
        return None
    # 形参区：从 '{' 到匹配的 '}'
    i = text.index(b"{", m.start())
    depth = 1
    j = i + 1
    while depth:
        c = text[j:j + 1]
        if c == b"{":
            depth += 1
        elif c == b"}":
            depth -= 1
        j += 1
    params_end = j - 1
    # 初始化列表：`}) :` 到 `;`
    k = text.index(b")", params_end) + 1
    semi = text.index(b";", k)
    return (i, params_end, k, semi)


def main():
    mode = "check"
    if "--apply" in sys.argv:
        mode = "apply"
    elif "--check" not in sys.argv:
        print(__doc__)
        return 2

    text = rb(CS)
    print("=" * 78)
    print("B4 修正版删除  2026-10-06  模式=%s" % mode)
    print("  源 = %d bytes / CRLF %d" % (len(text), text.count(b"\r\n")))

    rng = find_ctor(text)
    if not rng:
        print("[ABORT] 未定位到 ChatService 构造器")
        return 2
    ps, pe, ls, le = rng
    print("  形参区 = [%d, %d) / 初始化列表 = [%d, %d)" % (ps, pe, ls, le))

    params = text[ps:pe]
    inits = text[ls:le]

    # ---- 逐字段定位三处：声明 / 形参 / 初始化列表 ----
    plan = []
    for priv, pub in FIELDS:
        # 声明：`  final Type _name;`（前面可能有 /// 注释块，注释不动）
        decl_pat = re.compile(
            rb"^[ \t]*(?:late[ \t]+)?final[ \t]+[\w<>,?\s]+?[ \t]+"
            + re.escape(priv.encode()) + rb"[ \t]*;[ \t]*\r?\n", re.M)
        decl = decl_pat.findall(text)
        # 形参：`    required Type pub,` 或 `    Type pub,`
        param_pat = re.compile(
            rb"^[ \t]*(?:required[ \t]+)?[\w<>,?]+[ \t]+" + re.escape(pub.encode())
            + rb"[ \t]*(?:=[^,]*)?,[ \t]*\r?\n", re.M)
        param = param_pat.findall(params)
        # 初始化列表项：`_name = expr,`（可跨行到下一个 `_x =` 之前）
        init_pat = re.compile(
            rb"_?" + re.escape(priv.encode()) + rb"[ \t]*=[ \t]*", re.M)
        init_hits = []
        for mm in init_pat.finditer(inits):
            # 从 `=` 后到下一个顶层 `,` 或结尾
            a = mm.end()
            depth = 0
            b = a
            while b < len(inits):
                c = inits[b:b + 1]
                if c in (b"(", b"{", b"["):
                    depth += 1
                elif c in (b")", b"}", b"]"):
                    depth -= 1
                elif c == b"," and depth == 0:
                    break
                b += 1
            frag = inits[mm.start():b]
            init_hits.append(frag)
        plan.append((priv, pub, len(decl), len(param), len(init_hits),
                     decl, param, init_hits))

    print()
    print("  %-24s %5s %5s %5s" % ("字段", "声明", "形参", "初始化"))
    bad = []
    no_param = []
    for priv, pub, nd, np_, ni, _d, _p, _i in plan:
        print("  %-24s %5d %5d %5d" % (priv, nd, np_, ni))
        if nd != 1 or ni != 1 or np_ not in (0, 1):
            bad.append((priv, nd, np_, ni))
        if np_ == 0:
            no_param.append(priv)

    if no_param:
        print()
        print("  ⓘ 无构造形参（自建依赖，只在初始化列表创建）= %d: %s"
              % (len(no_param), ", ".join(no_param)))
        print("    ⇒ 这些字段只删「声明 + 初始化列表项」两处，形参区不动。")

    if bad:
        print()
        print("[ABORT] 以下字段三处定位数异常，拒绝盲改：")
        for priv, nd, np_, ni in bad:
            print("    %-24s 声明=%d 形参=%d 初始化=%d" % (priv, nd, np_, ni))
        print("       ⇒ 首版就是这样把编译改坏的（§4-185）")
        return 2

    print()
    print("  ★ 三处定位全部 1:1，可安全手术")

    if mode == "check":
        print("[CHECK] 未写入。")
        return 0

    # ---- 手术：先删声明（倒序，避免偏移）----
    out = text
    for priv, pub, nd, np_, ni, decl, param, inits_frag in plan:
        pat = re.compile(
            rb"^[ \t]*(?:late[ \t]+)?final[ \t]+[\w<>,?\s]+?[ \t]+"
            + re.escape(priv.encode()) + rb"[ \t]*;[ \t]*\r?\n", re.M)
        out = pat.sub(b"", out, count=1)

    # 再删形参（重新定位）
    rng2 = find_ctor(out)
    ps2, pe2, ls2, le2 = rng2
    pblock = out[ps2:pe2]
    for priv, pub, *_ in plan:
        pat = re.compile(
            rb"^[ \t]*(?:required[ \t]+)?[\w<>,?]+[ \t]+" + re.escape(pub.encode())
            + rb"[ \t]*(?:=[^,]*)?,[ \t]*\r?\n", re.M)
        pblock = pat.sub(b"", pblock, count=1)
    out = out[:ps2] + pblock + out[pe2:]

    # 再删初始化列表项
    rng3 = find_ctor(out)
    ps3, pe3, ls3, le3 = rng3
    iblock = out[ls3:le3]
    for priv, pub, nd, np_, ni, _d, _p, frags in plan:
        frag = frags[0]
        if frag in iblock:
            iblock = iblock.replace(frag, b"", 1)

    # ★ 后处理：删初始化项会留下**孤立逗号行**（`,` 或 `,  \r\n`），
    #   它在 Dart 里是非法语法（analyzer: `'' isn't a field` + `Expected an
    #   initializer`，28 个 error）。首版没这一步 ⇒ 编译破碎（§4-185 第二形态）。
    #   只删「整行只有一个逗号」的行；行内其他内容一律不动。
    before = iblock
    iblock = re.sub(rb"^[ \t]*,[ \t]*\r?\n", b"", iblock, flags=re.M)
    removed_commas = before.count(b"\n") - iblock.count(b"\n")
    out = out[:ls3] + iblock + out[le3:]

    # ---- 自检 ----
    assert out.count(b"\r\n") == out.count(b"\n"), "行尾被改坏"
    for priv, _pub, *_ in plan:
        assert not re.search(rb"\b" + re.escape(priv.encode()) + rb"\b", out), \
            "%s 仍残留" % priv
    # 初始化列表首项不能被删（会留下 `}) : ;`）
    assert b"}) : _sessionRepo" in out, "初始化列表首项被误删"
    # ★ 不得残留孤立逗号行（首版编译破碎的直接原因）
    rng4 = find_ctor(out)
    stray = re.findall(rb"^[ \t]*,[ \t]*\r?\n", out[rng4[2]:rng4[3]], re.M)
    assert not stray, "初始化列表残留孤立逗号行 %d 处" % len(stray)
    with io.open(CS, "wb") as f:
        f.write(out)
    print("[APPLY] chat_service.dart %d → %d bytes（-%d）；清理孤立逗号行 %d 处" %
          (len(text), len(out), len(text) - len(out), removed_commas))
    return 0


if __name__ == "__main__":
    sys.exit(main())
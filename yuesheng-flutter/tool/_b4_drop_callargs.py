#!/usr/bin/env python3
"""B4 第三步：删 33 个调用点文件里 `ChatService(...)` 的 13 个死实参。

2026-10-06。★ 本步必须用**括号块解析**而非行正则：
  首版用 `^\\s*name: value,` 全局替换 ⇒ 连带面虚高（跨类误匹配），
  且会删到别的类的构造实参 ⇒ 那边不报错，而是静默丢参数。

本版四重安全：
  1. 只在 `ChatService(` 的**括号块内**操作
  2. 顶层实参按**深度 0 的逗号**切分（嵌套调用里的逗号不切）
  3. depth 解析**跳过 `//` 行注释**（块内有 19 条注释，其中 2 条含成对括号；
     若不跳过则靠「恰好成对」侥幸不错位 —— 那是运气不是正确性）
  4. 删完**断言块内零残留目标实参 + 行数/EOL 不变 + 剩余具名实参数不变**

★ 数字更正（历史留痕）：本文档首版写「真值 33 文件 / 1098 处」是**错的**，
  1098 来自首版的行正则（跨类误匹配）。括号块解析的真值是 **33 文件 / 186 实参**。
  行正则版还会删掉 `DiagnosisCapabilityImpl(diagnosis: ...)` 等**别的类**的实参
  ⇒ 那边不报错，而是让别的类静默丢参数。

用法: python tool/_b4_drop_callargs.py [--check|--apply]
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

DROP = {"studentModelRepo", "chapterRepo", "manuscriptRepo",
        "teacherSuggestionRepo", "trainingResultRepo", "genUi",
        "material", "diagnosis", "characterFactRepo", "eventFactRepo",
        "subplotFactRepo", "outlineRepo", "diagnosisCommitter"}
# 注意：diagnosisService 不在实参里（它是自建依赖，见 _b4_drop_fields2.py）

SKIP_DIRS = (".git", "build", ".dart_tool", "outputs", "node_modules", ".idea")


def dart_files():
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for f in files:
            if f.endswith(".dart"):
                yield os.path.join(base, f)


def split_top(block):
    """按深度 0 的逗号切分实参块，返回 [片段...]（保留原样，不 strip 丢失格式）。

    ★ depth 解析**必须跳过 `//` 行注释**：`session_providers.dart` 的
    ChatService 块内有 19 条注释，其中两条含成对括号
    （`messageInjector(:149)` / `diagnosisFlowHandler(:181)`）。
    不跳过时它们恰好净深度为 0 所以「碰巧没错位」—— 那是运气不是正确性。

    ★★ 字符串必须**整段 append**，不能只 append 开引号那一个字符。
      初版写成 `i += 1; while ...: i += 2 if  转义 else 1` 之后 fall through
      到 `cur.append(c)` —— 只 append 了开引号，**字符串内容与闭引号全部丢失**。
      实测后果：`llmClient: FakeLlmClient('诊断完成。本章结构清晰。')` 被改写成
      `llmClient: FakeLlmClient(')` ⇒ 3 处字符串被截断 + 9 个连锁语法 error。
      这是「静默丢内容」级破坏，比报错严重得多。
    """
    segs, cur, depth, i, n = [], [], 0, 0, len(block)
    while i < n:
        c = block[i]
        # --- 行注释：整段 append ---
        if c == "/" and i + 1 < n and block[i + 1] == "/":
            eol = block.find("\n", i)
            if eol < 0:
                cur.append(block[i:])
                i = n
                continue
            cur.append(block[i:eol])
            i = eol
            continue
        # --- 字符串：整段 append（含开闭引号与转义）---
        if c in "\"'":
            q = c
            j = i + 1
            while j < n and block[j] != q:
                j += 2 if block[j] == "\\" else 1
            if j >= n:            # 未闭合：整段到末尾，绝不丢字符
                cur.append(block[i:])
                i = n
                continue
            cur.append(block[i:j + 1])   # ← 含闭引号
            i = j + 1
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "," and depth == 0:
            segs.append("".join(cur))
            cur = []
        else:
            cur.append(c)
        i += 1
    if cur:
        segs.append("".join(cur))
    return segs


def find_close(text, i):
    """从 `(` 之后的位置 i 起找配对的 `)`，返回其下标（跳过 // 注释与字符串）。"""
    depth, j, n = 1, i, len(text)
    while j < n and depth > 0:
        c = text[j]
        if c == "/" and j + 1 < n and text[j + 1] == "/":
            eol = text.find("\n", j)
            j = n if eol < 0 else eol
            continue
        if c in "\"'":
            q = c
            k = j + 1
            while k < n and text[k] != q:
                k += 2 if text[k] == "\\" else 1
            if k >= n:
                raise SystemExit("ABORT: 字符串未闭合，块边界不可信")
            j = k
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        j += 1
    return j - 1


def seg_arg_name(seg):
    """取片段的具名实参名；片段以 // 注释开头时先剥注释。

    ★ 这是本脚本最隐蔽的一个坑（2026-10-06 实测踩到）：
      `split_top` 按深度 0 逗号切分，注释被 append 进**当前**片段，于是
      「上面挂着注释的实参」片段形如
        \r\n  // ADR-C74 K-5：诊断提交编排器收紧为 required\r\n  diagnosisCommitter: ...
      若直接 `re.match(r"\\s*(\\w+)\\s*:", seg)`，因 `\\s*` 跨不过 `//` 注释
      ⇒ 匹配失败 ⇒ **该实参被当成无名的保留下来**（漏删，且不报错）。
      实测后果：live_full_loop_test.dart 的 diagnosisCommitter 残留。
    """
    # 逐行剥掉开头的 // 注释行（保留换行结构，避免拼坏缩进）
    body = re.sub(r"(?:\A|\n)[ \t]*//[^\n]*", "", seg)
    m = re.match(r"\s*([A-Za-z_]\w*)\s*:", body)
    return m.group(1) if m else None


def named_args(block):
    """块内所有**顶层**具名实参名（深度 0）。

    ★ 必须复用 `split_top`，不能另写 `(?m)^\\s*name:` 行正则。
      实测口径差（36 个 ChatService 块，2026-10-06）：
        行正则 = 2274 个「具名实参」，括号块深度 0 切分 = **438** 个，虚高 **1836**。
      36 块里 **33 块**不一致。虚高来自**嵌套构造**：
      `ChatService(diagnosisCommitter: DiagnosisCommitter(chapterRepo: ..., ...))`
      里的内层实参被当成顶层。更危险的是 `session_providers.dart`：
      行正则会把 `messageInjector:` / `diagnosisFlowHandler:` / `referenceRepo:`
      误认成 ChatService 的顶层实参 —— 那正是首版会**静默删掉别的类实参**的形态。
    """
    out = []
    for s in split_top(block):
        nm = seg_arg_name(s)
        if nm:
            out.append(nm)
    return out


def clean_block(block, stats):
    """从实参块里删掉 DROP 中的具参，返回 (新块, 删除数)。

    ★ 只**删目标片段**、其余逐字保留 —— 不重排、不重排缩进、不规范化空白。
      首版想「统一用 \\n + 8 空格重排」看似简单，实则会把整个构造块的排版
      全改一遍 ⇒ diff 噪音掩盖真正的改动，且可能破坏带注释的实参。
      正确做法：原 block 形如 `seg0 , seg1 , ... `（逗号被 split_top 吃掉），
      删掉目标 seg 后用 `,` 重新连接，并保证**末段仍带尾逗号**
      （原块在 `)` 前必以 `,` 结尾）。

    ★ 副作用（已知且接受）：`split_top` 里 `//` 注释被 append 进**当前片段**，
      所以「紧跟在上一个实参后面、描述下一个实参」的尾注释会随下一段一起被删。
      实测形态：`sessionRepo: S(db),   // 尾注释` + `chapterRepo: C(db),`
      ⇒ 删 chapterRepo 时尾注释一并删除。这些注释是历史决策记录，
      故统计进 stats["dropped_comments"] 显式上报，不静默。
    """
    segs = split_top(block)
    keep, n = [], 0
    dropped = []
    kept_names = []
    for s in segs:
        nm = seg_arg_name(s)
        if nm and nm in DROP:
            n += 1
            dropped.append(nm)
            stats["dropped_lines"] += s.count("\n")
            stats["dropped_comments"] += len(re.findall(r"//[^\n]*", s))
            continue
        keep.append(s)
        if nm:
            kept_names.append(nm)
    if not n:
        return block, 0, [], kept_names
    # ★ 内容守恒：split_top + 重新拼接必须与原文**逐字相等**。
    #   这条断言专门拦「解析丢字符」类静默破坏。初版 split_top 的引号分支
    #   只 append 开引号、丢掉字符串内容与闭引号，3 处中文测试语料被截断，
    #   而当时的 analyze 只报「连锁语法 error」，看不出根因是解析器丢字。
    assert ",".join(segs) + "," == block or ",".join(segs) == block, \
        "split_top 不可逆：拼接结果与原文不等 ⇒ 解析器吞了字符"
    if not keep:
        return "", n, dropped, kept_names
    new = ",".join(keep)
    # ★ 末段收尾：必须 **rstrip 后**判是否已有尾逗号。
    #   初版写 `if not new.endswith(",")` ⇒ 末片段形如 ",\r\n  "（本身带逗号
    #   但后面还有空白）时判为「无逗号」⇒ 补一个 ⇒ 产出孤立逗号行 `  ,`
    #   ⇒ Dart 报 missing_identifier。实测 36 个 ChatService 块**全部**中招。
    #   这与上一批删字段时「删初始化列表项留下孤立逗号行」是同构的坑。
    if not new.rstrip().endswith(","):
        new += ","
    # ★ 引号配平：删后的引号数必须等于「原文引号数 - 被删片段引号数」，
    #   且单双引号各自配平。字符串被截断时单侧计数会失衡 ⇒ 立即报。
    for q in ("'", '"'):
        assert new.count(q) == block.count(q) - sum(
            s.count(q) for s in segs if (seg_arg_name(s) in DROP)), \
            "引号 %s 不配平：删后 %d，期望 %d" % (
                q, new.count(q),
                block.count(q) - sum(s.count(q) for s in segs
                                    if seg_arg_name(s) in DROP))
    return new, n, dropped, kept_names


def process(path, apply_):
    with io.open(path, "rb") as f:
        raw = f.read()
    text = raw.decode("utf-8")
    total = 0
    out = text
    stats = {"dropped_lines": 0, "dropped_comments": 0}
    # 从后往前改，避免偏移
    blocks = []
    # 找构造调用点。两种形态：
    #   ① `ChatService(`  —— 直接构造
    #   ② `super(`       —— **仅在含 `extends ChatService` 的文件里**
    #      实测遗漏点：test/widgets/chat_page_test.dart 的
    #      `class _FakeChatService extends ChatService { _FakeChatService(this._db) : super(...) }`
    #      3 处 super( 传着已删的具参，dart analyze 报 5 个 undefined_named_parameter。
    #      ★ 不能对全仓 super( 动手 —— 会误伤其它类的子类构造。
    pat = (r"(?<![\w.])super\s*\("
           if re.search(r"extends\s+ChatService\b", out)
           else r"(?<![\w.])ChatService\s*\(")
    for m in re.finditer(pat, out):
        i = m.end()
        e = find_close(out, i)
        if e < i:
            raise SystemExit("ABORT %s: 括号未配平" % path)
        blocks.append((i, e))
    # 块区间不得重叠（super( 内若再出现 ChatService( 会重复处理同一处）
    for a in range(len(blocks) - 1):
        assert blocks[a][0] < blocks[a][1] <= blocks[a + 1][0], \
            "%s: 构造块区间重叠 %r %r" % (path, blocks[a], blocks[a + 1])
    for (s, e) in reversed(blocks):
        blk = out[s:e]
        before = named_args(blk)
        nb, k, dropped, kept = clean_block(blk, stats)
        if not k:
            continue
        # --- 断言 1：删除名单 == 原块顶层 DROP 实参名单（口径同源，不可能自相矛盾）---
        #   ★ 关键教训：初版写成 `named_args(nb)`（对**删后**文本重新做深度 0 切分）
        #     判「有无残留」。这是错的 —— 删掉中间片段后，原本被嵌套深度挡住的
        #     内层实参会升格到深度 0，产生**假残留**。
        #     实测：live_full_loop_test.dart 块1 删 diagnosisCommitter 后，
        #     DiagnosisFlowHandler 内部的 diagnosis:/genUi: 升格 ⇒ 误报残留。
        #     现在改为：删除/保留名单都来自 clean_block 内部的**同一次 split_top**。
        expect_before = [a for a in before if a in DROP]
        assert dropped == expect_before, \
            "%s: 删除名单 %s != 原块顶层 DROP 实参 %s" % (path, dropped, expect_before)
        # --- 断言 2：保留名单 == 原顶层名单去掉被删的（顺序也须一致）---
        assert kept == [a for a in before if a not in DROP], \
            "%s: 保留名单 %s != 期望 %s" % (
                path, kept, [a for a in before if a not in DROP])
        # --- 断言 3：非注释代码的字符数只减少（不多不少）---
        strip_c = lambda x: re.sub(r"//[^\n]*", "", x)
        assert len(strip_c(nb)) < len(strip_c(blk)), \
            "%s: 代码字符数未减少 ⇒ 疑似误删" % path
        # --- 断言 4：零孤立逗号行（Dart 会报 missing_identifier）---
        #   ★ 这是本脚本栽过的**第二次**同构坑：上一批删字段时「删初始化列表项
        #     留下孤立逗号行」，本批「补尾逗号补出孤立逗号行」，36 个块全中。
        #   判据用行级 strip().startswith(',')，不用正则 ——
        #   前两版正则（整行仅逗号 / 字符类转义）都漏判，是探针自身的坑。
        bad_comma = [l for l in nb.split("\n") if l.strip().startswith(",")]
        assert not bad_comma, \
            "%s: 产出孤立逗号行 %r" % (path, bad_comma[:3])
        out = out[:s] + nb + out[e:]
        total += k
    if total == 0:
        return 0, raw, None, stats
    # --- 断言 5（有牙齿）：文件行数减少量 == 被删片段行数总和 ---
    #   ★ 初版写「行数不变」被多行实参打脸：一个 ChatService 块实测 72 行、
    #     内含 DiagnosisCommitter/MessageInjector 嵌套构造。改为精确等式。
    #   ★ 也不能写「减少行数 == 删除实参个数」：实参可能跨多行。
    dl = text.count("\n") - out.count("\n")
    assert dl == stats["dropped_lines"], \
        "%s: 行数减少 %d != 被删片段行数和 %d" % (path, dl, stats["dropped_lines"])
    # --- 断言 6：EOL 风格不变（CRLF 仓纪律）---
    crlf_in, crlf_out = text.count("\r\n"), out.count("\r\n")
    assert (crlf_in > 0) == (crlf_out > 0), "%s: EOL 风格被改" % path
    if not apply_:
        return total, raw, out, stats
    # 写回。CRLF 保持：read 用 "rb" 不做通用换行翻译，text 里 \r\n 原样保留
    data = out.encode("utf-8")
    with io.open(path, "wb") as f:
        f.write(data)
    return total, raw, out, stats


def main():
    apply_ = "--apply" in sys.argv
    if not apply_ and "--check" not in sys.argv:
        print(__doc__)
        return 2

    print("=" * 78)
    print("B4-3 调用点实参清理  2026-10-06  模式=%s" % ("apply" if apply_ else "check"))
    print("=" * 78)

    targets = [p for p in dart_files()
               if os.path.normpath(p) != os.path.normpath(
                   os.path.join(ROOT, "lib", "services", "chat_service.dart"))]
    tot_files, tot_args = 0, 0
    agg = {"dropped_lines": 0, "dropped_comments": 0}
    for p in targets:
        n, raw, out, st = process(p, apply_)
        if n:
            tot_files += 1
            tot_args += n
            agg["dropped_lines"] += st["dropped_lines"]
            agg["dropped_comments"] += st["dropped_comments"]
            print("  %-56s %3d 处" % (os.path.relpath(p, ROOT), n))
    print("-" * 78)
    print("  文件 = %d / 实参 = %d / 删行 = %d / 随片段删除的注释 = %d"
          % (tot_files, tot_args, agg["dropped_lines"], agg["dropped_comments"]))

    if apply_:
        print("[APPLY] 已写回。**必须立刻跑 dart analyze + flutter test 验证**")
    return 0


if __name__ == "__main__":
    sys.exit(main())
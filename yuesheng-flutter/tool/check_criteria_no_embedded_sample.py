#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""判据体不得内嵌样本池逐字原文（循环证明面机判据 · 棘轮形态）。

本判据的实质
------------
判据文本会拼进给模型的 prompt（L3 检索面 / chunk 判定面两条链）。判据体内
不得出现与样本池正文**逐字重合的长串**：若某条判据锚点内嵌了样本池被判段的
逐字原文，并随附判定与理由，则该判据对这段样本自答；以它为样本的读数构成
循环证明，门禁读数失真。本脚本把这条纪律做成可机器复核的棘轮门禁。

为什么不用字面版「不得出现『判定：P002』」
----------------------------------------
舰长原话的机判据是「判据源文件里不得出现『判定：P002』字样」，但该串在
P002 段仍有 2 处（背景说明型、成段多事实型），且这两处是**合规锚点**：
判定行本身不泄漏样本原文，只标注判定结果。字面版机判据会把合规锚点一并判红，
门禁永远红 = 没有门禁。因此换成实质版：扫样本池逐字长串是否进判据体，而不是
扫判定标签字面。

已知 2 条为何保留
----------------
- 库内唯一 P002 L2 **双要素俱全**的正面示例（要素 a：成段多事实；要素 b：
  论文式结构）。归档会让 P002 失去唯一的两要素齐全正例，教学代价大于收益。
- 池内整句在锚点里已用省略号压缩为片段引用，完整原文并未逐字搬进判据体，
  自答暴露弱，裁定保留。
- 这两条只进白名单，不代表允许新增同类内嵌；棘轮只许减、不许增。

扫描口径（与旧版一致，未改）
----------------------------
1. 样本面：`D:/ai-teacher/.ai/research/cross-validation/` 下
   `samples_pool*.md`、`11a-盲测批-X01–X16.md`、`11b-盲测批-X17–X32.md`、
   `14-盲测批-X25–X32.md` 的全部 markdown 引用行（`>` 开头）。
2. 剥掉引用符 `>` 与成对引号（ASCII `""`、中文 `“”` `‘’`），按句读切句，
   取长度 ≥ 20 字的句子。
3. 与 `lib/services/*.dart` 全文做**逐字包含**检查。

模式
----
- 默认（棘轮）：命中集合**等于** KNOWN_HITS ⇒ rc=0，无新增；出现白名单之外
  的任何命中 ⇒ 列出新增项，rc=1。已知项消失（减少）不报错，允许。
- `--strict`：忽略 KNOWN_HITS，任何命中即 rc=1（「零内嵌」终局验收模式）。
- `--list`：只打印全部命中摘要，rc 恒 0，供人工查看。

纪律
----
- 只用标准库，不联网、不依赖第三方包。
- 路径一律 `D:/...` 正斜杠。
- 白名单签名只用 `(样本文件 basename, 判据文件 basename, 命中句前 30 字)`，
  不记行号——行号会漂，签名须跨改动保持稳定。
"""

import glob
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB_SERVICES = os.path.join(ROOT, 'lib', 'services')
# 样本面根目录：库可迁（本地 D:\ 与云主机 /home/user 两套路径都实跑过），
# 因此不再写死盘符 —— 先按「仓库同级 .ai」找，找不到再退回旧写死路径，
# 两者都不在则 fail-closed（rc=2），绝不静默当成「零命中」。
_SAMPLE_DIR_CANDIDATES = [
    os.path.normpath(os.path.join(ROOT, '..', '.ai', 'research', 'cross-validation')),
    'D:/ai-teacher/.ai/research/cross-validation',
]
SAMPLE_DIR = next((d for d in _SAMPLE_DIR_CANDIDATES if os.path.isdir(d)),
                  _SAMPLE_DIR_CANDIDATES[0])

SAMPLE_GLOBS = [
    'samples_pool*.md',
    '11a-盲测批-X01–X16.md',
    '11b-盲测批-X17–X32.md',
    '14-盲测批-X25–X32.md',
]

MIN_SENTENCE_LEN = 20
QUOTE_PAIRS = (('"', '"'), ('“', '”'), ('‘', '’'))
SENTENCE_SPLIT = re.compile(r'[。！？；!?;]')
QUOTE_RE = re.compile(r'["“]([^"”]*)["”]')

# 已知保留命中白名单：(样本文件 basename, 判据文件 basename, 命中句前 30 字)
# 两条均为 P002 L2 双要素正例（X22|t03|r1），锚点内原文已用省略号压缩。
KNOWN_HITS = [
    ('samples_pool_b.md', 'syndrome_kb_content_manual_1.dart',
     '前两季是养成男偶像，这一季节目组选择养成女偶像'),
    ('11b-盲测批-X17–X32.md', 'syndrome_kb_content_manual_1.dart',
     '前两季是养成男偶像，这一季节目组选择养成女偶像'),
]

SIGNATURE_LEN = 30


def _strip_pair_quotes(text):
    """剥掉成对引号：先取引号内片段，再补未被引号包裹的裸文本。"""
    segments = [m.group(1) for m in QUOTE_RE.finditer(text)]
    bare = QUOTE_RE.sub(' ', text)
    if bare.strip():
        segments.append(bare)
    out = []
    for seg in segments:
        for lq, rq in QUOTE_PAIRS:
            seg = seg.strip()
            if seg.startswith(lq) and seg.endswith(rq) and len(seg) >= 2:
                seg = seg[1:-1]
        out.append(seg)
    return out


def _sentences(text):
    """句读切句后，剥空白与残留引号，过滤长度不足的句子。"""
    for seg in _strip_pair_quotes(text):
        for piece in SENTENCE_SPLIT.split(seg):
            s = piece.strip().strip('“”‘’"\'　 ')
            if len(s) >= MIN_SENTENCE_LEN:
                yield s


def _sample_files():
    files = []
    for pattern in SAMPLE_GLOBS:
        files.extend(glob.glob(os.path.join(SAMPLE_DIR, pattern)))
    return sorted(set(files))


def _dart_texts():
    texts = {}
    for path in glob.glob(os.path.join(LIB_SERVICES, '*.dart')):
        with io.open(path, encoding='utf-8') as f:
            texts[os.path.basename(path)] = f.read()
    return texts


def _signature(sample_base, dart_name, sentence):
    """稳定签名：basename + 命中句前 30 字，不含行号。"""
    return (sample_base, dart_name, sentence[:SIGNATURE_LEN])


def _scan(dart_texts, sample_files):
    """跑逐字包含扫描，返回命中列表（样本 basename, 行号, dart basename, 句）。"""
    hits = []
    for sample_path in sample_files:
        with io.open(sample_path, encoding='utf-8') as f:
            for lineno, line in enumerate(f, start=1):
                stripped = line.lstrip()
                if not stripped.startswith('>'):
                    continue
                ref = stripped.lstrip('>').strip()
                if not ref:
                    continue
                for sentence in _sentences(ref):
                    for dart_name, dart_text in dart_texts.items():
                        if sentence in dart_text:
                            hits.append((os.path.basename(sample_path), lineno,
                                         dart_name, sentence))
                            break
    return hits


def _print_hit(sample, lineno, dart_name, sentence):
    print('  %s:%d → %s' % (sample, lineno, dart_name))
    print('    句子：%s' % sentence[:60])


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    strict = '--strict' in args
    list_only = '--list' in args

    dart_texts = _dart_texts()
    if not dart_texts:
        print('[criteria-guard] lib/services/*.dart 未读到任何文件 ⇒ fail-closed')
        return 2

    sample_files = _sample_files()
    if not sample_files:
        print('[criteria-guard] 样本面未匹配到任何 markdown ⇒ fail-closed')
        return 2

    hits = _scan(dart_texts, sample_files)
    known_sig = {(s, d, p[:SIGNATURE_LEN]) for s, d, p in KNOWN_HITS}

    if list_only:
        # 人工查看模式：只列摘要，rc 恒 0。
        if hits:
            print('[criteria-guard] 全部命中 %d 条（样本池逐字句 → 判据文件）：' % len(hits))
            for sample, lineno, dart_name, sentence in hits:
                _print_hit(sample, lineno, dart_name, sentence)
        else:
            print('[criteria-guard] 零命中：扫描 %d 个样本文件 / %d 个 dart 文件'
                  % (len(sample_files), len(dart_texts)))
        return 0

    if strict:
        # 零容忍终局模式：忽略白名单，任何命中即 fail。
        if hits:
            print('[criteria-guard][strict] 命中 %d 条（白名单已忽略）：' % len(hits))
            for sample, lineno, dart_name, sentence in hits:
                _print_hit(sample, lineno, dart_name, sentence)
            return 1
        print('[criteria-guard][strict] 零命中：判据体未内嵌样本池逐字句（扫描 %d 个样本文件 / %d 个 dart 文件）'
              % (len(sample_files), len(dart_texts)))
        return 0

    # 默认棘轮模式：白名单内命中允许，白名单外新增即 fail（只许减不许增）。
    new_hits = [h for h in hits if _signature(h[0], h[2], h[3]) not in known_sig]
    kept = len(hits) - len(new_hits)

    if new_hits:
        print('[criteria-guard] 新增 %d 条白名单外命中（棘轮只许减不许增）：' % len(new_hits))
        for sample, lineno, dart_name, sentence in new_hits:
            _print_hit(sample, lineno, dart_name, sentence)
        return 1

    print('[OK] 已知 %d 条（已裁定保留），无新增（扫描 %d 个样本文件 / %d 个 dart 文件）'
          % (kept, len(sample_files), len(dart_texts)))
    return 0


if __name__ == '__main__':
    sys.exit(main())

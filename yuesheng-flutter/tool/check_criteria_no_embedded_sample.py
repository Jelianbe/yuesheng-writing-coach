#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""判据体不得内嵌样本池逐字原文（循环证明面机判据）。

背景
----
判据文本会拼进给模型的 prompt（L3 检索面 / chunk 判定面两条链）。若某条判据
锚点内嵌了样本池被判段的**逐字原文**，并随附判定与理由，则该判据对这段样本
自答；以它为样本的读数构成循环证明。本脚本把这条纪律做成可机器复核的门禁。

扫描口径
--------
1. 样本面：`D:/ai-teacher/.ai/research/cross-validation/` 下
   `samples_pool*.md`、`11a-盲测批-X01–X16.md`、`11b-盲测批-X17–X32.md`、
   `14-盲测批-X25–X32.md` 的全部 markdown 引用行（`>` 开头）。
2. 剥掉引用符 `>` 与成对引号（ASCII `""`、中文 `“”` `‘’`），按句读切句，
   取长度 ≥ 20 字的句子。
3. 与 `lib/services/*.dart` 全文做**逐字包含**检查；命中即列出
   `样本文件:行 → 命中判据文件`，退出码非 0。

纪律
----
- 只用标准库，不联网、不依赖第三方包。
- 路径一律 `D:/...` 正斜杠。
- 命中若属「保留的 GT 验证锚点」，须在批次报告里逐条写明保留理由，不得静默。
"""

import glob
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB_SERVICES = os.path.join(ROOT, 'lib', 'services')
SAMPLE_DIR = 'D:/ai-teacher/.ai/research/cross-validation'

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


def main():
    dart_texts = _dart_texts()
    if not dart_texts:
        print('[criteria-guard] lib/services/*.dart 未读到任何文件 ⇒ fail-closed')
        return 2

    hits = []
    sample_files = _sample_files()
    if not sample_files:
        print('[criteria-guard] 样本面未匹配到任何 markdown ⇒ fail-closed')
        return 2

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

    if hits:
        print('[criteria-guard] 命中 %d 条（样本池逐字句 → 判据文件）：' % len(hits))
        for sample, lineno, dart_name, sentence in hits:
            print('  %s:%d → %s' % (sample, lineno, dart_name))
            print('    句子：%s' % sentence[:60])
        return 1

    print('[criteria-guard] 零命中：判据体未内嵌样本池逐字句（扫描 %d 个样本文件 / %d 个 dart 文件）'
          % (len(sample_files), len(dart_texts)))
    return 0


if __name__ == '__main__':
    sys.exit(main())

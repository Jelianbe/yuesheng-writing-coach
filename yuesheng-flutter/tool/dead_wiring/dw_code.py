# -*- coding: utf-8 -*-
"""dw_code.py — 源码装载与注释剥离（dw_scan 的公共底座）。纯标准库。"""
import io
import os
import re

def strip_comments(src):
    # 先整段保留原文，再只把注释区间抹成空格；字符串内容原样保留。
    out = list(src)
    n = len(src)
    i = 0
    while i < n:
        c = src[i]
        nxt = src[i + 1] if i + 1 < n else ''
        if c == '/' and nxt == '/':  # 行注释
            while i < n and src[i] != '\n':
                out[i] = ' '
                i += 1
            continue
        if c == '/' and nxt == '*':  # 块注释（可嵌套）
            depth = 1
            i += 2
            while i < n and depth > 0:
                if src[i] == '/' and i + 1 < n and src[i + 1] == '*':
                    depth += 1
                    i += 2
                elif src[i] == '*' and i + 1 < n and src[i + 1] == '/':
                    depth -= 1
                    i += 2
                else:
                    out[i] = ' '
                    i += 1
            continue
        triple = None  # 三引号字符串（保留，仅跳过边界）
        for q in ("'''", '"""'):
            if src.startswith(q, i):
                triple = q
                break
        if triple:
            i += 3
            while i < n and not src.startswith(triple, i):
                i += 2 if src[i] == '\\' else 1
            i += 3
            continue
        if c in ('"', "'") or (c == 'r' and nxt in ('"', "'")):  # raw 串
            if c == 'r':
                i += 1
            i += 1
            while i < n and src[i] != c:
                i += 2 if src[i] == '\\' else 1
            i += 1
            continue
        i += 1
    return ''.join(out)


# ─────────────────────────────────────────────────────────────────────
# 二、文件装载
# ─────────────────────────────────────────────────────────────────────
def iter_dart_files(root):
    """产出快照内全部 .dart 文件路径（跳过 build/.dart_tool/.git）。"""
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in ('.git', 'build', '.dart_tool')]
        for fn in files:
            if fn.endswith('.dart'):
                yield os.path.join(dirpath, fn)


def load_files(root):
    """读入全部 dart 文件，返回 [{path, rel, src, code, lines}]。

    rel 用正斜杠、相对 root，落盘与报告里统一口径。
    """
    out = []
    for path in iter_dart_files(root):
        try:
            with io.open(path, encoding='utf-8', errors='replace') as f:
                src = f.read()
        except OSError:
            continue
        rel = os.path.relpath(path, root).replace('\\', '/')
        out.append({'path': path, 'rel': rel, 'src': src,
                    'code': strip_comments(src), 'lines': src.split('\n')})
    return out


# 常量键表：`const String kXxxKey = 'literal'` / `static const String _xKey = '...'`
# 为什么先收全局常量：KV 读写侧常传常量名（setValue(_coachXKey, ...)），
# 不解析常量就只能看到符号名、对不上字面量键。解析不到的常量保留原名、降置信度。

CONST_RE = re.compile(r'(?:static\s+)?const\s+String\s+(\w+)\s*=\s*\'([^\']*)\'')


def collect_constants(files):
    table = {}
    for f in files:
        for m in CONST_RE.finditer(f['code']):
            table[m.group(1)] = m.group(2)
    return table




def _line_no(text, idx):
    """下标 → 1-based 行号（按起点之前的换行数）。"""
    return text.count("\n", 0, idx) + 1

#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""注入匹配面回归护栏（独立脚本腿）。

背景
----
`_fwd_llm.py` 的响应侧失败注入靠字符串匹配四类 skill 头来识别「编辑观察」请求；
提示词一旦被改字，匹配就会失配（该打不打）或误伤（不该打也打）。本脚本把
匹配头钉在仓内唯一真源 `tool/inject_match_headers.json` 上，做两件事：

1. **源面核对**：JSON 里每条 literal 仍存在于它登记的 prompt 源文件
   （`source_file`），且在 `lib/` 全树至少命中一次；负向三类（diagnosis /
   review / teaching_decision）头也必须仍在源里，防止「头被删了反而报绿」。
2. **代理面核对**：版本化代理 `scripts/tools/_fwd_llm.py` 的匹配逻辑仍覆盖
   observation 两类头——要么从 JSON 读，要么回落默认值里仍带这两个字面量；
   同时负向三类字面量不得被写进 observation 的匹配头清单，防止误伤面扩大。

退出码
------
0 = 全部通过；1 = 有漂移（逐条打印期望 vs 实际）；2 = 环境不可判定（真源 /
代理文件缺失，fail-closed，不能判绿）。

用法
----
    python scripts/check_inject_match.py            # 仓根下直接跑
    python scripts/check_inject_match.py --quiet    # 不打印逐条明细
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
JSON_PATH = ROOT / 'tool' / 'inject_match_headers.json'
FWD_SCRIPT = ROOT / 'scripts' / 'tools' / '_fwd_llm.py'
LIB_DIR = ROOT / 'lib'

VALID_ROLES = {'observation', 'diagnosis', 'review', 'teaching_decision'}
VALID_KINDS = {'system_prefix', 'user_prefix'}


def _read_text(p: Path) -> str:
    return p.read_text(encoding='utf-8', errors='replace')


def scan() -> dict:
    """返回 {ok: bool, errors: list[str], details: list[str]}。"""
    errors: list[str] = []
    details: list[str] = []

    # ── 环境不可判定：真源 / 代理缺失 ──
    if not JSON_PATH.exists():
        errors.append('真源缺失：%s 不存在（fail-closed，不能判绿）' % JSON_PATH)
        return {'ok': False, 'errors': errors, 'details': details, 'undecidable': True}
    if not FWD_SCRIPT.exists():
        errors.append('版本化代理缺失：%s 不存在' % FWD_SCRIPT)
        return {'ok': False, 'errors': errors, 'details': details, 'undecidable': True}

    try:
        data = json.loads(_read_text(JSON_PATH))
    except Exception as e:  # noqa: BLE001 - 解析失败即不可判定
        errors.append('真源 JSON 解析失败：%s' % e)
        return {'ok': False, 'errors': errors, 'details': details, 'undecidable': True}

    headers = data.get('headers')
    if not isinstance(headers, list) or not headers:
        errors.append('真源 JSON 缺少非空 headers 清单')
        return {'ok': False, 'errors': errors, 'details': details, 'undecidable': True}

    # 预读 lib/ 全树 dart 源码
    lib_files = sorted(LIB_DIR.rglob('*.dart')) if LIB_DIR.exists() else []
    lib_texts: dict[str, str] = {}
    for f in lib_files:
        lib_texts[f.relative_to(ROOT).as_posix()] = _read_text(f)
    if not lib_files:
        errors.append('lib/ 下扫描到 0 个 .dart 文件，分母为空（fail-closed）')
        return {'ok': False, 'errors': errors, 'details': details, 'undecidable': True}

    seen_pairs: set[tuple[str, str]] = set()

    for idx, h in enumerate(headers):
        tag = '[#%d]' % idx
        role = h.get('role')
        kind = h.get('kind')
        literal = h.get('literal')
        src_file = h.get('source_file')
        expect_match = h.get('expect_match')

        # ── schema 核对 ──
        if role not in VALID_ROLES:
            errors.append('%s role 非法：期望 %s，实际 %r' % (tag, sorted(VALID_ROLES), role))
            continue
        if kind not in VALID_KINDS:
            errors.append('%s role=%s kind 非法：期望 %s，实际 %r'
                          % (tag, role, sorted(VALID_KINDS), kind))
            continue
        if not isinstance(literal, str) or not literal:
            errors.append('%s role=%s literal 为空' % (tag, role))
            continue
        if not isinstance(src_file, str) or not src_file:
            errors.append('%s role=%s literal=%r 缺 source_file 登记' % (tag, role, literal))
            continue
        pair = (role, literal)
        if pair in seen_pairs:
            errors.append('%s 重复条目：role=%s literal=%r' % (tag, role, literal))
            continue
        seen_pairs.add(pair)

        # ── 源面核对：登记的源文件里必须仍有该字面量 ──
        target = ROOT / src_file
        if not target.exists():
            errors.append('%s role=%s 期望源文件不存在：%s（literal=%r）'
                          % (tag, role, src_file, literal))
            continue
        target_text = _read_text(target)
        if literal not in target_text:
            errors.append(
                '%s role=%s 字面量在登记源里缺失：\n'
                '    期望：%s 中含 %r\n'
                '    实际：0 命中' % (tag, role, src_file, literal))
            continue
        # lib 全树复核
        tree_hits = [rel for rel, text in lib_texts.items() if literal in text]
        if not tree_hits:
            errors.append('%s role=%s literal=%r 在 lib/ 全树 0 命中' % (tag, role, literal))
            continue
        details.append('OK  %s/%s  %r  ← %s' % (role, kind, literal, src_file))

        # ── 负向条目口径核对：expect_match 必须为 False ──
        if role != 'observation' and expect_match is not False:
            errors.append('%s role=%s 负向条目 expect_match 必须为 false，实际 %r'
                          % (tag, role, expect_match))

    # observation 必须恰好有 system_prefix + user_prefix 两类各一条
    obs = [h for h in headers if h.get('role') == 'observation']
    obs_kinds = sorted(h.get('kind') for h in obs)
    if obs_kinds != ['system_prefix', 'user_prefix']:
        errors.append('observation 命中头必须恰好 1 条 system_prefix + 1 条 user_prefix，'
                      '实际：%r' % obs_kinds)

    # ── 代理面核对 ──
    fwd = _read_text(FWD_SCRIPT)
    fwd_reads_json = 'inject_match_headers.json' in fwd
    obs_literals = [h['literal'] for h in headers
                    if h.get('role') == 'observation' and isinstance(h.get('literal'), str)]
    if not fwd_reads_json:
        # 不走 JSON 时，回落默认值必须仍内联两个 observation 字面量
        for lit in obs_literals:
            if lit not in fwd:
                errors.append('代理既未读 JSON，回落默认值也缺 observation 头：%r' % lit)
    else:
        details.append('OK  代理从 JSON 真源读取匹配头（inject_match_headers.json）')

    # 负向三类字面量不得出现在代理的 observation 匹配清单里（防误伤面扩大）。
    # 注释里点名不算数：先剥掉 Python 行内注释再比对。
    neg_literals = [h['literal'] for h in headers
                    if h.get('role') != 'observation' and isinstance(h.get('literal'), str)]
    fwd_code = '\n'.join(line[:line.find('#')] if '#' in line else line
                         for line in fwd.splitlines())
    for lit in neg_literals:
        if lit in fwd_code:
            errors.append('代理可执行代码中出现负向匹配头 %r；observation 命中面不得包含它' % lit)

    return {'ok': not errors, 'errors': errors, 'details': details,
            'undecidable': False}


def main(argv: list[str]) -> int:
    quiet = '--quiet' in argv
    res = scan()

    print('注入匹配面护栏 · 真源 tool/inject_match_headers.json · 代理 scripts/tools/_fwd_llm.py')
    if not quiet:
        for d in res['details']:
            print('  ' + d)

    if res['ok']:
        print('[PASS] 匹配头与 prompt 源、代理逻辑一致，无漂移。')
        return 0

    print('[FAIL] 注入匹配面存在漂移：')
    for e in res['errors']:
        print('  ✗ ' + e)
    if res.get('undecidable'):
        print('[EXIT 2] 环境不可判定（见上）。')
        return 2
    return 1


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.exit(main(sys.argv[1:]))

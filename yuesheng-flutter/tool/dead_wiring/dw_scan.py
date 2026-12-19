# -*- coding: utf-8 -*-
"""dw_scan.py — 四类扫描汇总入口（scan_root）。纯标准库。"""
from dw_code import collect_constants, load_files
from dw_db import scan_columns, scan_kv
from dw_state import scan_callbacks, scan_providers

def scan_root(root):
    files = load_files(root)
    const_map = collect_constants(files)
    entries = []
    entries += scan_kv(files, const_map)
    entries += scan_columns(files)
    entries += scan_providers(files)
    entries += scan_callbacks(files)
    # 稳定排序：类型 → 名称；行号在各自列表内升序（采集时已按行序）
    entries.sort(key=lambda e: (e['type'], e['name']))
    for e in entries:
        e['writes'].sort(key=lambda s: int(s.split(':')[-1]))
        e['reads'].sort(key=lambda s: int(s.split(':')[-1]))
    return files, entries





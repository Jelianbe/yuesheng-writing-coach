#!/usr/bin/env python3
"""
月笙 Flutter 端 — 分层依赖扫描（边界复位批 · 2026-12-18）。

与 `check_circular.py` 同一风格：纯标准库、显式退出码、失败关闭、基线落盘全量。
区别是它不看「有没有环」，只看**跨层依赖方向**是否越界。

判据（规则表见 RULES）：
  R1  data      → services   **白名单显式登记**（存量基础设施依赖，见基线 reason/expires）
  R2  services  → features   禁止（本批已把 3 条倒置下沉到 services/types）
  R3  providers → features   禁止
  R4  widgets   → features   禁止（共享卡片所有权归位 widgets）
  R5  services  → widgets    禁止（逻辑层不得反向拖 UI 组件；存量 1 条走白名单）

白名单纪律：
  · 每条登记必须带 `reason`（为什么暂时保留）与 `expires`（到期日，ISO `YYYY-MM-DD`）。
  · **到期即红**：白名单不是永久许可证；到期未清偿 = 分层判据失败（fail-closed）。
  · 缺字段 / 日期不可解析 同样判红（宁可误红，不可静默放行）。
  · 边已消失的登记只报 WARN、不判红（清偿是好事，不惩罚）。

用法:
    python3 scripts/check_layering.py                    # 默认扫描 ../lib（相对脚本位置）
    python3 scripts/check_layering.py .                  # 指定 Flutter 工程根目录
    python3 scripts/check_layering.py . --baseline tool/layering_baseline.json
    python3 scripts/check_layering.py . --json tool/layering_baseline.json

退出码:
    0 = 通过（无规则外新增、无过期白名单）
    1 = 有越界依赖 / 白名单过期 / 白名单条目非法
    2 = 环境错误（lib 缺失 / 层目录缺失 / 空扫 / 基线缺失或结构非法）——
        **失败关闭**，绝不静默放行（同 check_circular.py 的 2026-09-03 教训）
"""
from __future__ import annotations

import os
import re
import sys
from datetime import date

# ── 规则表（唯一真源；加规则只改这里）────────────────────────────
# src/dst 均为 lib/ 下的一级层目录名。
RULES = (
    {"id": "data->services", "src": "data", "dst": "services", "whitelist": True,
     "desc": "数据层不得依赖 services（存量基础设施依赖须白名单登记）"},
    {"id": "services->features", "src": "services", "dst": "features", "whitelist": False,
     "desc": "services 不得依赖 features（业务域）"},
    {"id": "providers->features", "src": "providers", "dst": "features", "whitelist": False,
     "desc": "providers 不得依赖 features（业务域）"},
    {"id": "widgets->features", "src": "widgets", "dst": "features", "whitelist": False,
     "desc": "widgets 不得依赖 features（共享组件所有权归 widgets）"},
    {"id": "services->widgets", "src": "services", "dst": "widgets", "whitelist": True,
     "desc": "services 不得依赖 widgets（逻辑层不反向拖 UI 组件）"},
)

SOURCE_DIRS = sorted({r["src"] for r in RULES})

_IMPORT_RE = re.compile(r"^(?:import|export)\s+'([^']+)'", re.M)


def _norm_dep(src_path: str, lib_dir: str, dep: str) -> str | None:
    """把 import/export 目标归一成 `lib/` 下的相对模块路径（不含 .dart）。"""
    if dep.startswith("package:writingcoach/"):
        return dep[len("package:writingcoach/"):-5] if dep.endswith(".dart") else dep[len("package:writingcoach/"):]
    if dep.startswith(("package:", "dart:")):
        return None  # 外部依赖：与分层无关
    resolved = os.path.normpath(os.path.join(os.path.dirname(src_path), dep))
    rel = os.path.relpath(resolved, lib_dir).replace(os.sep, "/")
    return rel[:-5] if rel.endswith(".dart") else rel


def collect_edges(lib_dir: str) -> list[dict[str, str]]:
    """扫描 lib 下所有 .dart，返回规则命中的边（全量，不做白名单过滤）。"""
    rules_by_src: dict[str, list[dict]] = {}
    for rule in RULES:
        rules_by_src.setdefault(rule["src"], []).append(rule)

    edges: list[dict[str, str]] = []
    seen: set[tuple[str, str, str]] = set()
    for dirpath, _, fnames in os.walk(lib_dir):
        for fname in fnames:
            if not fname.endswith(".dart"):
                continue
            path = os.path.join(dirpath, fname)
            rel = os.path.relpath(path, lib_dir).replace(os.sep, "/")[:-5]
            src_layer = rel.split("/", 1)[0]
            for rule in rules_by_src.get(src_layer, []):
                with open(path, encoding="utf-8") as fh:
                    text = fh.read()
                for dep in _IMPORT_RE.findall(text):
                    target = _norm_dep(path, lib_dir, dep)
                    if not target:
                        continue
                    if not target.startswith(rule["dst"] + "/"):
                        continue
                    key = (rule["id"], rel, target)
                    if key in seen:
                        continue
                    seen.add(key)
                    edges.append({"rule": rule["id"], "from": rel, "to": target})
    return edges


def edge_key(edge: dict[str, str]) -> str:
    return f'{edge["rule"]}|{edge["from"]} -> {edge["to"]}'


def load_baseline(path: str) -> tuple[dict[str, dict], list[str]]:
    """读白名单；返回 ({edge_key: entry}, errors)。结构非法即 errors 非空。"""
    import json

    errors: list[str] = []
    if not os.path.isfile(path):
        return {}, [f"基线文件不存在：{path}"]
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as exc:
        return {}, [f"基线不可读/非法 JSON：{exc}"]
    entries = data.get("allowed_edges")
    if not isinstance(entries, list):
        return {}, ["基线缺少 allowed_edges 数组（结构非法）"]

    allowed: dict[str, dict] = {}
    for i, entry in enumerate(entries):
        if not isinstance(entry, dict):
            errors.append(f"allowed_edges[{i}] 不是对象")
            continue
        missing = [k for k in ("from", "to", "reason", "expires") if not entry.get(k)]
        if missing:
            errors.append(f"allowed_edges[{i}] 缺字段 {missing}（白名单必须带理由与到期日）")
            continue
        rule_id = entry.get("rule")
        if not rule_id:
            # 反推规则（同 from 层 + to 层至少命中一条）
            for rule in RULES:
                if entry["from"].startswith(rule["src"] + "/") and \
                        entry["to"].startswith(rule["dst"] + "/"):
                    rule_id = rule["id"]
                    break
        if not rule_id:
            errors.append(f"allowed_edges[{i}] 无法归入任何规则：{entry.get('from')} -> {entry.get('to')}")
            continue
        key = f'{rule_id}|{entry["from"]} -> {entry["to"]}'
        allowed[key] = {**entry, "rule": rule_id}
    return allowed, errors


def parse_expires(value: str) -> date | None:
    try:
        y, m, d = (int(x) for x in str(value).split("-"))
        return date(y, m, d)
    except (TypeError, ValueError):
        return None


def _dump(path: str, edges: list[dict[str, str]]) -> None:
    """基线落盘：始终写**全量**边（不受白名单过滤影响）。

    已有文件里的 `allowed_edges`（人工登记的 reason/expires）原样保留——
    重生成基线不得顺手抹掉人工判断。`_doc` 同理。
    """
    import json

    preserved: dict = {}
    if os.path.isfile(path):
        try:
            with open(path, encoding="utf-8") as fh:
                preserved = json.load(fh)
        except (OSError, ValueError):
            preserved = {}
    out = {
        "_doc": preserved.get(
            "_doc",
            "分层判据基线（scripts/check_layering.py）。allowed_edges = 显式白名单，"
            "每条必须带 reason 与 expires（到期即红）；full_edges = 扫描全量边，"
            "供 `--json` 重生成与漂移审计，不参与判定。",
        ),
        "allowed_edges": preserved.get("allowed_edges", []),
        "full_edges": edges,
    }
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(out, fh, indent=2, ensure_ascii=False, sort_keys=False)
        fh.write("\n")


def main() -> int:
    import argparse

    ap = argparse.ArgumentParser(description="分层依赖扫描（边界复位批）")
    ap.add_argument("root", nargs="?", default="",
                    help="Flutter 工程根目录；省略则用脚本位置的父目录")
    ap.add_argument("--baseline", default="",
                    help="白名单基线 JSON；给出后按 allowed_edges 豁免存量、只卡新增，"
                         "并校验到期日。")
    ap.add_argument("--json", default="", help="结果落盘 JSON 路径（写全量边）")
    args = ap.parse_args()

    root = args.root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    lib = os.path.join(root, "lib")
    if not os.path.isdir(lib):
        print(f"ERROR: lib not found at {lib}")
        print("  → 若由脚本调用，请传工程根目录（在 Git Bash 下不要传 `/d/...` 这类"
              " POSIX 路径，Windows 原生 python 无法解析），传 \".\" 即可。")
        return 2

    missing_dirs = [d for d in SOURCE_DIRS if not os.path.isdir(os.path.join(lib, d))]
    if missing_dirs:
        print(f"ERROR: 层目录缺失 {missing_dirs}（lib={lib}）⇒ 无法判定，失败关闭")
        return 2

    dart_count = 0
    for dirpath, _, fnames in os.walk(lib):
        dart_count += sum(1 for f in fnames if f.endswith(".dart"))
    if dart_count == 0:
        print(f"ERROR: lib 下 0 个 .dart（{lib}）⇒ 空扫等于没检查，失败关闭")
        return 2

    edges = collect_edges(lib)
    if not edges:
        # 规则命中 0 条本身可以合法（全部层都干净），但只有在真的扫到文件时才算。
        # 这里刻意不判 2：下方会打印 「0 条规则命中」，由 run 的文件数作分母。
        pass

    allowed: dict[str, dict] = {}
    if args.baseline:
        if not os.path.isfile(args.baseline):
            print(f"ERROR: 白名单基线不存在：{args.baseline} ⇒ 失败关闭（不许无基线放行）")
            return 2
        allowed, errors = load_baseline(args.baseline)
        if errors:
            print("ERROR: 白名单基线结构非法 ⇒ 失败关闭")
            for e in errors:
                print("  - " + e)
            return 2

    today = date.today()
    violations: list[str] = []
    used: set[str] = set()

    for edge in edges:
        key = edge_key(edge)
        rule = next(r for r in RULES if r["id"] == edge["rule"])
        if not rule["whitelist"]:
            violations.append(f'[{edge["rule"]}] {edge["from"]} -> {edge["to"]}（规则禁止，无白名单机制）')
            continue
        entry = allowed.get(key)
        if entry is None:
            violations.append(f'[{edge["rule"]}] {edge["from"]} -> {edge["to"]}（基线外新增）')
            continue
        used.add(key)
        expires = parse_expires(entry["expires"])
        if expires is None:
            violations.append(f'[{edge["rule"]}] {edge["from"]} -> {edge["to"]}'
                              f'（白名单 expires 不可解析：{entry["expires"]!r}）')
        elif expires < today:
            violations.append(f'[{edge["rule"]}] {edge["from"]} -> {edge["to"]}'
                              f'（白名单已过期：{entry["expires"]}；到期必须清偿或重新裁定）')

    stale = sorted(set(allowed) - used)
    for key in stale:
        print(f"  [WARN] 白名单登记已无对应依赖（可删除）：{key}")

    if args.json:
        _dump(args.json, edges)
        print("  （--json 落的是全量边，非过滤后；allowed_edges 原样保留）")

    if violations:
        print(f"FAIL: {len(violations)} layering violation(s)")
        for v in violations[:40]:
            print("  - " + v)
        if len(violations) > 40:
            print(f"  …（其余 {len(violations) - 40} 条略）")
        return 1

    print(f"OK: layering OK（lib {dart_count} 个 .dart；规则 {len(RULES)} 条；"
          f"规则命中 {len(edges)} 条边，白名单 {len(allowed)} 条）")
    return 0


if __name__ == "__main__":
    sys.exit(main())

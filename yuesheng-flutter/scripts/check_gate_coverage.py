#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_gate_coverage.py — 本轮门禁实际执行集合 vs 道次清单全集 差集校验（T-20261219-02 AC-3/AC-4）。

【量什么】
  比对两份集合：
    · 清单全集 = `bash scripts/gate.sh --list-checks` 渲染的道次清单（manifest，JSON 数组，
      每项含 id / key / name / blocking / ondemand）；
    · 本轮实际执行集合 = `outputs/gate/hits.jsonl` 中指定 run（默认最后一条 run）的记录。

【判据】
  ① 清单里有、hits 里没有的 key            → [MISSING] 判红（差集非空）；
  ② hits 里有、清单里没有的 key            → [EXTRA]   判红（清单腐化 / 接线漂移）；
  ③ result == SKIP 且 ondemand != true 的 key，未在豁免表登记 → [SKIP-UNEXEMPTED] 判红
     （AC-4：不许把未登记豁免的 SKIP 洗成通过）；
     ondemand == true 的「SKIP-按需」沿用 gate.sh 既有语义：不计 degraded、不计红，
     仅在报告里点名；
  ④ 豁免表里登记、但本轮 hits 未出现的 key → [WARN] 陈旧豁免（不判红，避免豁免腐化时
     静默通过被掩盖；见卡 §AC-3）。

【退出码】
  0 = 无任何红项（缺失 / 多余 / 未豁免 SKIP 均为空）；
  1 = 存在任一红项；
  2 = 输入错误 / 文件解析失败（本脚本不吞异常：JSON 解析失败、清单缺 key 字段等
      一律显式报错退出，不允许 `except: pass` 后冒充通过）。

【用法】
  python3 scripts/check_gate_coverage.py \
      --hits outputs/gate/hits.jsonl \
      --manifest <list-checks 的 JSON 文件或 stdout 重定向产物> \
      [--exemptions scripts/gate_ci_exemptions.json] [--run <run-id>] [--json]

【边界】
  · 本脚本只做「集合差集 + SKIP 豁免」校验；FAIL/PASS 的判定仍以 gate.sh 退出码为准，
    这里不二次解读日志文本。
  · 不读 `.ai/` 台账仓；不依赖 Windows junction / PortableGit / .git/hooks。
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from typing import Any, Dict, List, Optional, Set, Tuple


class CoverageInputError(Exception):
    """输入/解析类错误：退出码 2。"""


def _load_json_file(path: str, what: str) -> Any:
    """读取 JSON 文件；缺失 / 解析失败显式抛 CoverageInputError（不空吞）。"""
    if not os.path.isfile(path):
        raise CoverageInputError(f"{what} 不存在: {path}")
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except json.JSONDecodeError as exc:
        raise CoverageInputError(f"{what} 不是合法 JSON: {path} ({exc})") from exc


def load_manifest(path: str) -> List[Dict[str, Any]]:
    """加载道次清单。兼容数组，或 {"checks": [...]} / {"gate_checks": [...]} 形态。"""
    data = _load_json_file(path, "manifest")
    if isinstance(data, dict):
        for cand in ("checks", "gate_checks", "gates"):
            if cand in data and isinstance(data[cand], list):
                data = data[cand]
                break
        else:
            raise CoverageInputError(
                "manifest JSON 为对象但未找到 checks/gate_checks/gates 数组字段"
            )
    if not isinstance(data, list):
        raise CoverageInputError("manifest 顶层必须是 JSON 数组（或含 checks 数组的对象）")

    manifest: List[Dict[str, Any]] = []
    seen: Set[str] = set()
    for idx, item in enumerate(data):
        if not isinstance(item, dict):
            raise CoverageInputError(f"manifest 第 {idx} 项不是对象: {item!r}")
        key = item.get("key")
        if not isinstance(key, str) or not key:
            raise CoverageInputError(f"manifest 第 {idx} 项缺 key 字段: {item!r}")
        if key in seen:
            raise CoverageInputError(f"manifest 内 key 重复: {key}")
        seen.add(key)
        manifest.append(item)
    return manifest


def load_exemptions(path: Optional[str]) -> Dict[str, Dict[str, Any]]:
    """加载豁免表；返回 key -> 豁免条目。空文件 / 不传 ⇒ 空表。"""
    if not path:
        return {}
    data = _load_json_file(path, "exemptions")
    if isinstance(data, dict) and "exemptions" in data:
        data = data["exemptions"]
    if not isinstance(data, list):
        raise CoverageInputError("exemptions JSON 顶层必须是数组（或含 exemptions 数组的对象）")
    table: Dict[str, Dict[str, Any]] = {}
    for idx, item in enumerate(data):
        if not isinstance(item, dict):
            raise CoverageInputError(f"exemptions 第 {idx} 项不是对象: {item!r}")
        key = item.get("key")
        if not isinstance(key, str) or not key:
            raise CoverageInputError(f"exemptions 第 {idx} 项缺 key: {item!r}")
        for field in ("reason", "revive_when", "evidence"):
            if field not in item:
                raise CoverageInputError(
                    f"豁免条目 {key} 缺字段 {field}（豁免必须带理由 / 复活条件 / 证据）"
                )
        table[key] = item
    return table


def load_hits(path: str, run_filter: Optional[str]) -> Tuple[str, List[Dict[str, Any]]]:
    """加载 hits.jsonl；默认取最后一条 run，--run 指定则过滤该 run。

    解析失败显式报错（rc=2），不静默跳过坏行。
    """
    if not os.path.isfile(path):
        raise CoverageInputError(f"hits 日志不存在: {path}")

    rows: List[Dict[str, Any]] = []
    last_run: Optional[str] = None
    with open(path, encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, start=1):
            line = raw.strip()
            if not line:
                continue
            try:
                row = json.loads(line)
            except json.JSONDecodeError as exc:
                raise CoverageInputError(
                    f"hits.jsonl 第 {lineno} 行不是合法 JSON: {exc}"
                ) from exc
            if not isinstance(row, dict):
                raise CoverageInputError(f"hits.jsonl 第 {lineno} 行不是 JSON 对象")
            rows.append(row)
            r = row.get("run")
            if isinstance(r, str) and r:
                last_run = r

    if not rows:
        raise CoverageInputError("hits.jsonl 为空，无可校验记录")

    target_run = run_filter or last_run
    if run_filter:
        matched = [r for r in rows if r.get("run") == run_filter]
        if not matched:
            raise CoverageInputError(f"hits.jsonl 中找不到 run={run_filter}")
        rows = matched
    else:
        rows = [r for r in rows if r.get("run") == target_run]

    if not rows:
        raise CoverageInputError(f"run={target_run} 下无记录")
    return target_run, rows


def evaluate(
    manifest: List[Dict[str, Any]],
    hits: List[Dict[str, Any]],
    exemptions: Dict[str, Dict[str, Any]],
) -> Dict[str, Any]:
    manifest_keys: Set[str] = {m["key"] for m in manifest}
    hit_keys: Set[str] = set()
    # key -> 首条命中记录（同一 run 内重复 key 只取首条，重复项单列 WARN）
    hit_rows: Dict[str, Dict[str, Any]] = {}
    duplicate_keys: List[str] = []

    for row in hits:
        key = row.get("key")
        if not isinstance(key, str) or not key:
            continue
        if key in hit_keys:
            duplicate_keys.append(key)
            continue
        hit_keys.add(key)
        hit_rows[key] = row

    missing = sorted(manifest_keys - hit_keys)
    extra = sorted(hit_keys - manifest_keys)

    skip_unexempted: List[Dict[str, str]] = []
    exempted_skips: List[Dict[str, str]] = []
    ondemand_skips: List[str] = []

    for key in sorted(hit_keys & manifest_keys):
        row = hit_rows[key]
        result = row.get("result")
        ondemand = bool(row.get("ondemand", False))
        if result != "SKIP":
            continue
        if ondemand:
            ondemand_skips.append(key)
            continue
        if key in exemptions:
            exempted_skips.append(
                {"key": key, "reason": str(exemptions[key].get("reason", ""))}
            )
        else:
            skip_unexempted.append({"key": key, "reason": "未登记豁免的非按需 SKIP"})

    # ④ 豁免表登记但本轮未出现 → WARN（不判红）
    stale_exemptions: List[Dict[str, str]] = []
    for key, item in sorted(exemptions.items()):
        if key not in hit_keys:
            stale_exemptions.append(
                {"key": key, "reason": str(item.get("reason", ""))}
            )

    red = bool(missing or extra or skip_unexempted)

    return {
        "manifest_count": len(manifest_keys),
        "hit_count": len(hit_keys),
        "missing": missing,
        "extra": extra,
        "skip_unexempted": skip_unexempted,
        "exempted_skips": exempted_skips,
        "ondemand_skips": ondemand_skips,
        "stale_exemptions": stale_exemptions,
        "duplicate_keys": sorted(set(duplicate_keys)),
        "red": red,
    }


def render_human(report: Dict[str, Any], run: str) -> str:
    lines: List[str] = []
    lines.append("== gate coverage check ==")
    lines.append(f"run: {run}")
    lines.append(
        f"manifest: {report['manifest_count']} checks / hits: {report['hit_count']} rows"
    )
    lines.append("")

    def _bullet(tag: str, items: List[Any], mark: str) -> None:
        if not items:
            return
        for it in items:
            if isinstance(it, dict):
                detail = it.get("reason", "")
                lines.append(f"[{mark}] [{tag}] {it['key']}" + (f" — {detail}" if detail else ""))
            else:
                lines.append(f"[{mark}] [{tag}] {it}")

    _bullet("MISSING", report["missing"], "RED")
    _bullet("EXTRA", report["extra"], "RED")
    _bullet("SKIP-UNEXEMPTED", report["skip_unexempted"], "RED")
    _bullet("EXEMPTED-SKIP", report["exempted_skips"], "OK")
    _bullet("ONDEMAND-SKIP", report["ondemand_skips"], "WARN")
    _bullet("STALE-EXEMPTION", report["stale_exemptions"], "WARN")
    _bullet("DUPLICATE-KEY", report["duplicate_keys"], "WARN")

    if not lines[-1].startswith("["):
        lines.append("[OK] 清单全集与本轮执行集合一致；无未豁免 SKIP。")

    lines.append("")
    verdict = "RED" if report["red"] else "OK"
    lines.append(f"verdict: {verdict}")
    return "\n".join(lines)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="校验本轮门禁执行集合与道次清单全集的差集及 SKIP 豁免登记。"
    )
    parser.add_argument("--hits", required=True, help="outputs/gate/hits.jsonl 路径")
    parser.add_argument(
        "--manifest",
        required=True,
        help="gate.sh --list-checks 产物（JSON 文件；数组或含 checks 数组的对象）",
    )
    parser.add_argument(
        "--exemptions",
        help="豁免表 JSON（scripts/gate_ci_exemptions.json，可选）",
    )
    parser.add_argument("--run", help="指定 run id；不传则取文件中最后一条 run")
    parser.add_argument("--json", action="store_true", help="输出机器可读 JSON")
    args = parser.parse_args(argv)

    try:
        manifest = load_manifest(args.manifest)
        exemptions = load_exemptions(args.exemptions)
        run, hits = load_hits(args.hits, args.run)
    except CoverageInputError as exc:
        print(f"[INPUT-ERROR] {exc}", file=sys.stderr)
        return 2

    report = evaluate(manifest, hits, exemptions)
    report["run"] = run

    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print(render_human(report, run))

    return 1 if report["red"] else 0


if __name__ == "__main__":
    sys.exit(main())

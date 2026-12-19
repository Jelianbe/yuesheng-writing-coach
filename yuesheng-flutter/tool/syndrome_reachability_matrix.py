#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""syndrome_reachability_matrix.py — 症候 × {短链 / 分块链 / 跨章} 三态可达性矩阵（静态抽取）。

本脚本只读 Dart 源码做正则抽取，**不 import、不运行 Dart**；Python 3 标准库。

输入（全部来自静态源码）
------------------------
- lib/services/syndrome_registry_records_p1.dart ~ p4.dart：每条 `SyndromeRecord(...)`
  字面量中的 `id: 'P###'`、`name: '...'`、`position: '<值>'`、可选
  `needsCrossWorkReference: true|false`。
- lib/services/syndrome_registry.dart：`kNonDiagnosableSyndromeIds = {...}`。
- lib/services/chunk_prompt.dart：`kChunkDegradedCriteriaIds = {...}`。
- lib/services/position_semantics.dart：`kPositionSemantics` 的七值取值域键名。

三态判据（写死在此，逐条可核）
------------------------------
- **短链**（单次整章调用，非分块）：
  - 命中 kNonDiagnosableSyndromeIds ⇒ 声明降级；
  - 否则 ⇒ 可触发。
- **分块链**：
  - 命中 kNonDiagnosableSyndromeIds ⇒ 声明降级（两链都不报）；
  - 否则命中 kChunkDegradedCriteriaIds ⇒ 声明降级（系统性退化为 uncertain）；
  - 否则 ⇒ 可触发。
- **跨章**（判它需要连续多章视野）：
  - 命中 kNonDiagnosableSyndromeIds ⇒ 声明降级；
  - 否则 position == 'serial' ⇒ 声明降级（记录里声明需多章视野，但
    chunk_prompt.dart:56-59 明写「position='serial' 不产生任何过滤效果，
    标成 serial ≠ 已跨章处理」）；
  - 两者皆无 ⇒ 无声明（真缺口）。
  - 跨章列**不存在**「可触发」：当前无任何按症候生效的跨章判定链，
    输出用一行说明，不伪造可触发。

口径纪律
--------
- 本脚本**只报矩阵与缺口计数，不判某项对错**：哪条该降级、该不该补声明，
  是人的决定，不是脚本的。
- 除本文件外不新建/修改任何文件；不改 lib/**；不碰 git；不跑 flutter test / 全量门禁。

退出码
------
- 0：抽取与自检通过，矩阵已产出。
- 1：自检失败（记录数 ≠ 39 / position 越域 / 名单集合为空 / ID 重复等），打印缺失明细。
- 2：源文件缺失。

用法
----
    python tool/syndrome_reachability_matrix.py                 # root = 脚本向上两级
    python tool/syndrome_reachability_matrix.py --root <仓库根>
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path

# ── 三态标签（输出口径，不改判据）─────────────────────────────
STATE_TRIGGERABLE = "可触发"
STATE_DEGRADED = "声明降级"
STATE_UNDECLARED = "无声明"

SOURCE_NON_DIAG = "non-diagnosable"
SOURCE_CHUNK_DEGRADED = "chunk-degraded"
SOURCE_POSITION_SERIAL = "position=serial"
SOURCE_NONE = "无"

EXPECTED_RECORD_COUNT = 39


@dataclass
class SyndromeRecord:
    id: str
    name: str
    position: str
    needs_cross_work_reference: bool


def _read_text(path: Path) -> str:
    with path.open("r", encoding="utf-8") as fh:
        return fh.read()


def _extract_id_set(source: str, const_name: str) -> set[str]:
    """从 `const Set<String> <name> = { 'P001', ... };` 抽取 ID 集合。"""
    m = re.search(
        const_name + r"\s*=\s*\{(?P<body>[^}]*)\}",
        source,
        re.DOTALL,
    )
    if not m:
        return set()
    return set(re.findall(r"'(P\d+)'", m.group("body")))


def _extract_position_domain(source: str) -> set[str]:
    """从 kPositionSemantics 字面量抽取合法 position 键名集合。"""
    m = re.search(
        r"kPositionSemantics\s*=\s*\{(?P<body>[^}]*)\}",
        source,
        re.DOTALL,
    )
    if not m:
        return set()
    return set(re.findall(r"'([^']+)'\s*:", m.group("body")))


def _extract_records(source: str) -> list[SyndromeRecord]:
    """逐条抽取 SyndromeRecord 字面量；body 以两空格缩进的 `),` 收尾。"""
    records: list[SyndromeRecord] = []
    body_pattern = re.compile(
        r"SyndromeRecord\(\s*(?P<body>.*?)\n  \),",
        re.DOTALL,
    )
    for match in body_pattern.finditer(source):
        body = match.group("body")
        id_m = re.search(r"id:\s*'([^']+)'", body)
        name_m = re.search(r"name:\s*'([^']*)'", body)
        pos_m = re.search(r"position:\s*'([^']+)'", body)
        if not id_m or not pos_m:
            continue
        cross_m = re.search(
            r"needsCrossWorkReference:\s*(true|false)", body
        )
        records.append(
            SyndromeRecord(
                id=id_m.group(1),
                name=name_m.group(1) if name_m else "",
                position=pos_m.group(1),
                needs_cross_work_reference=(
                    cross_m.group(1) == "true" if cross_m else False
                ),
            )
        )
    return records


def classify(
    rec: SyndromeRecord,
    non_diag: set[str],
    chunk_degraded: set[str],
) -> dict[str, object]:
    """按头部注释中的三态判据分类，返回三态与逐项声明来源。"""
    # 短链
    if rec.id in non_diag:
        short_state = STATE_DEGRADED
        short_source = SOURCE_NON_DIAG
    else:
        short_state = STATE_TRIGGERABLE
        short_source = SOURCE_NONE

    # 分块链
    if rec.id in non_diag:
        chunk_state = STATE_DEGRADED
        chunk_source = SOURCE_NON_DIAG
    elif rec.id in chunk_degraded:
        chunk_state = STATE_DEGRADED
        chunk_source = SOURCE_CHUNK_DEGRADED
    else:
        chunk_state = STATE_TRIGGERABLE
        chunk_source = SOURCE_NONE

    # 跨章（无「可触发」态）
    if rec.id in non_diag:
        cross_state = STATE_DEGRADED
        cross_source = SOURCE_NON_DIAG
    elif rec.position == "serial":
        cross_state = STATE_DEGRADED
        cross_source = SOURCE_POSITION_SERIAL
    else:
        cross_state = STATE_UNDECLARED
        cross_source = SOURCE_NONE

    # 声明来源：汇总三链命中的声明依据，去重保序；同一依据不重复列。
    source_tags: list[str] = []
    if rec.id in non_diag:
        source_tags.append(SOURCE_NON_DIAG)
    if rec.id in chunk_degraded:
        source_tags.append(SOURCE_CHUNK_DEGRADED)
    if rec.position == "serial":
        source_tags.append(SOURCE_POSITION_SERIAL)
    source_tags = list(dict.fromkeys(source_tags)) or [SOURCE_NONE]

    return {
        "short": short_state,
        "chunk": chunk_state,
        "cross": cross_state,
        "sources": source_tags,
    }


def build_report(
    records: list[SyndromeRecord],
    non_diag: set[str],
    chunk_degraded: set[str],
    domain: set[str],
) -> str:
    lines: list[str] = []
    lines.append("# 症候可达性三态矩阵（静态源码抽取，未运行 Dart）")
    lines.append("")
    lines.append(
        "判据口径：短链 / 分块链 / 跨章三态规则见脚本头部注释；"
        "本表只陈述源码声明面与抽取结果，不判定某症候该不该降级、该不该补声明。"
    )
    lines.append("")

    # ── 矩阵 ──
    lines.append("## 一、矩阵")
    lines.append("")
    lines.append("| ID | 名称 | 短链 | 分块链 | 跨章 | 声明来源 |")
    lines.append("| --- | --- | --- | --- | --- | --- |")

    records_sorted = sorted(records, key=lambda r: r.id)
    for rec in records_sorted:
        verdict = classify(rec, non_diag, chunk_degraded)
        source_tag = "、".join(verdict["sources"])  # type: ignore[arg-type]
        lines.append(
            f"| {rec.id} | {rec.name} | {verdict['short']} | "
            f"{verdict['chunk']} | {verdict['cross']} | {source_tag} |"
        )
    lines.append("")

    # ── 抽取读数（审计轨迹）──
    pos_dist: dict[str, int] = {}
    for rec in records_sorted:
        pos_dist[rec.position] = pos_dist.get(rec.position, 0) + 1
    dist_str = "、".join(
        f"{p} {pos_dist.get(p, 0)}" for p in sorted(domain)
    )
    cross_work = [r.id for r in records_sorted if r.needs_cross_work_reference]

    lines.append("## 二、抽取读数（审计轨迹）")
    lines.append("")
    lines.append(f"- 记录数：{len(records_sorted)}")
    lines.append(f"- position 分布：{dist_str}")
    lines.append(
        "- kNonDiagnosableSyndromeIds："
        + (", ".join(sorted(non_diag)) if non_diag else "（空）")
    )
    lines.append(
        "- kChunkDegradedCriteriaIds："
        + (", ".join(sorted(chunk_degraded)) if chunk_degraded else "（空）")
    )
    lines.append(
        "- needsCrossWorkReference=true："
        + (", ".join(cross_work) if cross_work else "（无）")
    )
    lines.append("")

    # ── 缺口计数 ──
    serial_ids = {r.id for r in records_sorted if r.position == "serial"}
    cross_undeclared = [
        r.id
        for r in records_sorted
        if r.id not in non_diag and r.position != "serial"
    ]
    serial_no_declared_chunk = sorted(
        sid
        for sid in serial_ids
        if sid not in chunk_degraded and sid not in non_diag
    )
    serial_chunk_cross = sorted(serial_ids & chunk_degraded)
    serial_nondiag_cross = sorted(serial_ids & non_diag)
    short_trigger_chunk_degraded = sorted(
        sid
        for sid in {r.id for r in records_sorted}
        if sid not in non_diag and sid in chunk_degraded
    )

    lines.append("## 三、缺口计数")
    lines.append("")
    lines.append(f"- 跨章「无声明」条数：{len(cross_undeclared)}")
    lines.append(
        f"- 分块链无声明的 serial 症候条数：{len(serial_no_declared_chunk)}"
        f"（{', '.join(serial_no_declared_chunk) or '无'}）"
    )
    lines.append(
        "- serial ∩ kChunkDegradedCriteriaIds："
        f"{', '.join(serial_chunk_cross) if serial_chunk_cross else '无'}"
    )
    lines.append(
        "- serial ∩ kNonDiagnosableSyndromeIds："
        f"{', '.join(serial_nondiag_cross) if serial_nondiag_cross else '无'}"
    )
    lines.append(
        "- 短链可触发但分块链降级的条数："
        f"{len(short_trigger_chunk_degraded)}"
        f"（{', '.join(short_trigger_chunk_degraded) or '无'}）"
    )
    lines.append("")

    lines.append(
        "跨章列说明：当前无任何按症候生效的跨章判定链，故跨章列只有"
        "「声明降级 / 无声明」两态，不存在「可触发」，未伪造可触发结论。"
    )
    lines.append("")
    lines.append(
        "只报不判：本矩阵与计数仅为静态抽取结果；哪条症候该降级、该不该补声明，"
        "由人决定，脚本不作对错判断。"
    )
    lines.append("")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

    parser = argparse.ArgumentParser(
        description="症候 × {短链/分块链/跨章} 三态可达性矩阵（静态抽取）"
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="yuesheng-flutter 仓库根目录（默认：脚本所在目录向上两级）",
    )
    args = parser.parse_args(argv)

    root: Path = args.root
    services = root / "lib" / "services"

    record_files = [
        services / f"syndrome_registry_records_p{i}.dart" for i in range(1, 5)
    ]
    registry_file = services / "syndrome_registry.dart"
    chunk_file = services / "chunk_prompt.dart"
    position_file = services / "position_semantics.dart"
    all_sources = record_files + [registry_file, chunk_file, position_file]

    # rc=2：源文件缺失（先于解析，不许静默输出半张矩阵）。
    missing = [str(p) for p in all_sources if not p.is_file()]
    if missing:
        print("ERROR: 源文件缺失：", file=sys.stderr)
        for m in missing:
            print(f"  - {m}", file=sys.stderr)
        return 2

    record_source = "\n".join(_read_text(p) for p in record_files)
    registry_source = _read_text(registry_file)
    chunk_source = _read_text(chunk_file)
    position_source = _read_text(position_file)

    records = _extract_records(record_source)
    non_diag = _extract_id_set(registry_source, "kNonDiagnosableSyndromeIds")
    chunk_degraded = _extract_id_set(chunk_source, "kChunkDegradedCriteriaIds")
    domain = _extract_position_domain(position_source)

    # ── 自检（rc=1：打印缺失明细，不许空集合冒充）──
    errors: list[str] = []

    if len(records) != EXPECTED_RECORD_COUNT:
        errors.append(
            f"记录数 = {len(records)}，预期 {EXPECTED_RECORD_COUNT}"
        )

    ids = [r.id for r in records]
    duplicates = sorted({i for i in ids if ids.count(i) > 1})
    if duplicates:
        errors.append(f"ID 重复：{', '.join(duplicates)}")

    unknown_pos = sorted(
        {r.position for r in records if r.position not in domain}
    )
    if unknown_pos:
        errors.append(f"position 越域：{', '.join(unknown_pos)}")

    if not non_diag:
        errors.append("kNonDiagnosableSyndromeIds 解析为空集合")
    if not chunk_degraded:
        errors.append("kChunkDegradedCriteriaIds 解析为空集合")
    if not domain:
        errors.append("kPositionSemantics 取值域解析为空集合")

    # 名单内出现注册表不存在的 ID，提示正则错位。
    record_id_set = set(ids)
    stray_non_diag = sorted(non_diag - record_id_set)
    stray_chunk = sorted(chunk_degraded - record_id_set)
    if stray_non_diag:
        errors.append(
            f"non-diagnosable 名单含注册表外 ID：{', '.join(stray_non_diag)}"
        )
    if stray_chunk:
        errors.append(
            f"chunk-degraded 名单含注册表外 ID：{', '.join(stray_chunk)}"
        )

    if errors:
        print("ERROR: 自检未通过，明细如下：", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(build_report(records, non_diag, chunk_degraded, domain))
    return 0


if __name__ == "__main__":
    sys.exit(main())

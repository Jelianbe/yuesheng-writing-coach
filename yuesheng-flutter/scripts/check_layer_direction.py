#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""层依赖方向契约 v1 · 机器判据（棘轮形态：只卡基线外新增违例）。

真源（两处，同批同改）
----------------------
- 成文矩阵：`.ai/adr/0026-层依赖方向契约-v1.md` §2
- 机器副本：本文件 `MATRIX`（判据执行的就是它；`--print-matrix` 可打印）
- 存量豁免：`tool/layer_direction_baseline.json`（`violations` = (file, from, to, count) 清单）

本判据问什么
------------
`lib/` 下任意 dart 文件的 import/export，若跨层（from_layer ≠ to_layer）且目标层
不在 `MATRIX[from_layer]` 允许集合里 ⇒ **违例**。

- 已知存量违例走基线豁免（零业务改动，2026-12-22 首版基线 35 组 / 45 条）；
- **只卡基线外新增**（棘轮）：
  · 新出现的 (file, from, to) 组 ⇒ rc=1
  · 已有组的条数**超过**基线条数 ⇒ rc=1（新增 import 也算新增违例）
  · 条数减少 / 整组消失 ⇒ 不报错（v1 只许减不许增；要更新基线须随批改 JSON）
- 口径（2026-12-22 首批落地时实测，全库 696 文件 / 3873 条 import|export 行）：
  * 只认 `import` / `export` 的**首个 URI**（条件导入的第二分支不计；当前全库 0 处，若将来出现
    须先扩射程，不能默认当成「没依赖」）
  * 相对路径按 **Dart URI 语义**解析：相对「源文件的 lib 相对路径」，`..` 到 lib 根即止
    （RFC 3986 remove_dot_segments 在根处钳制 —— 实测 `lib/features/writing/x.dart` 的
    `../../../data/…` 会被 Dart 解析成 `package:writingcoach/data/…` 即 `lib/data/…`，
    用文件系统语义会误判为「出 lib」而漏掉这条跨层边）
  * `package:writingcoach/<path>` 映射到 `lib/<path>`；`dart:` 与本仓外部 package 不计
  * 同层引用不判（LAYER 内聚不在本契约射程）
  * 层 = `lib/` 下的一级目录名；`lib/main.dart` 记 `(root)`（装配根，MATRIX 里为通配 `*`）

退出码（fail-closed）
--------------------
  0 = 通过（无基线外新增违例）
  1 = 有新违例（列出全部新增项：file:line → to_layer + uri）
  2 = **不可判定**：lib 缺失 / 扫描 0 个 dart 文件 / 0 条 import 行 / 基线缺失或坏掉 /
      出现未登记进 MATRIX 的顶层目录（新层必须先写进契约，不能默认放行）

模式
----
  （无参）      默认检查
  --list        打印全部违例（含基线内）逐条 file:line → to_layer
  --print-matrix 打印矩阵
  --emit-baseline 按当前扫描产出 baseline JSON（打印到 stdout，不写盘）
  --selftest    合成样本自测（不碰真仓库文件）
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIB_DIR = ROOT / "lib"
BASELINE_PATH = ROOT / "tool" / "layer_direction_baseline.json"
CONTRACT_REF = ".ai/adr/0026-层依赖方向契约-v1.md"
PACKAGE_NAME = "writingcoach"

# ── 允许的层依赖方向矩阵（机器副本；成文版见 .ai/adr/0026-层依赖方向契约-v1.md §2）──
# 方向：上方层 → 下方层允许；反向 = 违例。`*` = 通配（仅装配根 main.dart）。
MATRIX = {
    "types":     {"types"},
    "utils":     {"types", "utils"},
    "config":    {"types", "config"},
    "contracts": {"types", "contracts"},
    "theme":     {"config", "types", "theme"},
    "data":      {"types", "utils", "config", "contracts", "data"},
    "services":  {"types", "utils", "config", "contracts", "data", "services"},
    "providers": {"types", "config", "contracts", "services", "data", "providers"},
    "widgets":   {"types", "utils", "config", "contracts", "theme", "data",
                  "services", "providers", "widgets"},
    "router":    {"types", "utils", "config", "contracts", "theme", "data",
                  "services", "providers", "widgets", "router", "features"},
    "features":  {"types", "utils", "config", "contracts", "theme", "data",
                  "services", "providers", "widgets", "router", "features"},
    "preview":   {"types", "utils", "config", "contracts", "theme", "data",
                  "services", "providers", "widgets", "router", "features", "preview"},
    "(root)":    {"*"},
}

IMPORT_RE = re.compile(r"""^\s*(?:import|export)\s+['"]([^'"]+)['"]""", re.M)


def layer_of(parts) -> str:
    """lib 相对路径 → 层名；lib 根下文件（main.dart）记 (root)。"""
    return parts[0] if len(parts) > 1 else "(root)"


def _resolve_relative(src_parts, uri: str):
    """按 Dart URI 语义把相对 import 解析成 lib 相对 parts：`..` 到根即止（不越出 lib）。"""
    parts = list(src_parts[:-1])
    for seg in uri.split("/"):
        if seg in ("", "."):
            continue
        if seg == "..":
            if parts:
                parts.pop()
            continue
        parts.append(seg)
    return tuple(parts)


def _resolve_target(src_parts, uri: str):
    """返回 (target_parts, skip_kind)。skip_kind 非 None 表示不计入本契约。"""
    if uri.startswith("dart:"):
        return None, "sdk"
    if uri.startswith("package:"):
        body = uri[len("package:"):]
        pkg, _, rest = body.partition("/")
        if pkg != PACKAGE_NAME:
            return None, "other-package"
        parts = tuple(rest.split("/"))
        if parts and parts[0] == "lib":
            parts = parts[1:]
        return parts, None
    return _resolve_relative(src_parts, uri), None


def analyze(lib_dir: Path) -> dict:
    """扫描 lib_dir 下全部 dart 文件，返回计数与违例。lib_dir 不存在/为空时由调用方判 rc=2。"""
    files = sorted(lib_dir.rglob("*.dart"))
    per_layer_files = Counter()
    per_file_imports = {}
    skipped = Counter()
    total_imports = 0
    cross_allowed = 0
    same_layer = 0
    violations = []          # [{file, line, from, to, uri}]
    unknown_layers = set()
    for f in files:
        rel = f.relative_to(lib_dir)
        from_layer = layer_of(rel.parts)
        per_layer_files[from_layer] += 1
        if from_layer not in MATRIX:
            unknown_layers.add(from_layer)
        text = f.read_text(encoding="utf-8", errors="replace")
        n_imp = 0
        for lineno, line in enumerate(text.splitlines(), 1):
            # 逐行扫：保留行号，供违例清单定位
            m = IMPORT_RE.match(line)
            if not m:
                continue
            n_imp += 1
            total_imports += 1
            tgt_parts, skip = _resolve_target(tuple(rel.parts), m.group(1))
            if skip:
                skipped[skip] += 1
                continue
            to_layer = layer_of(tgt_parts)
            if to_layer == from_layer:
                same_layer += 1
                continue
            allowed = MATRIX.get(from_layer)
            if allowed is None:
                unknown_layers.add(from_layer)
                continue
            if "*" in allowed or to_layer in allowed:
                cross_allowed += 1
                continue
            if to_layer not in MATRIX:
                unknown_layers.add(to_layer)
            violations.append({
                "file": "lib/" + rel.as_posix(),
                "line": lineno,
                "from": from_layer,
                "to": to_layer,
                "uri": m.group(1),
            })
        per_file_imports["lib/" + rel.as_posix()] = n_imp
    groups = defaultdict(int)
    for v in violations:
        groups[(v["file"], v["from"], v["to"])] += 1
    return {
        "n_files": len(files),
        "per_layer_files": per_layer_files,
        "per_file_imports": per_file_imports,
        "total_imports": total_imports,
        "skipped": skipped,
        "same_layer": same_layer,
        "cross_allowed": cross_allowed,
        "violations": violations,
        "groups": dict(groups),
        "unknown_layers": sorted(unknown_layers),
    }


def load_baseline(path: Path):
    """返回 (baseline_dict, error)。error 非 None ⇒ 不可判定（rc=2）。"""
    if not path.is_file():
        return None, f"基线文件不在：{path}（fail-closed，不当过）"
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as e:  # noqa: BLE001
        return None, f"基线文件不可解析：{path}（{e}）"
    vs = data.get("violations")
    if not isinstance(vs, list):
        return None, f"基线文件缺 violations 数组：{path}"
    base = {}
    for v in vs:
        try:
            key = (str(v["file"]), str(v["from"]), str(v["to"]))
            cnt = int(v["count"])
        except Exception:  # noqa: BLE001
            return None, f"基线条目形态不对（需 file/from/to/count）：{v!r}"
        base[key] = cnt
    return base, None


def judge(ana: dict, base: dict):
    """棘轮判定。返回 (new_items, over_items, shrunk_items, gone_items)。"""
    new_items, over_items, shrunk_items = [], [], []
    for key, cnt in sorted(ana["groups"].items()):
        f, fr, to = key
        if key not in base:
            new_items.append({"file": f, "from": fr, "to": to, "count": cnt})
        elif cnt > base[key]:
            over_items.append({"file": f, "from": fr, "to": to,
                               "count": cnt, "base": base[key]})
        elif cnt < base[key]:
            shrunk_items.append({"file": f, "from": fr, "to": to,
                                "count": cnt, "base": base[key]})
    gone_items = [{"file": k[0], "from": k[1], "to": k[2], "base": c}
                  for k, c in sorted(base.items()) if k not in ana["groups"]]
    return new_items, over_items, shrunk_items, gone_items


def _summary_lines(ana: dict) -> list:
    out = []
    out.append(f"[层依赖方向] 契约 v1 · 扫描 {ana['n_files']} 个 dart 文件 · "
               f"import|export {ana['total_imports']} 行"
               f"（跳过：sdk {ana['skipped'].get('sdk', 0)} / 其它包 "
               f"{ana['skipped'].get('other-package', 0)}）")
    layers = " ".join(f"{k}={v}" for k, v in sorted(ana["per_layer_files"].items()))
    out.append(f"  各层文件数：{layers}")
    out.append(f"  同层 {ana['same_layer']} 条 · 跨层允许 {ana['cross_allowed']} 条 · "
               f"违例 {len(ana['violations'])} 条 / {len(ana['groups'])} 组")
    return out


def run_check(lib_dir: Path, baseline_path: Path, verbose_files: bool = False) -> int:
    if not lib_dir.is_dir():
        print(f"[层依赖方向][EXIT 2] 找不到 {lib_dir}（不可判定）")
        return 2
    ana = analyze(lib_dir)
    if ana["n_files"] == 0:
        print(f"[层依赖方向][EXIT 2] {lib_dir} 下 0 个 dart 文件 ⇒ 分母为空（fail-closed）")
        return 2
    if ana["total_imports"] == 0:
        print(f"[层依赖方向][EXIT 2] 扫描 {ana['n_files']} 个文件但 0 条 import|export 行 ⇒ "
              f"分母为空（fail-closed）")
        return 2
    if ana["unknown_layers"]:
        print(f"[层依赖方向][EXIT 2] 未登记进矩阵的层：{ana['unknown_layers']} ⇒ "
              f"先在契约 §2 与 MATRIX 登记该层，不能默认放行")
        return 2
    base, err = load_baseline(baseline_path)
    if err:
        print(f"[层依赖方向][EXIT 2] {err}")
        return 2

    for ln in _summary_lines(ana):
        print(ln)

    # 逐文件计数（有违例的文件逐条列，另列 import 数）
    per_file_viol = Counter()
    per_file_to = defaultdict(Counter)
    for (f, _fr, to), c in ana["groups"].items():
        per_file_viol[f] += c
        per_file_to[f][to] += c
    print(f"  逐文件违例计数（仅列 >0 的文件，共 {len(per_file_viol)} 个）：")
    for f in sorted(per_file_viol):
        detail = " ".join(f"→{to}×{n}" for to, n in sorted(per_file_to[f].items()))
        print(f"    {f}: {per_file_viol[f]} 条（{detail}）｜该文件 import|export "
              f"{ana['per_file_imports'].get(f, 0)} 行")
    if verbose_files:
        print(f"  全部扫描文件清单（{ana['n_files']}）：")
        for f in sorted(ana["per_file_imports"]):
            print(f"    {f}: {ana['per_file_imports'][f]}")

    new_items, over_items, shrunk, gone = judge(ana, base)
    base_lines = sum(base.values())
    print(f"  基线：{len(base)} 组 / {base_lines} 条；现存违例 {len(ana['groups'])} 组 / "
          f"{len(ana['violations'])} 条；基线外新增 {len(new_items)} 组，超量 {len(over_items)} 组")

    if new_items or over_items:
        bad_lines = {v["file"] for v in new_items} | {v["file"] for v in over_items}
        print(f"[层依赖方向][FAIL] 基线外新增违例（{len(new_items)} 组新增 / "
              f"{len(over_items)} 组超量）：")
        for v in new_items:
            print(f"  [新增] {v['file']} → {v['to']}（{v['from']}→{v['to']}）×{v['count']}")
        for v in over_items:
            print(f"  [超量] {v['file']} → {v['to']}：{v['count']} > 基线 {v['base']}")
        for v in ana["violations"]:
            if v["file"] in bad_lines and (v["file"], v["from"], v["to"]) in set(
                    (x["file"], x["from"], x["to"]) for x in new_items + over_items):
                print(f"     {v['file']}:{v['line']} → {v['to']}  {v['uri']}")
        print("  处置：把反向依赖改掉；确属合理的新存量须另批改 "
              f"{CONTRACT_REF} §2 / MATRIX + tool/layer_direction_baseline.json（棘轮只许减）")
        return 1

    if shrunk or gone:
        print(f"  [INFO] 基线可收紧：条数下降 {len(shrunk)} 组 / 整组消失 {len(gone)} 组"
              f"（不报错；核后按批收紧 baseline）")
    print(f"[层依赖方向] 基线外新增 0（基线内 {base_lines} 条 / {len(base)} 组；"
          f"存量违例逐条见 --list）")
    return 0


def run_list(lib_dir: Path, baseline_path: Path) -> int:
    if not lib_dir.is_dir():
        print(f"[层依赖方向][EXIT 2] 找不到 {lib_dir}")
        return 2
    ana = analyze(lib_dir)
    if ana["n_files"] == 0 or ana["total_imports"] == 0:
        print("[层依赖方向][EXIT 2] 分母为空")
        return 2
    for ln in _summary_lines(ana):
        print(ln)
    base, err = load_baseline(baseline_path)
    if err:
        print(f"[层依赖方向] ⚠ 基线不可读：{err}（仅列出违例）")
        base = {}
    print(f"  全部违例逐条（共 {len(ana['violations'])} 条）：")
    for v in sorted(ana["violations"], key=lambda x: (x["file"], x["line"])):
        mark = ""
        if base:
            k = (v["file"], v["from"], v["to"])
            mark = "（基线内）" if k in base else "（基线外）"
        print(f"    {v['file']}:{v['line']} {v['from']}→{v['to']} {mark} {v['uri']}")
    return 0


def run_emit_baseline(lib_dir: Path) -> int:
    if not lib_dir.is_dir():
        print(f"[层依赖方向][EXIT 2] 找不到 {lib_dir}")
        return 2
    ana = analyze(lib_dir)
    if ana["n_files"] == 0 or ana["total_imports"] == 0:
        print("[层依赖方向][EXIT 2] 分母为空")
        return 2
    rows = []
    for (f, fr, to), c in sorted(ana["groups"].items()):
        rows.append({"file": f, "from": fr, "to": to, "count": c})
    obj = {
        "meta": {
            "contract": CONTRACT_REF,
            "version": 1,
            "generated": "2026-12-22",
            "policy": ("棘轮：只卡基线外新增。(file, from, to) 未列于此 ⇒ rc=1；"
                       "条数超过 count ⇒ rc=1；减少不报错。改基线须随批。"),
            "totals": {"violating_import_lines": sum(v["count"] for v in rows),
                       "violating_pairs": len(rows)},
        },
        "violations": rows,
    }
    print(json.dumps(obj, ensure_ascii=False, indent=2))
    return 0


def run_selftest() -> int:
    print("=" * 66)
    print("selftest · 合成样本证明判据有牙（可红可绿可不可判定）")
    print("=" * 66)
    failed = 0

    def mk(td: Path, files: dict, baseline):
        lib = td / "lib"
        lib.mkdir(parents=True, exist_ok=True)
        for rel, content in files.items():
            p = lib / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(content, encoding="utf-8")
        bp = td / "baseline.json"
        if baseline is not None:
            bp.write_text(json.dumps({"violations": baseline}, ensure_ascii=False),
                          encoding="utf-8")
        return lib, bp

    ok_tree = {
        "types/a.dart": "class A {}\n",
        "data/d.dart": "import '../types/a.dart';\nclass D {}\n",
        "services/s.dart": "import '../data/d.dart';\nclass S {}\n",
        "features/f.dart": "import '../services/s.dart';\nclass F {}\n",
        "main.dart": "import 'features/f.dart';\nvoid main() {}\n",
    }
    cases = []
    # ① 正例：矩阵内单向链（含 main.dart 通配）⇒ rc 0
    cases.append(("① 正例：合法单向链 + main.dart 通配", ok_tree, [], 0))
    # ② 负例：data→services 反向（基线外）⇒ rc 1
    bad = dict(ok_tree)
    bad["data/d.dart"] = "import '../types/a.dart';\nimport '../services/s.dart';\nclass D {}\n"
    cases.append(("② 负例：data→services 基线外新增 ⇒ rc 1", bad, [], 1))
    # ③ 边界：同一违例已入基线 ⇒ rc 0
    cases.append(("③ 边界：同一条违例已在基线 ⇒ rc 0", bad,
                  [{"file": "lib/data/d.dart", "from": "data", "to": "services", "count": 1}], 0))
    # ④ 负例：条数超基线（同一组从 1 涨到 2）⇒ rc 1
    bad2 = dict(bad)
    bad2["data/d.dart"] = ("import '../types/a.dart';\nimport '../services/s.dart';\n"
                           "import '../services/x.dart';\nclass D {}\n")
    cases.append(("④ 负例：条数超过基线 count ⇒ rc 1", bad2,
                  [{"file": "lib/data/d.dart", "from": "data", "to": "services", "count": 1}], 1))
    # ⑤ 不可判定：基线缺失 ⇒ rc 2
    cases.append(("⑤ 不可判定：基线文件缺失 ⇒ rc 2", ok_tree, None, 2))
    # ⑥ 不可判定：lib 为空 ⇒ rc 2
    cases.append(("⑥ 不可判定：lib 下 0 个 dart 文件 ⇒ rc 2", {}, [], 2))
    # ⑦ 不可判定：未登记的新顶层目录 ⇒ rc 2
    cases.append(("⑦ 不可判定：未登记层 lib/foo/ ⇒ rc 2",
                  {"foo/x.dart": "class X {}\n"}, [], 2))
    # ⑧ 相对路径越界钳制：`../../../` 按 Dart URI 语义在 lib 根钳制（真实仓 3 处同形）
    case8 = dict(ok_tree)
    case8["features/f.dart"] = ("import '../../../services/s.dart';\n"
                                "import '../../../../data/d.dart';\nclass F {}\n")
    cases.append(("⑧ 边界：`../../../` 越界按 Dart URI 语义钳到 lib 根（features→services 合法）⇒ rc 0",
                  case8, [], 0))
    # ⑨ 反向同上：data 里写 `../../services/…` 钳回 services，仍是 data→services 违例
    case9 = dict(ok_tree)
    case9["data/d.dart"] = "import '../types/a.dart';\nimport '../../services/s.dart';\nclass D {}\n"
    cases.append(("⑨ 负例：`../../services/…` 钳回 lib/services ⇒ data→services 仍判违例 ⇒ rc 1",
                  case9, [], 1))

    with tempfile.TemporaryDirectory() as td_raw:
        for i, (name, files, baseline, expect) in enumerate(cases, 1):
            td = Path(td_raw) / f"c{i}"
            lib, bp = mk(td, files, baseline)
            # 捕获打印，保持 selftest 输出干净
            import io
            import contextlib
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = run_check(lib, bp)
            ok = rc == expect
            failed += 0 if ok else 1
            print(f"  {name}")
            print(f"     期望 rc={expect} · 实测 rc={rc} ⇒ {'OK' if ok else '不符'}")
    print()
    if failed:
        print(f"[SELFTEST FAIL] {failed} 例不符预期 ⇒ 判据自身不可信。")
        return 1
    print(f"[SELFTEST PASS] {len(cases)} 例全部符合预期（绿必绿 / 红必红 / 不可判定必 2）。")
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="层依赖方向契约 v1 的机器判据（棘轮）")
    ap.add_argument("--lib", default=str(LIB_DIR), help="lib 目录（默认仓库 lib/）")
    ap.add_argument("--baseline", default=str(BASELINE_PATH), help="基线 JSON 路径")
    ap.add_argument("--list", action="store_true", help="打印全部违例（含基线内）+ 全部文件清单")
    ap.add_argument("--print-matrix", action="store_true", help="打印允许矩阵")
    ap.add_argument("--emit-baseline", action="store_true", help="按当前扫描打印 baseline JSON")
    ap.add_argument("--selftest", action="store_true", help="合成样本自测")
    a = ap.parse_args(argv)

    if a.selftest:
        return run_selftest()
    if a.print_matrix:
        for k in MATRIX:
            print(f"{k:10s} -> {', '.join(sorted(MATRIX[k]))}")
        return 0
    if a.emit_baseline:
        return run_emit_baseline(Path(a.lib))
    if a.list:
        return run_list(Path(a.lib), Path(a.baseline))
    return run_check(Path(a.lib), Path(a.baseline))


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
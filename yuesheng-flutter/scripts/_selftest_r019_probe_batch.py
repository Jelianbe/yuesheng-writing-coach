#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""_probe_r019_batch.py —— R-019 本批负向/正向探针批次（可复跑）。

覆盖：
  上批七组负向探针（沿用口径）：
    P1 新文件 501 行（>500，容差恒 0）        期望 rc=1
    P2 存量 511 vs 500（≤500 档容差 +10）       期望 rc=1
    P3 存量 4031 vs 4000（>500 档容差 +1% 封顶 30） 期望 rc=1
    P4 顶层声明 41（>TOP_LEVEL_LIMIT=40）        期望 rc=1
    P5 新增 part 文件                            期望 rc=1
  本批新增两组：
    P6 *.g.dart / *.freezed.dart 不进扫描面     期望 rc=0，不计 fileCount/命中
    P7 把既有文件改写成 part（原文件消失 + 新 part 出现） 期望 rc=1
  part 棘轮三态：
    EQUAL  集合与条数不变                        期望 rc=0，state=equal
    REDUCED 基线 part 文件本轮清偿消失           期望 rc=0，state=reduced
    INCREASED 同 P5 口径                         期望 rc=1，state=increased

用法：python tool/_probe_r019_batch.py
退出码：0 = 全部探针符合期望；1 = 有探针偏差。
"""
from __future__ import annotations

import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

REPO = Path(__file__).resolve().parent.parent
CHECKER = REPO / "tool" / "check_r019.py"


def fill_lines(n: int, prefix: str = "var f") -> str:
    """n 行字段声明（顶层不计入 class/func 计数，不产生函数级违规）。"""
    return "\n".join("%s%d = 0;" % (prefix, i) for i in range(n)) + "\n"


def top_decls(n: int) -> str:
    """n 个顶层 class 声明（用于顶层计数探针）。"""
    return "\n".join("class ProbeCls%d {}" % i for i in range(n)) + "\n"


def run_checker(lib: Path, baseline: Path | None, json_out: Path):
    # 用相对 --dir lib + cwd=lib 父目录：落盘路径必须是相对路径 `lib/...`，
    # 否则换一个临时目录就会被路径身份判成「新增」（与真实仓库口径一致）。
    cmd = [sys.executable, str(CHECKER), "--dir", "lib", "--json", str(json_out)]
    if baseline is not None:
        cmd += ["--baseline", str(baseline)]
    env = dict(os.environ, PYTHONIOENCODING="utf-8")
    proc = subprocess.run(cmd, capture_output=True, text=True,
                          encoding="utf-8", errors="replace", env=env,
                          cwd=str(lib.parent))
    data = json.loads(json_out.read_text(encoding="utf-8")) if json_out.exists() else {}
    return proc.returncode, data, proc.stdout + proc.stderr


def write(lib: Path, name: str, text: str):
    p = lib / name
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8", newline="\n")


def remove(lib: Path, name: str):
    p = lib / name
    if p.exists():
        p.unlink()


def main() -> int:
    failures = []
    results = []

    with tempfile.TemporaryDirectory(prefix="r019_probe_") as td:
        root = Path(td)

        # ── 阶段 0：搭一套基线树（人工文件，无任何违规），冻结基线 ──
        base_lib = root / "base" / "lib"
        base_lib.mkdir(parents=True)
        write(base_lib, "plain_host.dart", "var keep = 0;\n")
        # part 家族（用于 equal / reduced 探针）
        write(base_lib, "part_host.dart", "part 'part_member.dart';\nvar host = 0;\n")
        write(base_lib, "part_member.dart", "part of 'part_host.dart';\nvar m = 0;\n")
        # 存量胖文件（P2: 500）
        write(base_lib, "fat500.dart", fill_lines(500))
        # 存量大文件（P3: 4000）
        write(base_lib, "big4000.dart", fill_lines(4000))
        # 顶层 40（P4）
        write(base_lib, "top40.dart", top_decls(40))

        baseline = root / "baseline.json"
        # 全量模式下基线树自带的胖文件/part 家族会让 rc=1，这正常——基线本就要
        # 把它们登记为存量；这里只校验能落盘，不要求 rc=0。
        rc0, _, out0 = run_checker(base_lib, None, baseline)
        if not baseline.exists():
            failures.append("阶段 0 基线未能落盘：\n" + out0)

        def fresh_lib():
            d = Path(tempfile.mkdtemp(dir=root, prefix="case_"))
            lib = d / "lib"
            shutil.copytree(base_lib, lib)
            return lib

        def report(tag, expect_rc, rc, data, note=""):
            ok = (rc == expect_rc)
            state = data.get("structural", {}).get("partRatcheting", {}).get("state")
            fcount = data.get("fileCount")
            gen = data.get("generatedExcluded", {}).get("count")
            results.append((tag, "rc=%d" % rc, "expect=%d" % expect_rc,
                            "state=%s" % state, "fileCount=%s" % fcount,
                            "genExcluded=%s" % gen, note))
            if not ok:
                failures.append("%s 期望 rc=%d 实得 rc=%d %s" % (tag, expect_rc, rc, note))

        # P1 新文件 501 行：不在基线，>500 容差恒 0 ⇒ 红
        lib = fresh_lib(); write(lib, "new501.dart", fill_lines(501))
        rc, data, _ = run_checker(lib, baseline, root / "p1.json")
        report("P1 新文件501", 1, rc, data)

        # P2 存量 511 vs 500：≤500 档容差 +10，511>510 ⇒ 红
        lib = fresh_lib(); write(lib, "fat500.dart", fill_lines(511))
        rc, data, _ = run_checker(lib, baseline, root / "p2.json")
        report("P2 存量511vs500", 1, rc, data)

        # P3 存量 4031 vs 4000：>500 档 1% 封顶 30，4031>4030 ⇒ 红
        lib = fresh_lib(); write(lib, "big4000.dart", fill_lines(4031))
        rc, data, _ = run_checker(lib, baseline, root / "p3.json")
        report("P3 存量4031vs4000", 1, rc, data)

        # P4 顶层 41 > 40 ⇒ 红
        lib = fresh_lib(); write(lib, "top40.dart", top_decls(41))
        rc, data, _ = run_checker(lib, baseline, root / "p4.json")
        report("P4 顶层41", 1, rc, data)

        # P5 新增 part：基线无登记的新 part 文件 ⇒ 红
        lib = fresh_lib()
        write(lib, "extra_host.dart", "part 'extra_member.dart';\nvar h = 0;\n")
        write(lib, "extra_member.dart", "part of 'extra_host.dart';\n")
        rc, data, _ = run_checker(lib, baseline, root / "p5.json")
        report("P5 新增part", 1, rc, data)

        # P6 生成物不进面：超大 .g.dart + .freezed.dart，不计 fileCount/命中
        lib = fresh_lib()
        write(lib, "database.g.dart", fill_lines(5000, "var g"))
        write(lib, "model.freezed.dart", fill_lines(1000, "var z"))
        rc, data, _ = run_checker(lib, baseline, root / "p6.json")
        gen_files = data.get("generatedExcluded", {}).get("files", [])
        leaked = [x["file"] for x in data.get("fileViolations", [])
                  if x["file"].endswith((".g.dart", ".freezed.dart"))]
        report("P6 生成物不进面", 0, rc, data,
               "genFiles=%s leaked=%s" % (gen_files, leaked))
        if leaked:
            failures.append("P6 生成物泄漏进 fileViolations：%s" % leaked)

        # P7 改写成 part：既有 plain_host.dart 消失，新 part 家族出现 ⇒ 判增 ⇒ 红
        lib = fresh_lib()
        remove(lib, "plain_host.dart")
        write(lib, "rewrite_host.dart", "part 'rewrite_member.dart';\nvar r = 0;\n")
        write(lib, "rewrite_member.dart", "part of 'rewrite_host.dart';\n")
        rc, data, _ = run_checker(lib, baseline, root / "p7.json")
        report("P7 改写成part必红", 1, rc, data)

        # EQUAL：树不变 ⇒ equal，绿
        lib = fresh_lib()
        rc, data, _ = run_checker(lib, baseline, root / "eq.json")
        report("EQUAL part等", 0, rc, data)
        if data.get("structural", {}).get("partRatcheting", {}).get("state") != "equal":
            failures.append("EQUAL 状态不是 equal")

        # REDUCED：基线 part 家族清偿消失 ⇒ reduced，绿
        lib = fresh_lib()
        remove(lib, "part_host.dart"); remove(lib, "part_member.dart")
        rc, data, _ = run_checker(lib, baseline, root / "red.json")
        report("REDUCED part减", 0, rc, data)
        if data.get("structural", {}).get("partRatcheting", {}).get("state") != "reduced":
            failures.append("REDUCED 状态不是 reduced")

    print("=" * 78)
    for r in results:
        print("  %-18s %-7s %-9s %-10s %-12s %-13s %s" % r)
    print("=" * 78)
    for f in failures:
        print("  [FAIL] %s" % f)
    print("" if failures else "全过：七组旧探针 + 两组新探针 + part 三态 ✓")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

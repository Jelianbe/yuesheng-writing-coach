#!/usr/bin/env python3
# ─────────────────────────────────────────────────────────────
# G0 失败项反推（scripts/lib/g0_derive.py · T-20261220-01 判据退化①）
#
# 【治什么】gate-run.sh 原先按「hits.jsonl 的字节行偏移窗口」取本轮新增行，
#   再从中反推 failed/degraded。**窗口本身不带身份**：同一工作区里另一轮 full
#   并发写 hits.jsonl 时，窗口里会混进对方的行 ⇒ 本轮 `failed_gates` 记成对方的
#   失败道（或相反，漏自己的失败道）。每行本来就有 `run` 字段，只是没人用。
#   本脚本按 `run == 本轮 GATE_RUN_ID` 过滤，窗口退化为「候选集」，身份由 run 定。
#
# 【输入】argv: <hits.jsonl> <起跑前行数> <本轮 run id> <仓库根>
# 【输出】三行 JSON（与旧内联实现逐字同形，gate-run.sh 用 mapfile 取三行）：
#   ① failed_gates   ② degraded_gates   ③ fail_archive
#   本轮命中 0 行 ⇒ 三行全 null（「读不到」是一等结论，不写 [] 冒充「无失败」）。
#
# 【--legacy-no-run-filter】只为**负控演练**保留：不带过滤 = 旧行为，用来证明
#   「旧实现会串台、新实现不会」。生产调用**永不**传这个开关（gate-run.sh 里没有它）。
# ─────────────────────────────────────────────────────────────
import json
import os
import sys


def main(argv):
    if len(argv) < 5:
        sys.stderr.write(
            "usage: g0_derive.py <hits.jsonl> <before_lines> <run_id> <root> "
            "[--legacy-no-run-filter]\n"
        )
        return 2
    hits, before, run_id, root = argv[1], int(argv[2]), argv[3], argv[4]
    legacy = any(a == "--legacy-no-run-filter" for a in argv[5:])

    rows = []
    try:
        with open(hits, encoding="utf-8") as fh:
            lines = fh.readlines()
        for line in lines[before:]:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except Exception:
                continue
    except Exception:
        rows = []

    if not legacy and run_id and run_id != "-":
        rows = [r for r in rows if r.get("run") == run_id]
    rows.sort(key=lambda r: r.get("seq", 0))

    failed, degraded = [], []
    for r in rows:
        k = r.get("key")
        if not k:
            continue
        res = r.get("result")
        if res == "FAIL":
            failed.append(k)
        elif res == "SKIP" and not bool(r.get("ondemand", False)):
            degraded.append(k)

    if not rows:
        print("null")
        print("null")
        print("null")
        return 0

    archive = None
    if not legacy and run_id and run_id != "-":
        rel = os.path.join("outputs", "gate", "fails", run_id)
        if os.path.isdir(os.path.join(root, rel)):
            archive = rel.replace(os.sep, "/")
    print(json.dumps(failed, ensure_ascii=False))
    print(json.dumps(degraded, ensure_ascii=False))
    print(json.dumps(archive, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

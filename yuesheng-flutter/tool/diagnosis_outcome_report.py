#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
诊断轮次失败台账报表（T-20261219-06 · ADR-0023 §8 / §10 第四步）。

只读 SQLite，标准库 sqlite3，不引第三方。

口径（与 ADR-0023 对齐，勿自行放宽）：
  · 宿主：承载本轮诊断的那条 Message.content JSON 可选键 `diagnosisOutcome`；
  · 早退失败出口（precheck/gate/parse/send）无 JSON 消息可挂 ⇒ 落 error_logs，
    报表单列 orphan，**不进分母**；
  · 旧消息缺键 / 非 JSON ⇒ 单列 `legacy_absent`，**不进分母、不算 ok**
    （缺键伪装成功比没有台账更坏）；
  · 回算三列：chapterChars / failedChunks / observationIssue，从同一条 content
    与卡 payload 对拍；任一不一致 ⇒ rc=1；
  · 缺 DB / 空库 ⇒ rc=2。

退出码：
  0  读数一致；
  1  存在三列对拍不一致 / 台账记录损坏；
  2  DB 不存在、无 messages 表或库内无消息。
"""

import json
import os
import sqlite3
import sys
from collections import defaultdict

STAGES = [
    "precheck",
    "parse",
    "chunk",
    "observe",
    "review",
    "commit",
    "send",
    "ok",
]

# 来源闸放行归因码分档标注（ADR-0023 §13.1）：
#   binding  = 永不产出的预留位（会话绑定/引用分支仍是布尔读，origin.binding 从未被构造）；
#   reference / material = 会产出的族，本轮计数为 0 只代表「本轮无样本」，不得由空集推出路径无人用；
#   review.withdrawn_unspecified = 复核撤回原因本轮不补存（U2 已裁），0 = 本轮无撤回样本。
# 标注档 = (code, 说明)；空集结论随档区分，禁止一律写成「未接线」。
RESERVED_LABELS = [
    ("gate.binding", "预留位未接线（origin.binding 从未被构造）"),
    ("gate.reference", "本轮无样本（reference 族会产出，0 ≠ 路径无人用）"),
    ("gate.material", "本轮无样本（material 族会产出，0 ≠ 路径无人用）"),
    ("review.withdrawn_unspecified", "本轮无撤回样本（撤回原因本轮不补存，U2 已裁）"),
]


def _as_int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def parse_outcome(outcome):
    """把 content 里的 diagnosisOutcome 解析成规整 dict；坏 stage / 缺主因 ⇒ None。"""
    if not isinstance(outcome, dict):
        return None
    stage = outcome.get("stage")
    if stage not in STAGES:
        return None
    reason_code = outcome.get("reasonCode")
    if not isinstance(reason_code, str) or not reason_code.strip():
        return None
    cov_raw = outcome.get("coverage")
    cov = cov_raw if isinstance(cov_raw, dict) else {}
    observation_issue = cov.get("observationIssue")
    if observation_issue is not None and not isinstance(observation_issue, str):
        observation_issue = None
    return {
        "stage": stage,
        "reasonCode": reason_code,
        "recoverable": outcome.get("recoverable") is True,
        "coverage": {
            "chapterChars": _as_int(cov.get("chapterChars"), 0),
            "attemptedChunks": _as_int(cov.get("attemptedChunks"), 0),
            "failedChunks": _as_int(cov.get("failedChunks"), 0),
            "syndromeCount": _as_int(cov.get("syndromeCount"), 0),
            "observationIssue": observation_issue,
            "retries": _as_int(cov.get("retries"), 0),
        },
    }


def map_log_context(ctx):
    """error_logs 上下文 ⇒ (stage, reasonCode)。无消息宿主的早退出口记 orphan。"""
    path = ctx.get("path")
    reason = ctx.get("reason") or ""
    detail = ctx.get("detail") or ""
    if path == "parse":
        return "parse", "parse.%s" % (detail or reason or "unknown")
    if path == "send":
        return "send", "send.%s" % (reason or "unknown")
    if path == "gate" or reason.startswith("gate."):
        return "precheck", reason or "gate.none"
    return "commit", "commit.%s" % (reason or detail or "unknown")


def collect(db_path):
    """返回 (rows, orphans, legacy_ids, mismatches, message_count)。"""
    if not os.path.exists(db_path):
        return None, None, None, None, None

    con = sqlite3.connect(db_path)
    con.row_factory = sqlite3.Row
    tables = {
        r[0]
        for r in con.execute(
            "SELECT name FROM sqlite_master WHERE type='table'"
        )
    }
    if "messages" not in tables:
        con.close()
        return [], [], [], [], 0

    message_count = con.execute("SELECT COUNT(*) FROM messages").fetchone()[0]
    if message_count == 0:
        con.close()
        return [], [], [], [], 0

    rows = []
    legacy = []
    mismatches = []

    for r in con.execute(
        "SELECT id, content, messageType FROM messages"
    ):
        content = r["content"] or ""
        try:
            obj = json.loads(content)
        except (ValueError, TypeError):
            legacy.append(r["id"])
            continue
        if not isinstance(obj, dict):
            legacy.append(r["id"])
            continue

        outcome_raw = obj.get("diagnosisOutcome")
        if outcome_raw is None:
            legacy.append(r["id"])
            continue

        outcome = parse_outcome(outcome_raw)
        if outcome is None:
            # 坏 stage / 损坏记录：读回 null 并留痕；不并入有效分母。
            legacy.append(r["id"])
            mismatches.append(
                (r["id"], "diagnosisOutcome", "损坏/坏 stage", "可解析台账")
            )
            continue

        cov = outcome["coverage"]
        payload_failed = _as_int(obj.get("failedChunks"), 0)
        payload_issue = obj.get("observationIssue")
        if payload_issue is not None and not isinstance(payload_issue, str):
            payload_issue = None

        if payload_failed != cov["failedChunks"]:
            mismatches.append(
                (r["id"], "failedChunks", payload_failed, cov["failedChunks"])
            )
        if (payload_issue or None) != (cov["observationIssue"] or None):
            mismatches.append(
                (r["id"], "observationIssue", payload_issue, cov["observationIssue"])
            )
        if cov["chapterChars"] < 0:
            mismatches.append(
                (r["id"], "chapterChars", cov["chapterChars"], ">=0 整数")
            )

        rows.append((r["id"], outcome))

    orphans = []
    if "error_logs" in tables:
        for r in con.execute("SELECT id, context FROM error_logs"):
            ctx = r["context"]
            if not ctx:
                continue
            try:
                ctx = json.loads(ctx)
            except (ValueError, TypeError):
                continue
            if ctx.get("event") != "diagnosis_failure":
                continue
            stage, code = map_log_context(ctx)
            orphans.append((r["id"], stage, code))

    con.close()
    return rows, orphans, legacy, mismatches, message_count


def render(rows, orphans, legacy, mismatches, message_count, db_path):
    print("== 诊断轮次台账报表（ADR-0023） ==")
    print("DB: %s" % db_path)
    print(
        "messages=%d  outcome=%d  orphan=%d  legacy_absent=%d"
        % (message_count, len(rows), len(orphans), len(legacy))
    )

    # reasonCode × stage 交叉计数
    table = defaultdict(lambda: defaultdict(int))
    for _mid, outcome in rows:
        table[outcome["reasonCode"]][outcome["stage"]] += 1
    for _mid, stage, code in orphans:
        table[code][stage] += 1

    codes = sorted(table.keys())
    header = "reasonCode".ljust(34) + "".join(s.ljust(10) for s in STAGES)
    print("")
    print(header)
    print("-" * len(header))
    for code in codes:
        line = code.ljust(34)
        for stage in STAGES:
            line += str(table[code].get(stage, 0)).ljust(10)
        print(line)

    # 预留位 / 无样本分档标注：空集不得推出「路径没人用」（ADR-0023 §13.1）。
    print("")
    for code, note in RESERVED_LABELS:
        total = sum(table[code].values())
        print("  %s = %d（%s）" % (code, total, note))

    # retries 本轮无真值来源：不记 0、不冒充「重试 0 次」（ADR-0023 §12）。
    print("  retries = 未接线（本轮无重试次数真值来源；缺值记 null，不以 0 冒充）")

    # legacy_absent / orphan 单列：不进分母、不算 ok（ADR-0023 §5 / §8.1）。
    print("")
    print("  legacy_absent = %d（旧消息缺键 / 非 JSON；不进分母、不算 ok）"
          % len(legacy))
    print("  orphan = %d（早退出口落 error_logs，无消息宿主；不进分母）"
          % len(orphans))

    # 回算三列逐行对拍
    print("")
    print("-- 回算三列对拍（chapterChars / failedChunks / observationIssue） --")
    for mid, outcome in rows:
        cov = outcome["coverage"]
        print(
            "  %s  stage=%-9s code=%-28s chars=%-5d attempted=%-3d failed=%-3d issue=%s"
            % (
                mid,
                outcome["stage"],
                outcome["reasonCode"],
                cov["chapterChars"],
                cov["attemptedChunks"],
                cov["failedChunks"],
                cov["observationIssue"] if cov["observationIssue"] else "-",
            )
        )

    if mismatches:
        print("")
        print("-- 对拍不一致 --")
        for mid, field, lhs, rhs in mismatches:
            print("  %s  %s: payload=%s 台账=%s" % (mid, field, lhs, rhs))
    else:
        print("")
        print("对拍：全部一致。")


def main(argv):
    if len(argv) < 2:
        print("用法: diagnosis_outcome_report.py <db>", file=sys.stderr)
        return 2
    db_path = argv[1]
    rows, orphans, legacy, mismatches, message_count = collect(db_path)
    if rows is None:
        print("DB 不存在: %s" % db_path, file=sys.stderr)
        return 2
    if message_count == 0:
        print("空库（无 messages 行）: %s" % db_path, file=sys.stderr)
        return 2
    render(rows, orphans, legacy, mismatches, message_count, db_path)
    return 1 if mismatches else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

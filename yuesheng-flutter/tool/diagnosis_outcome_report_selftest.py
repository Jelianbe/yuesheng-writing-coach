#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
diagnosis_outcome_report.py 自测夹具（T-20261219-06）。

两向覆盖：
  · 正常样本：计数 + 三列对拍一致 ⇒ rc=0；
  · 篡改样本：台账 coverage.failedChunks 与卡 payload.failedChunks 不一致 ⇒ rc=1；
  · 缺库 / 空库 ⇒ rc=2。

文件名不以 `_` 开头（`tool/_*` 被 `.gitignore` 排除）。
"""

import json
import os
import sqlite3
import subprocess
import sys
import tempfile

REPORT = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                      "diagnosis_outcome_report.py")

SCHEMA = """
CREATE TABLE messages (
  id TEXT PRIMARY KEY,
  sessionId TEXT,
  role TEXT,
  content TEXT,
  timestamp INTEGER,
  messageType TEXT,
  truncated INTEGER DEFAULT 0
);
CREATE TABLE error_logs (
  id TEXT PRIMARY KEY,
  level TEXT,
  category TEXT,
  message TEXT,
  context TEXT,
  createdAt INTEGER
);
"""


def _insert_message(con, mid, message_type, payload):
    con.execute(
        "INSERT INTO messages (id, role, content, messageType) VALUES (?, ?, ?, ?)",
        (mid, "system", json.dumps(payload, ensure_ascii=False), message_type),
    )


def _insert_log(con, lid, path, reason, detail=""):
    con.execute(
        "INSERT INTO error_logs (id, level, category, message, context) "
        "VALUES (?, ?, ?, ?, ?)",
        (
            lid,
            "warn",
            "diagnosis",
            "selftest",
            json.dumps(
                {
                    "event": "diagnosis_failure",
                    "stage": "diagnosis",
                    "path": path,
                    "reason": reason,
                    "detail": detail,
                },
                ensure_ascii=False,
            ),
        ),
    )


def build_db(db_path, tamper_failed_chunks=False):
    con = sqlite3.connect(db_path)
    con.executescript(SCHEMA)

    # M1：成功轮（stage=ok）
    _insert_message(
        con,
        "m1",
        "diagnosis_summary",
        {
            "diagnosisId": "m1",
            "failedChunks": 0,
            "observationIssue": None,
            "diagnosisOutcome": {
                "stage": "ok",
                "reasonCode": "ok",
                "recoverable": True,
                "coverage": {
                    "chapterChars": 2499,
                    "attemptedChunks": 6,
                    "failedChunks": 0,
                    "syndromeCount": 3,
                    "observationIssue": None,
                    "retries": 0,
                },
                "v": 1,
            },
        },
    )

    # M2：分块部分失败（stage=chunk）
    m2_failed = 9 if tamper_failed_chunks else 2
    _insert_message(
        con,
        "m2",
        "diagnosis_summary",
        {
            "diagnosisId": "m2",
            "failedChunks": 2,
            "observationIssue": None,
            "diagnosisOutcome": {
                "stage": "chunk",
                "reasonCode": "chunk.chunk_json_invalid",
                "recoverable": True,
                "coverage": {
                    "chapterChars": 2499,
                    "attemptedChunks": 6,
                    "failedChunks": m2_failed,
                    "syndromeCount": 1,
                    "observationIssue": None,
                    "retries": 0,
                },
                "v": 1,
            },
        },
    )

    # M3：旧消息缺键 ⇒ legacy_absent
    _insert_message(con, "m3", "diagnosis_result", {"conclusion": "旧格式"})

    # 早退出口 orphan 行
    _insert_log(con, "e1", "parse", "", detail="notes_missing")
    _insert_log(con, "e2", "send", "llm_timeout")
    _insert_log(con, "e3", "gate", "gate.none")

    con.commit()
    con.close()


def run_report(db_path):
    proc = subprocess.run(
        [sys.executable, REPORT, db_path],
        capture_output=True,
        text=True,
    )
    return proc.returncode, proc.stdout, proc.stderr


def main():
    failures = []

    with tempfile.TemporaryDirectory() as tmp:
        # 1) 正常样本 ⇒ rc=0，outcome=2 / orphan=3 / legacy=1
        good = os.path.join(tmp, "good.db")
        build_db(good, tamper_failed_chunks=False)
        rc, out, err = run_report(good)
        if rc != 0:
            failures.append("正常样本应 rc=0，实际 rc=%d；stderr=%s" % (rc, err))
        if "outcome=2" not in out or "orphan=3" not in out or "legacy_absent=1" not in out:
            failures.append("正常样本计数不符：\n%s" % out)

        # 2) 篡改 failedChunks ⇒ rc=1
        bad = os.path.join(tmp, "bad.db")
        build_db(bad, tamper_failed_chunks=True)
        rc, out, err = run_report(bad)
        if rc != 1:
            failures.append("篡改样本应 rc=1，实际 rc=%d；stderr=%s" % (rc, err))
        if "failedChunks" not in out:
            failures.append("篡改样本未报 failedChunks 不一致：\n%s" % out)

        # 3) 缺库 ⇒ rc=2
        missing = os.path.join(tmp, "missing.db")
        rc, _, err = run_report(missing)
        if rc != 2:
            failures.append("缺库应 rc=2，实际 rc=%d" % rc)

        # 4) 空库 ⇒ rc=2
        empty = os.path.join(tmp, "empty.db")
        con = sqlite3.connect(empty)
        con.executescript(SCHEMA)
        con.commit()
        con.close()
        rc, _, err = run_report(empty)
        if rc != 2:
            failures.append("空库应 rc=2，实际 rc=%d" % rc)

    if failures:
        print("SELFTEST FAIL")
        for f in failures:
            print(" - %s" % f)
        return 1
    print("SELFTEST OK：正常 rc=0 / 篡改 rc=1 / 缺库 rc=2 / 空库 rc=2")
    return 0


if __name__ == "__main__":
    sys.exit(main())

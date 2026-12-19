#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
跨章症候复发报表（探针 A · 探针 B · 复发统计）。

只读 SQLite，Python 3 标准库 sqlite3，不引第三方；以 file:...?mode=ro 只读打开，
不写库、不跑迁移、不触 lib/** 与 test/**。

口径（与 lib/services/manuscript_scope.dart / message_injector_observation.dart 对齐，
不得自行放宽）：
  1) 书级会话并集复刻 collectManuscriptSessionIds 三条来源取并集去重：
       ① session_reference.ref_type='manuscript' and ref_id=manuscriptId
       ② session_reference.ref_type='chapter'  and ref_id ∈ 本书 chapters.id
       ③ sessions.manuscript_id=manuscriptId
     不得只用 sessions.manuscript_id 单条件。
  2) 章归属：target_ref_type='chapter' 且 target_ref_id 非空，且 target_ref_id 在
     chapters 表存在 ⇒ chapters.sort_order（口径同 message_injector_observation.dart:203-214）。
  3) 症候集合一律用 raw_syndrome_ids（JSON 数组，NO_OP 过滤前的原始 id）；
     不得用 syndromes（会系统性低估复发）。raw_syndrome_ids 为 NULL/空/[] ⇒
     legacy_absent，单列、不进分母。
  4) status='replaced' 的行不进分母（同章重跑），单独计数打印「被替换行数」。
  5) 复发定义：不同章各出现 ≥1 次；同章内多行（非 replaced）另计「同章重跑」列。
  6) 章号 = chapters.sort_order + 1（1 基）；报表首部写明口径，表内同时给出 sort_order 列表。
  7) 覆盖度声明（H-1：局部不冒充整体）：首行给「已诊断章 X / 非归档章总数 Y」，
     Y 取 chapters.status != 'archived' 的章数。

退出码：
  0  正常出报表；
  1  口径自检不一致：可归章行中 target_ref_id 在 chapters 解析不到的悬空引用 > 0，
     或 raw_syndrome_ids 非 NULL 但不能解析成 JSON 数组的行数 > 0；
  2  缺库 / 无 diagnosis_results 表 / 库内 0 条诊断行；
  3  归章率未过阈值（默认 0.80，--min-chapter-attribution 可调），不出复发结论。

自测：python cross_chapter_recurrence_report.py --selftest
（夹具库在 tempfile 中临时创建，不落仓库；全绿打印 SELFTEST OK 并 rc=0，
 否则打印失败明细并 rc=1。）
"""

import io
import json
import os
import sqlite3
import sys
import tempfile
from collections import defaultdict

DEFAULT_MIN_ATTR = 0.80


# ─────────────────────────────────────────────────────────────
# 基础装载
# ─────────────────────────────────────────────────────────────

def _open_ro(db_path):
    return sqlite3.connect("file:" + db_path + "?mode=ro", uri=True)


def _table_exists(con, name):
    return con.execute(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (name,)
    ).fetchone() is not None


def _load_meta(con):
    """装载章节 / 会话缓存 / 引用 / 作品，回算书级会话并集（三来源）。"""
    chapter = {}
    chapter_by_ms = defaultdict(set)
    if _table_exists(con, "chapters"):
        for r in con.execute(
            "SELECT id, manuscript_id, sort_order, status FROM chapters"
        ):
            cid, msid, sort_order, status = r[0], r[1], r[2], r[3]
            chapter[cid] = {
                "manuscript_id": msid,
                "sort_order": sort_order,
                "status": status,
            }
            chapter_by_ms[msid].add(cid)

    session_ms = {}
    if _table_exists(con, "sessions"):
        for r in con.execute("SELECT id, manuscript_id FROM sessions"):
            session_ms[r[0]] = r[1]

    refs = []
    if _table_exists(con, "session_reference"):
        for r in con.execute(
            "SELECT session_id, ref_type, ref_id FROM session_reference"
        ):
            refs.append((r[0], r[1], r[2]))

    ms_title = {}
    if _table_exists(con, "manuscripts"):
        for r in con.execute("SELECT id, title FROM manuscripts"):
            ms_title[r[0]] = r[1]

    ms_ids = set(chapter_by_ms) | set(session_ms.values()) | set(ms_title)
    book_sessions = defaultdict(set)
    for ms in ms_ids:
        sset = set()
        for sid, rt, rid in refs:
            if rt == "manuscript" and rid == ms:
                sset.add(sid)
            elif rt == "chapter" and rid in chapter_by_ms.get(ms, set()):
                sset.add(sid)
        for sid, msid in session_ms.items():
            if msid == ms:
                sset.add(sid)
        book_sessions[ms] = sset

    session_book = {}
    for ms, sset in book_sessions.items():
        for sid in sset:
            session_book[sid] = ms

    return {
        "chapter": chapter,
        "chapter_by_ms": chapter_by_ms,
        "session_ms": session_ms,
        "book_sessions": book_sessions,
        "session_book": session_book,
        "ms_title": ms_title,
    }


def _load_diagnosis(con):
    if not _table_exists(con, "diagnosis_results"):
        return None
    rows = []
    for r in con.execute(
        "SELECT id, session_id, target_ref_type, target_ref_id, status, "
        "raw_syndrome_ids FROM diagnosis_results"
    ):
        rows.append({
            "id": r[0],
            "session_id": r[1],
            "target_ref_type": r[2],
            "target_ref_id": r[3],
            "status": r[4],
            "raw": r[5],
        })
    return rows


def _parse_raw_ids(raw):
    """返回 (ids, legacy_absent, bad_json)。

    legacy_absent: NULL / 空串 / []，单列不进分母；
    bad_json: 非空但解析失败或不是数组 ⇒ 口径自检不一致。
    """
    if raw is None:
        return [], True, False
    if isinstance(raw, str) and raw.strip() == "":
        return [], True, False
    try:
        obj = json.loads(raw)
    except (ValueError, TypeError):
        return [], False, True
    if not isinstance(obj, list):
        return [], False, True
    ids = [str(x) for x in obj if x is not None]
    if not ids:
        return [], True, False
    return ids, False, False


# ─────────────────────────────────────────────────────────────
# 分析
# ─────────────────────────────────────────────────────────────

def analyze(db_path, min_attr):
    if not os.path.exists(db_path):
        return {"rc": 2, "message": "DB 不存在: %s" % db_path}

    con = _open_ro(db_path)
    if not _table_exists(con, "diagnosis_results"):
        con.close()
        return {"rc": 2, "message": "无 diagnosis_results 表: %s" % db_path}

    total_rows = con.execute("SELECT COUNT(*) FROM diagnosis_results").fetchone()[0]
    if total_rows == 0:
        con.close()
        return {"rc": 2, "message": "空库（diagnosis_results 0 行）: %s" % db_path}

    meta = _load_meta(con)
    rows = _load_diagnosis(con)

    chapter_map = meta["chapter"]
    session_book = meta["session_book"]

    replaced_rows = 0
    legacy_rows = 0
    dangling = []          # chapter 引用但 chapters 解析不到
    bad_json = []          # raw_syndrome_ids 非空但非 JSON 数组
    attributable = 0       # 非 replaced 且 chapter 可解析
    book_diagnosed_chapters = defaultdict(set)   # ms -> {sort_order}
    global_diagnosed = set()
    # recur[book][syndrome][sort_order] = 非 replaced 行数
    recur = defaultdict(lambda: defaultdict(lambda: defaultdict(int)))

    for row in rows:
        is_replaced = row["status"] == "replaced"
        if is_replaced:
            replaced_rows += 1

        ids, legacy, bad = _parse_raw_ids(row["raw"])
        if legacy:
            legacy_rows += 1
        if bad:
            bad_json.append(row["id"])

        ref_type = row["target_ref_type"]
        ref_id = row["target_ref_id"]
        ref_id_nonempty = ref_id is not None and str(ref_id).strip() != ""

        sort_order = None
        if ref_type == "chapter":
            if ref_id_nonempty and ref_id in chapter_map:
                sort_order = chapter_map[ref_id]["sort_order"]
            elif ref_id_nonempty:
                dangling.append(row["id"])

        book = session_book.get(row["session_id"])

        if is_replaced:
            continue
        if sort_order is None:
            continue

        attributable += 1
        if book is not None:
            book_diagnosed_chapters[book].add(sort_order)
        global_diagnosed.add(sort_order)
        for sid in ids:
            recur[book][sid][sort_order] += 1

    valid_rows = total_rows - replaced_rows
    attr_rate = (attributable / valid_rows) if valid_rows > 0 else 0.0

    # ── 探针 B：档案存量（只数原始事实，不重放任何检测规则） ──
    fact = _probe_facts(con, meta)

    # 诊断可用率：|已诊断章 ∩ 有 fact 章| / |已诊断章|
    availability = {}
    for book, diagnosed in book_diagnosed_chapters.items():
        fact_chs = fact["character_chapters"].get(book, set()) | \
                   fact["event_chapters"].get(book, set())
        if diagnosed:
            inter = diagnosed & fact_chs
            availability[book] = {
                "diagnosed": len(diagnosed),
                "fact": len(fact_chs),
                "inter": len(inter),
                "rate": len(inter) / len(diagnosed),
            }
        else:
            availability[book] = {"diagnosed": 0, "fact": len(fact_chs),
                                  "inter": 0, "rate": None}

    non_archived = sum(1 for c in chapter_map.values() if c["status"] != "archived")
    involved_books = {b for b, s in book_diagnosed_chapters.items() if s}

    con.close()

    selfcheck_bad = len(dangling) > 0 or len(bad_json) > 0
    if selfcheck_bad:
        rc = 1
    elif attr_rate < min_attr:
        rc = 3
    else:
        rc = 0

    return {
        "rc": rc,
        "db_path": db_path,
        "min_attr": min_attr,
        "total_rows": total_rows,
        "replaced_rows": replaced_rows,
        "valid_rows": valid_rows,
        "attributable": attributable,
        "attr_rate": attr_rate,
        "legacy_rows": legacy_rows,
        "dangling": dangling,
        "bad_json": bad_json,
        "involved_books": len(involved_books),
        "global_diagnosed": global_diagnosed,
        "non_archived": non_archived,
        "fact": fact,
        "availability": availability,
        "recur": recur,
        "book_sessions": meta["book_sessions"],
        "ms_title": meta["ms_title"],
        "chapter_by_ms": meta["chapter_by_ms"],
        "chapter": chapter_map,
    }


def _probe_facts(con, meta):
    fact = {
        "character_chapters": defaultdict(set),
        "character_count": defaultdict(int),
        "event_chapters": defaultdict(set),
        "event_total": defaultdict(int),
        "event_stale": defaultdict(int),
        "event_orders": defaultdict(list),
        "subplot_count": defaultdict(int),
        "subplot_unresolved": defaultdict(list),
        "world_count": defaultdict(int),
    }

    if _table_exists(con, "character_fact"):
        for r in con.execute(
            "SELECT manuscript_id, first_seen_chapter FROM character_fact"
        ):
            ms, ch = r[0], r[1]
            fact["character_count"][ms] += 1
            if ch is not None:
                fact["character_chapters"][ms].add(ch)

    if _table_exists(con, "event_fact"):
        for r in con.execute(
            "SELECT manuscript_id, chapter, chapter_sort_order, stale "
            "FROM event_fact"
        ):
            ms, chapter, ch_order, stale = r[0], r[1], r[2], r[3]
            fact["event_total"][ms] += 1
            if stale is not None and stale != 0:
                fact["event_stale"][ms] += 1
            order = ch_order if ch_order is not None else chapter
            if order is not None:
                fact["event_chapters"][ms].add(order)
                fact["event_orders"][ms].append(order)

    if _table_exists(con, "subplot_fact"):
        for r in con.execute(
            "SELECT manuscript_id, introduced_chapter_sort_order, "
            "resolved_chapter_sort_order FROM subplot_fact"
        ):
            ms, intro, resolved = r[0], r[1], r[2]
            fact["subplot_count"][ms] += 1
            if resolved is None:
                fact["subplot_unresolved"][ms].append(
                    {"introduced": intro, "resolved": None}
                )

    if _table_exists(con, "world_fact"):
        for r in con.execute("SELECT manuscript_id FROM world_fact"):
            fact["world_count"][r[0]] += 1

    # 每本书 event 覆盖章序范围与最大连续缺口
    event_range = {}
    for ms, orders in fact["event_orders"].items():
        orders_sorted = sorted(set(orders))
        if not orders_sorted:
            event_range[ms] = {"min": None, "max": None, "max_gap": None,
                               "gaps": []}
            continue
        gaps = [orders_sorted[i + 1] - orders_sorted[i]
                for i in range(len(orders_sorted) - 1)]
        event_range[ms] = {
            "min": orders_sorted[0],
            "max": orders_sorted[-1],
            "max_gap": max(gaps) if gaps else 0,
            "gaps": gaps,
        }
    fact["event_range"] = event_range
    return fact


# ─────────────────────────────────────────────────────────────
# 渲染
# ─────────────────────────────────────────────────────────────

def _fmt_pct(x):
    return "%.1f%%" % (x * 100.0)


def render(res):
    print("== 跨章症候复发报表 ==")
    print("DB: %s" % res["db_path"])
    print("章号口径：章号 = chapters.sort_order + 1（1 基）；表内同时给出 sort_order 列表。")
    print("覆盖度声明（H-1）：已诊断章 %d / 非归档章总数 %d"
          % (len(res["global_diagnosed"]), res["non_archived"]))

    print("")
    print("-- 探针 A · 归章率 --")
    print("总诊断行: %d" % res["total_rows"])
    print("被替换行数（status=replaced，不进分母）: %d" % res["replaced_rows"])
    print("有效行（非 replaced）: %d" % res["valid_rows"])
    print("可归章行（chapter 可解析）: %d" % res["attributable"])
    print("归章率: %s" % _fmt_pct(res["attr_rate"]))
    print("涉及作品数: %d" % res["involved_books"])
    print("legacy_absent（raw_syndrome_ids 空/NULL/[]，单列不进分母）: %d"
          % res["legacy_rows"])
    print("悬空 chapter 引用（chapters 解析不到）: %d" % len(res["dangling"]))
    if res["dangling"]:
        for rid in res["dangling"]:
            print("  悬空: %s" % rid)
    print("raw_syndrome_ids 非 JSON 数组行: %d" % len(res["bad_json"]))
    for rid in res["bad_json"]:
        print("  坏 JSON: %s" % rid)

    print("")
    print("-- 探针 B · 档案存量（原始事实，不重放检测规则） --")
    fact = res["fact"]
    books = sorted(res["ms_title"].keys(),
                   key=lambda b: res["ms_title"].get(b) or b)
    for ms in books:
        title = res["ms_title"].get(ms) or ms
        chs = res["chapter_by_ms"].get(ms, set())
        n_chapters = len(chs)
        ch_chs = sorted(fact["character_chapters"].get(ms, set()))
        ev_chs = sorted(fact["event_chapters"].get(ms, set()))
        ev_total = fact["event_total"].get(ms, 0)
        ev_stale = fact["event_stale"].get(ms, 0)
        rng = fact["event_range"].get(ms, {"min": None, "max": None,
                                          "max_gap": None, "gaps": []})
        avail = res["availability"].get(ms, {"diagnosed": 0, "fact": 0,
                                             "inter": 0, "rate": None})
        print("")
        print("  书: %s (%s)" % (title, ms))
        print("    总章数: %d" % n_chapters)
        print("    有 character_fact 的章数: %d（章序 %s）"
              % (len(ch_chs), ch_chs if ch_chs else "[]"))
        print("    有 event_fact 的章数: %d（章序 %s）"
              % (len(ev_chs), ev_chs if ev_chs else "[]"))
        print("    subplot_fact 条数: %d；world_fact 条数: %d"
              % (fact["subplot_count"].get(ms, 0),
                 fact["world_count"].get(ms, 0)))
        if ev_total > 0:
            print("    event_fact stale≠0 占比: %d/%d（%s）"
                  % (ev_stale, ev_total, _fmt_pct(ev_stale / ev_total)))
        else:
            print("    event_fact stale≠0 占比: 无 event_fact 行")
        if rng["min"] is not None:
            print("    event_fact 覆盖 sort_order 范围: %s..%s；最大连续缺口(章序差): %s；缺口明细: %s"
                  % (rng["min"], rng["max"], rng["max_gap"], rng["gaps"]))
        else:
            print("    event_fact 覆盖 sort_order 范围: 无覆盖")
        if avail["diagnosed"] > 0:
            print("    诊断可用率: |已诊断章 ∩ fact 章| / |已诊断章| = %d/%d（%s）"
                  % (avail["inter"], avail["diagnosed"],
                     _fmt_pct(avail["rate"])))
        else:
            print("    诊断可用率: 已诊断章集合为空（N/A）")
        # subplot 未收束：只报原始差，不判阈值
        unresolved = fact["subplot_unresolved"].get(ms, [])
        latest = None
        for cid in chs:
            so = res["chapter"][cid]["sort_order"]
            if so is not None and (latest is None or so > latest):
                latest = so
        print("    subplot_fact 未收束条数: %d" % len(unresolved))
        for item in unresolved:
            intro = item["introduced"]
            if latest is not None and intro is not None:
                diff = latest - intro
                print("      未收束: 引入章序=%s；最新章序=%s；原始差(最新-引入)=%s"
                      % (intro, latest, diff))
            else:
                print("      未收束: 引入章序=%s；最新章序=%s；原始差=N/A"
                      % (intro, latest))

    if res["rc"] == 3:
        print("")
        print("[NEED-TARGETREF] 归章率未过阈值（%s < %s），不产出复发结论。"
              % (_fmt_pct(res["attr_rate"]), _fmt_pct(res["min_attr"])))
        return

    print("")
    print("-- 跨章复发统计 --")
    for ms in books:
        title = res["ms_title"].get(ms) or ms
        book_recur = res["recur"].get(ms, {})
        print("")
        print("  书: %s (%s)" % (title, ms))
        if not book_recur:
            print("    （无有效诊断症候）")
            continue
        summary = []
        for sid, ch_map in book_recur.items():
            orders = sorted(ch_map.keys())
            rerun = sum(max(cnt - 1, 0) for cnt in ch_map.values())
            summary.append({
                "sid": sid,
                "chapters": orders,
                "chapter_nums": [so + 1 for so in orders],
                "rerun": rerun,
            })
        summary.sort(key=lambda s: (-len(s["chapters"]), s["sid"]))

        print("    | 症候 | 涉及章数 | 章号列表（1 基） | sort_order 列表 | 同章重跑行数 |")
        print("    | --- | --- | --- | --- | --- |")
        for s in summary:
            nums = s["chapter_nums"]
            chap_label = "%d 章（%s）" % (len(nums), ",".join(str(n) for n in nums))
            print("    | %s | %d | %s | %s | %d |"
                  % (s["sid"], len(s["chapters"]), chap_label,
                     s["chapters"], s["rerun"]))


# ─────────────────────────────────────────────────────────────
# 自测（--selftest，夹具库在 tempfile，不落仓库）
# ─────────────────────────────────────────────────────────────

def _fixture_db(path, scenario):
    """建夹具库。

    scenario:
      baseline  5 章，P019 落在章号 1/3/5（sort_order 0/2/4），其余两章不含；
      replaced  同 baseline，章号 3 那行 status='replaced'；
      low_attr  把章号 1/3/5 三行 target_ref_id 置空，归章率低于阈值；
      empty     只建表，无诊断行；
    """
    con = sqlite3.connect(path)
    con.executescript(
        """
        CREATE TABLE manuscripts (id TEXT, title TEXT);
        CREATE TABLE chapters (id TEXT, manuscript_id TEXT, sort_order INTEGER, status TEXT);
        CREATE TABLE sessions (id TEXT, manuscript_id TEXT, chapter_id TEXT);
        CREATE TABLE session_reference (id TEXT, session_id TEXT, ref_type TEXT, ref_id TEXT);
        CREATE TABLE diagnosis_results (
            id TEXT, session_id TEXT, message_id TEXT, syndromes TEXT,
            target_ref_type TEXT, target_ref_id TEXT, timestamp INTEGER,
            status TEXT, raw_syndrome_ids TEXT
        );
        CREATE TABLE character_fact (manuscript_id TEXT, first_seen_chapter INTEGER, assertions TEXT);
        CREATE TABLE event_fact (manuscript_id TEXT, chapter INTEGER, chapter_sort_order INTEGER, stale INTEGER);
        CREATE TABLE subplot_fact (manuscript_id TEXT, introduced_chapter_sort_order INTEGER,
                                   resolved_chapter_sort_order INTEGER, resolved_at TEXT);
        CREATE TABLE world_fact (manuscript_id TEXT, first_seen_chapter INTEGER, assertions TEXT);
        """
    )
    con.execute("INSERT INTO manuscripts VALUES ('ms1', '自测书')")
    for so in range(5):
        con.execute(
            "INSERT INTO chapters VALUES (?, 'ms1', ?, 'draft')",
            ("ch%d" % so, so),
        )
    con.execute("INSERT INTO sessions VALUES ('sid1', 'ms1', 'ch0')")
    con.execute("INSERT INTO session_reference VALUES ('r1', 'sid1', 'manuscript', 'ms1')")
    con.execute("INSERT INTO session_reference VALUES ('r2', 'sid1', 'chapter', 'ch0')")

    if scenario == "empty":
        con.commit()
        con.close()
        return

    # 章号 1/3/5（sort_order 0/2/4）含 P019；章号 2/4（sort_order 1/3）不含
    plan = [
        ("d0", 0, ["P019"]),
        ("d1", 1, ["P001"]),
        ("d2", 2, ["P019"]),
        ("d3", 3, ["P002"]),
        ("d4", 4, ["P019"]),
    ]
    for rid, so, ids in plan:
        ref_id = "ch%d" % so
        status = "confirmed"
        if scenario == "replaced" and rid == "d2":
            status = "replaced"
        if scenario == "low_attr" and rid in ("d0", "d2", "d4"):
            ref_id = ""
        con.execute(
            "INSERT INTO diagnosis_results VALUES (?, 'sid1', 'm1', '', 'chapter', ?, "
            "1700000000, ?, ?)",
            (rid, ref_id, status, json.dumps(ids, ensure_ascii=False)),
        )
    con.commit()
    con.close()


def _run_main_capture(argv):
    """在进程内跑 main，捕获 stdout，返回 (rc, text)。"""
    old_stdout = sys.stdout
    buf = io.StringIO()
    sys.stdout = buf
    try:
        rc = main(argv)
    finally:
        sys.stdout = old_stdout
    return rc, buf.getvalue()


def run_selftest():
    failures = []
    tmp = tempfile.mkdtemp(prefix="cross_chapter_selftest_")

    # 1) baseline：P019 涉及 3 章，章号列表 3 章（1,3,5）
    p1 = os.path.join(tmp, "baseline.db")
    _fixture_db(p1, "baseline")
    rc1, out1 = _run_main_capture(["prog", p1])
    if rc1 != 0:
        failures.append("baseline rc=%d（期望 0）\n%s" % (rc1, out1))
    if "P019" not in out1:
        failures.append("baseline 输出缺 P019")
    if "3 章（1,3,5）" not in out1:
        failures.append("baseline 章号列表未渲染为「3 章（1,3,5）」\n%s" % out1)

    # 2) replaced：章号 3 那行被替换 ⇒ 降为 2 章（1,5）
    p2 = os.path.join(tmp, "replaced.db")
    _fixture_db(p2, "replaced")
    rc2, out2 = _run_main_capture(["prog", p2])
    if rc2 != 0:
        failures.append("replaced rc=%d（期望 0）\n%s" % (rc2, out2))
    if "2 章（1,5）" not in out2:
        failures.append("replaced 后未降为「2 章（1,5）」\n%s" % out2)
    if "3 章（1,3,5）" in out2:
        failures.append("replaced 后仍残留「3 章（1,3,5）」")
    if "被替换行数（status=replaced，不进分母）: 1" not in out2:
        failures.append("replaced 未单列被替换行数=1\n%s" % out2)

    # 3) low_attr：归章率低于阈值 ⇒ rc=3，且无复发表
    p3 = os.path.join(tmp, "low_attr.db")
    _fixture_db(p3, "low_attr")
    rc3, out3 = _run_main_capture(["prog", p3])
    if rc3 != 3:
        failures.append("low_attr rc=%d（期望 3）\n%s" % (rc3, out3))
    if "[NEED-TARGETREF]" not in out3:
        failures.append("low_attr 缺 [NEED-TARGETREF] 标记")
    if "-- 跨章复发统计 --" in out3:
        failures.append("low_attr 仍产出复发表\n%s" % out3)

    # 4) 缺库 ⇒ rc=2
    p4 = os.path.join(tmp, "missing.db")
    rc4, out4 = _run_main_capture(["prog", p4])
    if rc4 != 2:
        failures.append("missing rc=%d（期望 2）\n%s" % (rc4, out4))

    # 5) 空库（建表无诊断行）⇒ rc=2
    p5 = os.path.join(tmp, "empty.db")
    _fixture_db(p5, "empty")
    rc5, out5 = _run_main_capture(["prog", p5])
    if rc5 != 2:
        failures.append("empty rc=%d（期望 2）\n%s" % (rc5, out5))

    if failures:
        print("SELFTEST FAIL")
        for f in failures:
            print(" - %s" % f)
        return 1
    print("SELFTEST OK")
    return 0


def main(argv):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except (AttributeError, ValueError):
        pass

    args = list(argv[1:])
    if "--selftest" in args:
        return run_selftest()

    db_path = None
    min_attr = DEFAULT_MIN_ATTR
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--min-chapter-attribution":
            i += 1
            if i < len(args):
                try:
                    min_attr = float(args[i])
                except ValueError:
                    print("--min-chapter-attribution 需要数值", file=sys.stderr)
                    return 2
        else:
            db_path = a
        i += 1

    if db_path is None:
        print("用法: cross_chapter_recurrence_report.py "
              "[--min-chapter-attribution 0.80] <db>", file=sys.stderr)
        return 2

    res = analyze(db_path, min_attr)
    if res["rc"] == 2:
        print(res["message"], file=sys.stderr)
        return 2
    render(res)
    return res["rc"]


if __name__ == "__main__":
    sys.exit(main(sys.argv))

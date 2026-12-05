# -*- coding: utf-8 -*-
"""用 subprocess 二进制安全地拉模拟器 DB（主库 + WAL）。"""
import subprocess, os, sqlite3

adb = os.path.join(os.environ["LOCALAPPDATA"], "Android", "Sdk", "platform-tools", "adb.exe")
tmp = os.environ["TEMP"]
db_local = os.path.join(tmp, "yuesheng_probe.db")
wal_local = os.path.join(tmp, "yuesheng_probe.db-wal")

for remote, local in (("app_flutter/yuesheng.db", db_local), ("app_flutter/yuesheng.db-wal", wal_local)):
    with open(local, "wb") as f:
        subprocess.run([adb, "exec-out", "run-as", "com.yuesheng.writingcoach", "cat", remote], stdout=f, check=True)
    print(local, os.path.getsize(local))

con = sqlite3.connect(db_local)
cur = con.cursor()
tabs = [r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()]
print("tables:", len(tabs))
for t in tabs:
    if "account" in t.lower():
        cols = [d[1] for d in cur.execute(f"PRAGMA table_info({t})").fetchall()]
        print(f"\n[{t}] cols:", cols)
        rows = cur.execute(f"SELECT * FROM {t}").fetchall()
        for r in rows:
            safe = []
            for x in r:
                s = str(x)
                if any(k in s for k in ("sk-", "key=", "Bearer", "api")):
                    safe.append("<RED:" + str(len(s)) + ">")
                else:
                    safe.append(s[:70])
            print("  row:", tuple(safe))
    if "error" in t.lower():
        cols = [d[1] for d in cur.execute(f"PRAGMA table_info({t})").fetchall()]
        print(f"\n[{t}] cols:", cols)
        n = cur.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0]
        print("  count:", n)
con.close()

# -*- coding: utf-8 -*-
"""轮询设备 DB：等待 api 埋点新增（响应完成）。"""
import subprocess, os, time, sys

ADB = os.path.join(os.environ["LOCALAPPDATA"], "Android", "Sdk", "platform-tools", "adb.exe")

def q(sql):
    q2 = sql.replace("'", '"')
    r = subprocess.run([ADB, "shell", f"run-as com.yuesheng.writingcoach sqlite3 app_flutter/yuesheng.db '{q2}'"],
                       capture_output=True, text=True)
    return r.stdout.strip()

base_api = int(sys.argv[1]) if len(sys.argv) > 1 else None
timeout = int(sys.argv[2]) if len(sys.argv) > 2 else 240
start = time.time()
while time.time() - start < timeout:
    api = q("SELECT COUNT(*) FROM error_logs WHERE category = 'api';")
    diag = q("SELECT COUNT(*) FROM diagnosis_results;")
    print(f"{time.strftime('%H:%M:%S')} api={api} diag={diag}", flush=True)
    if base_api is not None and api and int(api) > base_api:
        print("NEW CALL DETECTED")
        break
    time.sleep(8)
print("done")

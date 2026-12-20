#!/usr/bin/env python3
# ─────────────────────────────────────────────────────────────
# 锁判据用的进程探针（scripts/lib/proc_probe.py · T-20261220-01 判据退化②）
#
# 【为什么需要它】
#   锁（outputs/gate/.lock.d）原判据只有 `kill -0 <pid>`：持锁进程被强杀后 pid
#   立即消失 ⇒ 判「陈旧」⇒ 自愈删锁；但它的子进程（`flutter test` 起的
#   `flutter_tester` / `dart`）仍在跑 ⇒ 新一轮与旧子进程并发写
#   coverage/lcov.info 与测试快照。2026-12-19 `-18` 那轮 3 次假红即此类。
#
# 【为什么两种模式都要】
#   父进程被强杀后，子进程被系统**重新挂**走，ppid 链当场断掉 ⇒ 只看
#   「pid 的后代」会漏判。所以：
#     alive  → 走进程树（Linux /proc 的 ppid 链；Windows 的 ParentProcessId）
#     match  → 走命令行文本（父死子活时唯一还留着的证据：`--packages=<项目>/
#              .dart_tool/package_config.json` 这类绝对路径参数）
#   调用方两个都查，任一命中即判「仍有人跑」。
#
# 【pid 空间】（本脚本**不做**翻译，由 bash 调用方负责）
#   `alive <pid>` 里的 pid 必须是**本平台进程表里的 pid**：
#     · Linux：就是 /proc 的 pid（bash 的 `$$` 同空间，直接用）
#     · Windows（git-bash）：进程表是 Windows 空间，而 bash 的 `$$` 是 msys 空间
#       ⇒ 调用方先用 `cat /proc/<msys-pid>/winpid` 换算（本机实测可读）。
#       注意 python 是原生 Windows 程序，**读不到** msys 的 /proc，
#       所以换算只能放在 bash 侧，不能放进这里（放进来会静默 rc=1 = 误判已死）。
#
# 【退出码】（调用方必须区分，尤其 rc=2）
#   0 = 命中（还有进程在跑）
#   1 = 未命中（可以安全自愈）
#   2 = 探针不可用（取不到进程表）⇒ **fail-closed**：不得当成「没人跑」
#
# 用法:
#   python scripts/lib/proc_probe.py alive 12345
#   python scripts/lib/proc_probe.py match "yuesheng-flutter/.dart_tool" ...
# ─────────────────────────────────────────────────────────────
import os
import subprocess
import sys

WIN_PROBE = (
    '[Console]::OutputEncoding=[System.Text.Encoding]::UTF8;'
    '$ErrorActionPreference="Stop";'
    'Get-CimInstance Win32_Process | ForEach-Object {'
    ' "$($_.ProcessId)`t$($_.ParentProcessId)`t$($_.Name)`t$($_.CommandLine)" }'
)

# 只认「测试进程」名字，避免把 IDE / 编辑器里同名的 dart 分析服务算进来。
# （flutter_tester 是 `flutter test` 的测试宿主；dart 是 flutter_tools 自己）
NAME_FILTER = ("flutter_tester", "dart")


def _norm(s):
    """路径比较用归一：反斜杠→斜杠、小写、合并双斜杠。"""
    return s.replace("\\", "/").replace("//", "/").lower()


def _procs_windows():
    """[(pid, ppid, name, cmdline)]；取不到 ⇒ None。"""
    try:
        r = subprocess.run(
            ["powershell", "-NoProfile", "-NonInteractive", "-Command", WIN_PROBE],
            capture_output=True,
            timeout=120,
        )
    except Exception:
        return None
    if r.returncode != 0:
        return None
    out = r.stdout.decode("utf-8", "replace")
    procs = []
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        try:
            pid = int(parts[0].strip())
            ppid = int(parts[1].strip())
        except ValueError:
            continue
        name = parts[2].strip()
        cmd = parts[3] if len(parts) > 3 else ""
        procs.append((pid, ppid, name, cmd))
    return procs or None


def _procs_linux():
    """[(pid, ppid, name, cmdline)]；/proc 不可用 ⇒ None。"""
    if not os.path.isdir("/proc"):
        return None
    procs = []
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        try:
            with open("/proc/%d/cmdline" % pid, "rb") as fh:
                cmd = fh.read().replace(b"\0", b" ").decode("utf-8", "replace")
        except OSError:
            cmd = ""
        ppid = 0
        try:
            with open("/proc/%d/stat" % pid, "r", encoding="utf-8", errors="replace") as fh:
                stat = fh.read()
            # comm 可能含空格/括号 ⇒ 以最后一个 ')' 为界再切字段
            rest = stat[stat.rfind(")") + 2:].split()
            ppid = int(rest[1])
        except Exception:
            ppid = 0
        exe = ""
        try:
            exe = os.path.basename(cmd.split(" ")[0]) if cmd else ""
        except Exception:
            exe = ""
        procs.append((pid, ppid, exe, cmd))
    return procs or None


def _procs():
    if os.name == "nt":
        return _procs_windows()
    return _procs_linux()


def _descendants(procs, root_pid):
    children = {}
    for pid, ppid, _name, _cmd in procs:
        children.setdefault(ppid, []).append(pid)
    seen, stack = set(), [root_pid]
    while stack:
        cur = stack.pop()
        for child in children.get(cur, ()):
            if child not in seen:
                seen.add(child)
                stack.append(child)
    return seen


def main(argv):
    if len(argv) < 3:
        sys.stderr.write("usage: proc_probe.py alive <pid> | match <substr> [<substr>...]\n")
        return 2
    mode, args = argv[1], argv[2:]
    procs = _procs()
    if procs is None:
        sys.stderr.write("[proc_probe] 取不到进程表 ⇒ rc=2（调用方须 fail-closed）\n")
        return 2

    if mode == "alive":
        try:
            root = int(args[0])
        except ValueError:
            sys.stderr.write("[proc_probe] alive 需要整数 pid\n")
            return 2
        hit = {root} & {p[0] for p in procs}
        hit |= _descendants(procs, root)
        if not hit:
            return 1
        for pid, _ppid, name, cmd in procs:
            if pid in hit:
                print("%d\t%s\t%s" % (pid, name, cmd[:200]))
        return 0

    if mode == "match":
        needles = [_norm(a) for a in args if a and a != "-"]
        if not needles:
            sys.stderr.write("[proc_probe] match 需要至少一个非空子串\n")
            return 2
        hits = []
        for pid, _ppid, name, cmd in procs:
            base = name.lower()
            if not any(f in base for f in NAME_FILTER):
                continue
            ncmd = _norm(cmd)
            if any(n in ncmd for n in needles):
                hits.append((pid, name, cmd))
        if not hits:
            return 1
        for pid, name, cmd in hits:
            print("%d\t%s\t%s" % (pid, name, cmd[:200]))
        return 0

    sys.stderr.write("[proc_probe] 未知模式: %s\n" % mode)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))

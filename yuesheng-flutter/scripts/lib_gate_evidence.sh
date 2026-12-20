#!/usr/bin/env bash
# ============================================================
# scripts/lib_gate_evidence.sh — 门禁证据链判据（纯函数层）
#
# 【这是谁的卡】T-20261025-04（证据链完整性：门禁 2/6 的 PASS 不可证伪）
#
# 【为什么单独成库，而不是直接写进 gate.sh】
#   判据必须**可被自测直接调用**。若逻辑写在 gate.sh 里，自测只能
#   `sed` 抽取函数体或另写一份 —— 前者脆、后者等于测另一份实现（假绿）。
#   ⇒ 单一定义、两处调用：`gate.sh` 用它的判定，`_selftest_gate_evidence.py`
#     用同一份定义跑正/负探针。**测的就是上线的那份逻辑。**
#
# 【本文件不许有副作用】
#   除 `ev_p2_count` 的显式建基线分支（仅当 `UPDATE_TEST_BASELINE=1` 或基线不存在）
#   之外，任何函数都**不写盘**。被 gate.sh `source` 时不得打印任何东西。
#
# 【返回值契约】每个判据函数：
#   stdout = 一行人类可读结论（gate.sh 原样转述，供单点归因）
#   return 0 = 非 FAIL（PASS / WARN / 不判）
#   return 1 = FAIL
#   ⇒ 必须区分「这条判据红了」与「这条判据没有输入」：后者**不得**返回 1，
#     否则「破坏 P1」会连带把 P2 也判红，单点归因失效（T-20261025-04 §四之二 的验收判据）。
# ============================================================

# P1/P2 的汇总行正则（flutter test 末尾：`05:04 +5295 ~3: All tests passed!`）
#   ⚠️ `~N` 段必须可选：跳过用例的轮次会带它，漏了就是**每天假红**。
#   ⚠️ 匹配用「任意行」而非「末行」：bash 的 fd 写失败诊断会落在汇总行**之后**
#      （`<脚本>: line N: <命令>: write error: ...`）⇒ 末行口径在**真出故障那一轮**假红，
#      正好与 P3 要抓的场景冲突。实测见 T-20261025-04 校准记录（H 段）。
#   ⚠️ 分钟位**必须允许变长**（`[0-9]+`，不能写 `[0-9]{2}`）：`MM:SS` 只在跑完
#      < 100 分钟时成立。2026-11-12 实测：系统新型待机把一轮全量拖到 416 分钟，
#      汇总行变成 `416:19 +5700 ~3: All tests passed!` ⇒ 两位口径**静默不匹配**，
#      P1 报「未找到 All tests passed! 汇总行」而测试其实全绿（门禁 3 假红），
#      连带 P2 因解析不出 `+N` 退成 N/A ⇒ `UPDATE_TEST_BASELINE=1` 分支根本没走到
#      （基线没刷新，还以为是「重钉失败」）。失败方向是 fail-closed 不假绿，
#      但会把「环境挂起」误报成「测试红」，归因直接跑偏。秒位仍固定两位。
EV_RE_P1='^[0-9]+:[0-9]{2} \+[0-9]+( ~[0-9]+)?: All tests passed!$'

# 汇总行的**第二种形态**：GitHub reporter（`🎉 N tests passed[, M skipped].`）。
#
# 【为什么要认它（T-20261220-02，CI run 50420810391 实证）】
#   flutter test 的 reporter 选择是环境自适应（reporters.dart：github 上下文→github、
#   TTY→compact、否则→expanded）。README 里那句 `All tests passed!` 只属于 expanded。
#   实测：head `5efe4863` 的 CI 轮末行为 `🎉 6765 tests passed, 8 skipped.`，
#   测试**全绿**，而旧 P1 只认 expanded ⇒ 报「未找到汇总行」⇒ 门禁 2 假红。
#   ⇒ 同一语义（「跑完了、全过、N 例」）的两种写法都必须认，否则「CI 形态不同」
#     会被读成「测试红」——这正是舰长说的「红要红对」。
#   ⚠️ 认形态**不放宽判据**：仍然要求「有汇总行」，且仍然做唯一性检查。
EV_RE_P1G='^🎉 [0-9]+ tests? passed(, [0-9]+ skipped)?\.$'

# 失败标记族：**只在「没有汇总行」时**用于区分「测试真红」与「输出被吞」。
#   【为什么不用裸 `[E]`】expanded 的断言详情里也可能出现该词面 ⇒ 会把正常输出判成红。
#   【为什么这四条足够】expanded 失败汇总 `Some tests failed.`、断言异常组
#   `══╡ EXCEPTION CAUGHT BY …`、github reporter 的 `::error::` 与 `❌ <name>`。
#   实测锚（50420810391 的 15.9 MB 日志）：`Some tests failed` 0 处 ⇒ 不会被误判成红。
EV_RE_FAIL='(^| )Some tests failed\.?$|══╡ EXCEPTION CAUGHT BY|^::error::|^❌ |\[E\]$'

# P3 的日志可信性正则。**必须带 bash 诊断锚**：
#   bash 的写失败格式固定为 `<脚本>: line N: <命令>: <errno 文案>`，
#   业务文案打印不出 `line N: …: write error` 这一形态。
#   ⇒ 裸词面会把测试自己断言的错误文案误判成「日志写坏了」（实测：假阳性样本 1 命中，锚定后 0）。
EV_RE_P3='^(scripts/_run_flutter_test\.sh|bash): line [0-9]+: .*: (write error|Broken pipe|Permission denied|No space left on device)'

# ---------- 内部工具 ----------

# 单次扫描：一遍 awk 同时产出 P1/P2 要的汇总行、P3 要的命中数 + 首条。
#
# 【为什么必须共用一次】不只是省时间。同一份输入被解析两次就**有两次解释机会**，
#   两处口径早晚漂移 —— 那时会出现「P1 判绿、P2 却说解析不出 +N」这种自相矛盾的读数，
#   比单条判据写错更难查（因为两条看起来各自都对）。⇒ 解析只发生在这一处；
#   三条判据只消费事实，不碰文件。
#
# 【正则怎么传】必须走 ENVIRON。实测：awk 对 `-v` 与命令行 `var=value` 都会**解释
#   反斜杠转义**（`\+` 被降级成 `+` 并打 `warning: escape sequence \`\+' treated as plain \`+'`）
#   ⇒ 正则在传递途中被悄悄改写，而改写后的正则**仍然看起来能跑**。
#   ENVIRON 原样透传：实测 `\+`、`\.` 均逐字节保留。
#
# 【二进制安全】原来用 `grep -a` 是因为日志含控制字符时 grep 会判二进制、只回一句
#   "Binary file matches"（此时 `-c` 也变成 1，内容取不到）。awk 没有这层探测，按字节读。
#   实测：14 MB 真日志、掺 NUL 的样本，两者都正常出结果（第 2 笔报告里有读数）。
#
# 【缓存语义】按路径缓存，同一文件第二次调用不再扫。
#   ⚠️ 缓存是**shell 变量**，所以必须在**同一个 shell** 里连续调用才能命中。
#   `msg="$(ev_p1_summary f)"` 这种写法每条各起一个子 shell ⇒ 缓存全废、日志被扫 3 遍
#   （实测 1632 ms vs 单遍 290 ms）。⇒ gate.sh **只调 ev_check_p123 这一个入口**，
#   由它在同一个 shell 里串起三条判据。这是「共用一次解析」的落地形态，
#   不是靠调用方自觉 —— 调用方自觉的东西早晚会被下一个人写回三遍。
#   自测每条探针是独立 bash 进程 ⇒ 缓存冷启，测到的仍是真实解析路径。
#
# 【首条诊断为什么不在 awk 里截断】`substr` 在 UTF-8 locale 下按字符、在 C locale 下按
#   字节，同一个表达式两种语义。截断交给 bash 的 `cut -c1-160`（跟随 locale）更稳。
_ev_facts() { # $1=log ; 副作用：设 EV_F_SRC / EV_F_SUMMARY / EV_F_SUMMARY_FORM / EV_F_N1 /
              #                EV_F_P3_HITS / EV_F_P3_FIRST / EV_F_FAIL_HITS / EV_F_FAIL_FIRST /
              #                EV_F_FAIL_NAME2 / EV_F_FAIL_NAME3 / EV_F_LAST / EV_F_BYTES
  local f="${1:-}" out
  if [ "${EV_F_SRC:-}" = "$f" ] && [ "${EV_F_READY:-0}" = "1" ]; then
    return 0
  fi
  EV_F_SRC="$f"; EV_F_READY=1
  EV_F_SUMMARY=""; EV_F_SUMMARY_FORM=""; EV_F_P3_HITS=0; EV_F_P3_FIRST=""; EV_F_N1=""
  EV_F_FAIL_HITS=0; EV_F_FAIL_FIRST=""; EV_F_FAIL_NAME2=""; EV_F_FAIL_NAME3=""
  EV_F_LAST=""; EV_F_BYTES=0
  [ -f "$f" ] || return 0
  out="$(EV_RE1="$EV_RE_P1" EV_RE1G="$EV_RE_P1G" EV_RE3="$EV_RE_P3" EV_REF="$EV_RE_FAIL" awk '
    BEGIN { re1 = ENVIRON["EV_RE1"]; re1g = ENVIRON["EV_RE1G"]; re3 = ENVIRON["EV_RE3"]
            ref = ENVIRON["EV_REF"]; hits = 0; n1 = 0; fh = 0; form = ""; last = ""
            ff2 = ""; ff3 = "" }
    # ★ 两种形态**各自独立计数** n1：混写日志（S12a/S13-G2b）测的正是「命中 2 条」，
    #   若用 `form == ""` 作门，第二条同类汇总行会被门挡掉 ⇒ n1 恒为 1 ⇒ 混写检测失效
    #   （实测：S12a/S12b/S13-G2b/S13-G1b 四条探针同时假失败）。
    $0 ~ re1  { summary = $0; if (form == "") form = "expanded"; n1++ }
    $0 ~ re1g { summary = $0; if (form == "") form = "github";   n1++ }
    $0 ~ re3 { hits++; if (hits == 1) first = $0 }
    # 失败用例名取**前 3 条**（舰长 2026-12-20 口径：报批稿写的是前 3，只留首个不够归因）。
    # 仍在同一遍扫描里取，不额外 fork。
    $0 ~ ref { fh++; if (fh == 1) ff = $0; else if (fh == 2) ff2 = $0; else if (fh == 3) ff3 = $0 }
    NF > 0 { last = $0 }
    END { printf "%d\n%s\n%s\n%d\n%d\n%s\n%s\n%s\n%s\n%s\n", hits, first, summary, n1, fh, ff, ff2, ff3, form, last }
  ' "$f" 2>/dev/null)"
  EV_F_P3_HITS=""; EV_F_SUMMARY=""; EV_F_P3_FIRST=""; EV_F_SUMMARY_FORM=""
  EV_F_FAIL_FIRST=""; EV_F_FAIL_NAME2=""; EV_F_FAIL_NAME3=""; EV_F_LAST=""
  # 用内建 `read` 拆十行，不用 `printf | sed`：本机（MSYS/Git Bash）每 fork 一次约 60-100 ms，
  # 三次 sed 就是三次 fork。实测这一处占掉约 200 ms（第 2 笔报告里有前后读数）。
  {
    IFS= read -r EV_F_P3_HITS
    IFS= read -r EV_F_P3_FIRST
    IFS= read -r EV_F_SUMMARY
    IFS= read -r EV_F_N1
    IFS= read -r EV_F_FAIL_HITS
    IFS= read -r EV_F_FAIL_FIRST
    IFS= read -r EV_F_FAIL_NAME2
    IFS= read -r EV_F_FAIL_NAME3
    IFS= read -r EV_F_SUMMARY_FORM
    IFS= read -r EV_F_LAST
  } <<< "$out"
  [ -n "$EV_F_P3_HITS" ] || EV_F_P3_HITS=0
  [ -n "$EV_F_N1" ] || EV_F_N1=0
  [ -n "$EV_F_FAIL_HITS" ] || EV_F_FAIL_HITS=0
  # 字节数：只在「证据缺失」分支才会被引用，但取值本身是常数开销（wc 一次）。
  EV_F_BYTES="$(wc -c < "$f" 2>/dev/null || printf '0')"
  case "$EV_F_BYTES" in ''|*[!0-9]*) EV_F_BYTES=0 ;; esac
}

# 失败用例名摘要（最多 3 条，逐条截 120 字符）。读 _ev_facts 已缓存的字段，不再扫日志。
_ev_fail_names() { # stdout: `A；② B；③ C`（不足 3 条则只列在场者）
  local s="" n
  n="$(printf '%s' "$EV_F_FAIL_FIRST" | cut -c1-120)"
  [ -n "$n" ] && s="$n"
  if [ -n "$EV_F_FAIL_NAME2" ]; then
    n="$(printf '%s' "$EV_F_FAIL_NAME2" | cut -c1-120)"
    s="$s；② $n"
  fi
  if [ -n "$EV_F_FAIL_NAME3" ]; then
    n="$(printf '%s' "$EV_F_FAIL_NAME3" | cut -c1-120)"
    s="$s；③ $n"
  fi
  printf '%s' "$s"
}

# 从汇总行取 +N / ~N（取不到 ⇒ 空串，**不要**猜 0）
# 两种形态都要取：expanded 的 `NN:SS +N ~M:` 与 github 的 `🎉 N tests passed, M skipped.`
_ev_field() { # $1=行 $2=passed|skipped
  local line="${1:-}"
  case "$2" in
    passed)
      # 形态判别按 **`🎉` 前缀**，不按子串「tests passed」——
      #   反例（本批实测踩过）：expanded 的 `…: All tests passed!` **也**含「tests passed」，
      #   用子串判别会把 expanded 行送进 github 的正则 ⇒ 取不到 N ⇒ 连带 P2 全变 [N/A]、
      #   15 条老探针集体假失败。判形态只能用**互斥**的特征。
      case "$line" in
        🎉*)
          printf '%s' "$line" | sed -nE 's/^🎉 ([0-9]+) tests? passed.*$/\1/p' ;;
        *)
          printf '%s' "$line" | sed -nE 's/^[0-9]+:[0-9]{2} \+([0-9]+)( ~[0-9]+)?: All tests passed!$/\1/p' ;;
      esac ;;
    skipped)
      case "$line" in
        🎉*)
          printf '%s' "$line" | sed -nE 's/^🎉 [0-9]+ tests? passed, ([0-9]+) skipped\.$/\1/p' ;;
        *)
          printf '%s' "$line" | sed -nE 's/^[0-9]+:[0-9]{2} \+[0-9]+ ~([0-9]+): All tests passed!$/\1/p' ;;
      esac ;;
  esac
}

# 基线 provenance 是否齐全（四键缺一 ⇒ 视为**无效基线**，不许静默采用）
# 用内建读 + case 匹配，不用 4 次 `grep -q`：本机每 fork 约 75-90 ms，文件只有 130 B
# 也一样要付。实测 4 次 grep = 120-133 ms → 内建读 43-49 ms。
_ev_base_provenance_ok() {
  local f="${1:-}" k body
  [ -f "$f" ] || return 1
  body="$(< "$f")" 2>/dev/null || return 1
  for k in count head generated_at reason; do
    case "$body" in
      *"\"$k\""*) ;;
      *) return 1 ;;
    esac
  done
  return 0
}

_ev_base_count() { # 取不到 ⇒ 空串
  local f="${1:-}"
  [ -f "$f" ] || return 0
  sed -nE 's/.*"count"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' "$f" 2>/dev/null | head -n 1
}

# 写基线（**唯一**写盘入口）。
#
# ★ 授权闸（T-20261027-03 F3，2026-10-28）：此前这里只有**注释**约束「只允许两处调用」，
#   代码上谁调都能写 ⇒ 「基线被删过」永远留不下痕迹（删了就以当场 +N 首建，永久自洽）。
#   现在必须显式 `EV_ALLOW_WRITE_BASELINE=1` 才能写；调用方在 `ev_p2_count` 的
#   UPDATE 分支内先置该变量（外部仍只需 `UPDATE_TEST_BASELINE=1`，工作流不变）。
_ev_write_baseline() { # $1=path $2=count $3=reason [$4="<suite_size> <fingerprint>"]
  local path="$1" count="$2" reason="$3" suite="${4:-}" head
  if [ "${EV_ALLOW_WRITE_BASELINE:-0}" != "1" ]; then
    echo "[FAIL] 内部错误：_ev_write_baseline 未经授权被调用（缺 EV_ALLOW_WRITE_BASELINE=1）" >&2
    return 1
  fi
  head="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  if [ -n "$suite" ]; then
    # 例集两键（T-20261027-03 F1/F2）：count 只证明「几个」，指纹才证明「哪几个」。
    printf '{"count": %s, "head": "%s", "generated_at": "%s", "reason": "%s", "suite_size": %s, "suite_fingerprint": "%s"}\n' \
      "$count" "$head" "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$reason" \
      "${suite%% *}" "${suite#* }" > "$path" 2>/dev/null
  else
    # 无 json 报告时退回四键形态（不伪造指纹 —— 假指纹比没有更坏）。
    printf '{"count": %s, "head": "%s", "generated_at": "%s", "reason": "%s"}\n' \
      "$count" "$head" "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$reason" > "$path" 2>/dev/null
  fi
}

# 例集指纹（T-20261027-03 F1/F2）：从 `--file-reporter json` 报告取**全量用例名**。
#
# ★ 为什么不能用文本日志（这条是本卡的前提，不是偏好）
#   `+N` 是「已完成 N 个」，冒号后的标签是「当前正在跑的那个」，两者系统性差 1；
#   并发段里**大多数用例名从头到尾不进日志**（`§四·补三` 定稿）：
#   全量 5333 例，落盘 distinct 标签 **4011**（run1）/ **4286**（run2）——
#   **同一份代码两跑不同** ⇒ 拿它做例集指纹 = 每轮抖动，比现状更坏。
#   json 报告是唯一可信源（`testStart` 事件覆盖全部用例）。
#
# 输出：`<用例数> <sha256 前 16>`；取不到 ⇒ **空串**（调用方必须按「不判」处理，
# 不许当 PASS —— 与 P2「取不到 +N 不判」同族）。
#
# ★★ T-20261127-01（2026-11-26）：抽名必须走 **JSON 解码**，不能用文本正则。
#   旧实现 `sed -nE 's/.*"test":\{"id":[0-9]+,"name":"([^"]*)".*/\1/p'`
#   的 `([^"]*)` 遇到用例名**内部的转义双引号 `\"`** 就停住，`.*` 再吞掉余下部分
#   ⇒ 名字被**静默截断**，不报错、不告警。实测（`test-20261126-174335-1689.json`）：
#     现判据 5832 / `81c334613f9035f6`  vs  真值 5836 / `0839bf532b2c0eff`（差 4）
#   后果不是「数字小了 4」，而是 **F1 在她唯一要防的形态上失效**：
#     名字含双引号的用例共 **59 条**（0.92%），同截断前缀的两条在指纹里**互为替身**
#     ⇒ 「删 A 补 C（C 与 A 同前缀）」时指纹与例数都不变 ⇒ P2 判 PASS。
#     实测 4/4 组命中，见 `.ai/tools/audit_suite_fingerprint.py --mutate`。
#   ⚠️ 边界（别把本条读大）：「删光整组」**不会漏** —— `+N` 降 1，净数判据自己就拦住了。
#     洞只在「净数完全不变」这一形态，而那正是 F1 存在的全部理由。
#
# ★ 为什么用 `PY_BIN` 且自带兜底：
#   `gate.sh:302` 已有「python3 优先 / python 兜底 / 都无则空」的统一探测。
#   本库被 `source` 时可能拿不到那个变量（自测就是这种情况）⇒ 自己兜底探测一次，
#   但**只用局部变量**，不污染调用方的 `PY_BIN`（本库「不许有副作用」）。
# ★ 取不到时**必须输出空串**，不许输出 `0 <hash>`：后者会被 P2 当成
#   「例集 0 例」而撞上一切（假红），或被基线 0 例吞掉（假绿）。空串走「不判」。
_ev_suite_fingerprint() { # $1=json 报告
  local f="${1:-}" body n fp py
  [ -f "$f" ] || return 0
  py="${PY_BIN:-}"
  if [ -z "$py" ]; then
    if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
      py=python3
    elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
      py=python
    fi
  fi
  # 无 python ⇒ 输出空串（调用方走「例集指纹未判」）。这是**有意的**：
  # 宁可这条判据不出结论，也不许用正则凑一个错的身份。
  [ -z "$py" ] && return 0
  # ★ 计数与哈希都必须在 python 内完成，**不能**用 `wc -l` 数行：
  #   实测（`test-20261126-174335-1689.json`）有 **2 条用例名内含真实换行符**
  #   （如 `buildStructuredConstraints 字段映射 #7 多字段合并为多行（\n 分隔…）`，
  #    JSON 里是 `\n` 转义，解码后是真换行）⇒ 一行输出被 `wc -l` 数成两行
  #   ⇒ 计数虚高 2（5838 而非 5836），而指纹是对的。
  #   ⚠️ 旧实现没有这个问题，因为正则在行内抽名、根本不可能带回换行 ——
  #      这是**本改动自己引入**的新失败面，必须在本函数内堵掉。
  body="$("$py" -c '
import hashlib, json, sys
names = []
try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if "\"type\":\"testStart\"" not in line:
                continue
            try:
                o = json.loads(line)
            except Exception:
                # 单行解不出就跳过（报告可能被截断），不影响其余行。
                continue
            t = o.get("test") or {}
            n = t.get("name") or ""
            # 「loading <file>」是 suite 加载事件，不是用例，必须剔除（与旧口径一致）。
            if n.startswith("loading "):
                continue
            names.append(n)
except OSError:
    sys.exit(0)
uniq = sorted(set(names))
if not uniq:
    sys.exit(0)
# ★ 哈希输入必须与旧实现**逐字节同构**（`LC_ALL=C sort -u` 后 join 换行 + 结尾换行），
#   否则「不含引号的 99% 用例」指纹也会平移 ⇒ 无法证明「只修了坏的那部分」。
#   ⚠️ 残留歧义（已知、有界、不修）：若某用例名本身含换行，它与「两行同名」在
#      该输入格式下同形。旧实现不可能产出含换行的名，故这是本改动带来的新的理论面；
#      实测触发前提是「某名恰好等于另两名以换行拼接」，见自测 S2n 记录。
payload = "\n".join(uniq) + "\n"
sys.stdout.write("%d %s" % (len(uniq), hashlib.sha256(payload.encode()).hexdigest()[:16]))
' "$f" 2>/dev/null || true)"
  [ -z "$body" ] && return 0
  printf '%s' "$body"
}

# ---------- P2 skip 名单登记（T-20261219-11 · 甲案）----------
# 【为什么按名不按数】基线只卡净数下降；CI 上 6 例因缺 `.ai/` 资材 / 缺 Key 结构性
#   skip，净数结构性低于本机。旧判据拿「本机基线」比 CI 轮次 ⇒ 必红（假红）。新口径：
#   期望例数 = 基线 count − |登记豁免 ∩ 本轮实际 skip|；常跳 2 例本就不计入基线 passed，
#   不参与扣减。名单落点 = 既有 scripts/gate_ci_exemptions.json（不新开第二份基线文件）。

# python 解释器探测（与 _ev_suite_fingerprint 同口径；局部探测，不污染调用方 PY_BIN）
_ev_p2_py() {
  local py="${PY_BIN:-}"
  if [ -z "$py" ]; then
    if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then py=python3
    elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then py=python; fi
  fi
  printf '%s' "$py"
}

# 从 json 报告取本轮实际 skip 用例全名（换行分隔；不可用 ⇒ 空串）。
# 事件口径：testDone.skipped=true（或 result=skipped）；名字经 testStart.test.name 回填。
_ev_p2_skipped_names() {
  local f="${1:-}" py
  [ -f "$f" ] || return 0
  py="$(_ev_p2_py)"; [ -z "$py" ] && return 0
  "$py" -c '
import json, sys
names = {}
skipped = []
with open(sys.argv[1], encoding="utf-8", errors="replace") as fh:
    for line in fh:
        if not line.strip(): continue
        try: o = json.loads(line)
        except Exception: continue
        t = o.get("type")
        if t == "testStart":
            ts = o.get("test") or {}
            names[ts.get("id")] = ts.get("name") or ""
        elif t == "testDone":
            if o.get("skipped") or o.get("result") == "skipped":
                skipped.append((names.get(o.get("testID")) or "").replace("\r", ""))
for n in skipped:
    if n: print(n)
' "$f" 2>/dev/null || true
}

# 读 P2 skip 登记表 → 设 EV_P2_EXEMPT_CI / EV_P2_ALWAYS（两端带 \n 的换行分隔串）。
_ev_p2_load_registry() {
  local f="${1:-}" py body line
  EV_P2_EXEMPT_CI=$'\n'; EV_P2_ALWAYS=$'\n'
  [ -f "$f" ] || return 0
  py="$(_ev_p2_py)"; [ -z "$py" ] && return 0
  body="$("$py" -c '
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8", errors="replace"))
except Exception:
    sys.exit(0)
for n in (d.get("p2_skip_exempt_ci") or []):
    # 兼容两种形态：对象（取 name 字段，现表形态）/ 字符串（旧夹具不废）。
    if isinstance(n, dict):
        name = n.get("name") or ""
    elif isinstance(n, str):
        name = n
    else:
        continue
    if name: print(name.replace("\r", ""))
' "$f" 2>/dev/null || true)"
  while IFS= read -r line; do line="${line%$'\r'}"; [ -n "$line" ] && EV_P2_EXEMPT_CI="${EV_P2_EXEMPT_CI}${line}"$'\n'; done <<< "$body"
  body="$("$py" -c '
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8", errors="replace"))
except Exception:
    sys.exit(0)
for n in (d.get("p2_skip_always") or []):
    if isinstance(n, str) and n: print(n.replace("\r", ""))
' "$f" 2>/dev/null || true)"
  while IFS= read -r line; do line="${line%$'\r'}"; [ -n "$line" ] && EV_P2_ALWAYS="${EV_P2_ALWAYS}${line}"$'\n'; done <<< "$body"
}

# 名单成员判定（两端 \n 包裹，避免子串误匹配）
_ev_p2_in() {
  local needle="$1" list="$2"
  case "$list" in
    *$'\n'"$needle"$'\n'*) return 0 ;;
    *) return 1 ;;
  esac
}

# 基线陈旧提醒（T-20261027-03 F2 的 C 部分）：
# `generated_at` 跨自然日 **且** `head` 与当前 HEAD 不同 ⇒ WARN，**当日只提醒一次**。
#
# ★ 为什么独立成函数、不回 ev_p2_count：后者受「三行契约」约束
#   （`ev_check_p123` 的输出行数被 S10/S12 探针断言为恰好 3 行）；
#   把提醒塞进去会让行数变 4 ⇒ 探针全红，而真正的判据没坏。
ev_p2_stale_hint() { # $1=baseline_json
  local f="${1:-}" gen head_base gen_day today cur_head marker
  [ -f "$f" ] || return 0
  gen="$(sed -nE 's/.*"generated_at"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$f" 2>/dev/null | head -n 1)"
  head_base="$(sed -nE 's/.*"head"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$f" 2>/dev/null | head -n 1)"
  [ -z "$gen" ] && return 0
  [ -z "$head_base" ] && return 0
  gen_day="${gen:0:10}"
  today="$(date '+%Y-%m-%d')"
  [ "$gen_day" = "$today" ] && return 0
  cur_head="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  [ "$head_base" = "$cur_head" ] && return 0
  marker="${TMPDIR:-/tmp}/.ys_p2_stale_$today"
  [ -f "$marker" ] && return 0
  : > "$marker" 2>/dev/null || true
  echo "[WARN] P2 基线陈旧：建于 $gen_day（head=$head_base），当前 head=$cur_head ⇒ 建议在下次全绿后 UPDATE_TEST_BASELINE=1 重钉（本条每日只提醒一次）"
  return 0
}

# ---------- P1 汇总行 ----------
# 判据：日志里存在**任一种**汇总行（expanded `NN:SS +N( ~M)?: All tests passed!` 或
#   github `🎉 N tests passed[, M skipped].`）；缺失时不笼统判「无证据」，而是**分两支**：
#     · 有失败标记 ⇒ **测试真红**（附前 3 条失败用例名）
#     · 无失败标记 ⇒ **证据缺失（输出被吞/截断）**，报日志字节数 + 末行 + 末 20 行落盘位置
#   ⇒ 舰长 2026-12-20 的口径：红要红对、绿要绿得住、不跑要报「没跑」。
#   【为什么必须在同一个函数里分支】三行输出契约（S10/S12/S13 断言恰好 3 行）与单点归因
#   `grep -c '[FAIL] P1'` = 1 都要求「P1 只说话一次」——多开一个函数就多一行、归因就废。
ev_p1_summary() { # $1=test_log
  local f="${1:-}" line tailf last names
  if [ ! -f "$f" ]; then
    echo "[FAIL] P1 汇总行：日志文件不存在（$f）⇒ 证据缺失：连日志都没有，不能判定测试是否通过"
    return 1
  fi
  # 不用 `line="$(...)"`：那会起子 shell，把 _ev_facts 的缓存丢掉 ⇒ 同一份日志被重复扫。
  _ev_facts "$f"; line="$EV_F_SUMMARY"
  if [ -z "$line" ]; then
    if [ "${EV_F_FAIL_HITS:-0}" -gt 0 ]; then
      names="$(_ev_fail_names)"
      echo "[FAIL] P1 汇总行：日志含失败标记 $EV_F_FAIL_HITS 处（失败用例前 3：${names:-<未能提取>}）⇒ 测试真红（不是输出被吞）"
      return 1
    fi
    # 末 20 行落盘而不打进 stdout：三行契约不许被 20 行尾巴撑破，但证据必须留得下来。
    tailf="${f%.txt}.tail20.txt"
    tail -n 20 "$f" > "$tailf" 2>/dev/null || true
    last="$(printf '%s' "$EV_F_LAST" | cut -c1-100)"
    echo "[FAIL] P1 汇总行：未找到汇总行 ⇒ 证据缺失（日志 $EV_F_BYTES 字节；无失败标记；末行：${last:-<空>}；末 20 行见 $tailf）⇒ 不能判定测试是否通过"
    return 1
  fi
  # ★ 唯一性：混写日志（并发两轮写同一份 test.txt）里，summary 取的是**最后一条**。
  #   只看「找到了一条」等于放弃判断「这条属于哪一轮」—— 实测代价是 P2 拿窄道的
  #   `+34` 去比全量基线，报出「例数下降 5261」，理由看起来完全正当。
  if [ "${EV_F_N1:-0}" -gt 1 ]; then
    echo "[FAIL] P1 汇总行：命中 $EV_F_N1 条汇总行（日志混写/并发）⇒ 无法确认本条结论对应哪一轮"
    return 1
  fi
  if [ "${EV_F_SUMMARY_FORM:-}" = "github" ]; then
    echo "[PASS] P1 汇总行：命中「$line」（github reporter 形态）"
  else
    echo "[PASS] P1 汇总行：命中「$line」"
  fi
  return 0
}

# ---------- P2 例数下限 ----------
# 判据（T-20261219-11 · 甲案，§4-648 ② 排除面）：期望例数 = 基线 count −
#   |登记豁免 ∩ 本轮实际 skip|；N 低于期望 ⇒ FAIL，高于 ⇒ WARN，相等 ⇒ PASS。
#   取不到 N ⇒ **不判**（返回 0，归因 P1）：否则「破坏 P1」会连带 P2 变红，单点归因失效。
ev_p2_count() { # $1=test_log $2=baseline_json
  local f="${1:-}" base_json="${2:-}" line n base reason
  local json suite fp_base fp_note
  local root exemptions_json skip_out skipped_list skipped_raw avail
  local exempt_ci always_list ci_ctx ci_hit=0 missing_ci="" unknown="" local_degraded=""
  local e s expected skip_note
  # 日志缺失时 _ev_facts 留空 ⇒ 下面落到 [N/A]。不在这里提前 return 0：
  # 静默返回会让 gate.sh 少打一行，看起来像「P2 通过了」，实际上是「P2 没说话」。
  _ev_facts "$f"; line="$EV_F_SUMMARY"
  # ★ 汇总行不唯一 ⇒ 本条**不判**（归因 P1）。必须放在解析 +N **之前**：
  #   放在 -z "$n" 之后，任何形态偏差都会被报成「无法解析 +N」，
  #   而真因是日志混写 —— 两个不同病因报同一句话，归因就废了。
  if [ "${EV_F_N1:-0}" -gt 1 ]; then
    echo "[N/A] P2 例数下限：汇总行不唯一（$EV_F_N1 条）⇒ 本条不判（归因 P1）"
    return 0
  fi
  n="$(_ev_field "$line" passed)"
  if [ -z "$n" ]; then
    # 归因分支名（T-20261220-02）：三行之间必须对得上，否则「P1 说真红、P2 说解析不出」
    # 读起来像两个问题，实际是同一个病因。
    if [ "${EV_F_FAIL_HITS:-0}" -gt 0 ]; then
      echo "[N/A] P2 例数下限：无法从日志解析 +N ⇒ 本条不判（归因 P1：测试真红）"
    else
      echo "[N/A] P2 例数下限：无法从日志解析 +N ⇒ 本条不判（归因 P1：证据缺失·输出被吞）"
    fi
    return 0
  fi

  reason="flutter test 全绿轮次的 +N（基线只卡下降，不卡等号）"

  if [ ! -f "$base_json" ]; then
    # F3（T-20261027-03，2026-10-28）：**不再自动首建**。
    # 旧行为「基线不存在 ⇒ 以当场 +N 首建 ⇒ 本轮不判定」使「删基线」= 永久自洽，
    # 且无任何判据能发现「基线被删过」——这是本卡三项里最大的洞。
    # ★ 文案必须**压成一行**：本函数受「每条判据恰一行」契约约束
    #   （`ev_check_p123` 的输出行数被 S10/S12 探针断言为恰好 3 行）。
    echo "[FAIL] P2 例数下限：基线缺失（$base_json）⇒ 首建：UPDATE_TEST_BASELINE=1 bash scripts/gate.sh（须在全绿轮次；勿手编 json）"
    return 1
  fi

  if ! _ev_base_provenance_ok "$base_json"; then
    # F-6：无效基线必须 **FAIL**，不许 WARN 放过。
    # 旧行为 WARN+return 0 ⇒ 「缺 reason / 缺 head」的基线被静默忽略，而基线仍然失效 ⇒ 双输。
    echo "[FAIL] P2 例数下限：基线 provenance 不齐（需 count/head/generated_at/reason 四键）⇒ 无效基线，拒绝采用"
    return 1
  fi

  base="$(_ev_base_count "$base_json")"
  if [ -z "$base" ]; then
    echo "[WARN] P2 例数下限：基线里解析不出 count ⇒ 判为无效基线，不采用"
    return 0
  fi

  # ── 例集指纹（T-20261027-03 F1/F2）──────────────────────────────────
  # 数据源 = 本轮 json 报告：wrapper 由 `TEST_LOG_PATH` 推导同名 `.json`
  # （`--file-reporter` 是追加输出，stdout/txt 形态不变，P1/P3 零影响）。
  json="${f%.txt}.json"
  suite="$(_ev_suite_fingerprint "$json")"
  fp_base="$(sed -nE 's/.*"suite_fingerprint"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' \
    "$base_json" 2>/dev/null | head -n 1)"

  if [ "${UPDATE_TEST_BASELINE:-0}" = "1" ]; then
    # 授权闸：外部仍只认 UPDATE_TEST_BASELINE=1（工作流不变），
    # 这里的 EV_ALLOW_WRITE_BASELINE 只是让「唯一写盘入口」在代码层成立。
    EV_ALLOW_WRITE_BASELINE=1 _ev_write_baseline "$base_json" "$n" "$reason" "$suite"
    if [ -n "$suite" ]; then
      echo "[WARN] P2 例数下限：UPDATE_TEST_BASELINE=1 ⇒ 基线已刷新 $base → $n（含例集指纹 ${suite#* }，显式入口）"
    else
      echo "[WARN] P2 例数下限：UPDATE_TEST_BASELINE=1 ⇒ 基线已刷新 $base → $n（**无 json 报告 ⇒ 未写指纹**，显式入口）"
    fi
    return 0
  fi

  if [ -z "$suite" ]; then
    fp_note="；例集指纹未判（无 json 报告 ⇒ 归因 json 臂）"
  elif [ -z "$fp_base" ]; then
    fp_note="；例集指纹未判（基线无 suite_fingerprint ⇒ 下次 UPDATE 时写入，本轮 F1 未生效）"
  elif [ "${suite#* }" != "$fp_base" ]; then
    # ★ F1 的核心：删 A 补 B 时净数可以完全不变 ⇒ 只比净数恒绿。
    # 2026-12-09（舰长「第 2 条」）：**名单指针写在同一行**——`ev_check_p123` 的三行契约
    #   被 S10*/S12*/S13 探针断言为「恰好 3 行」，在这里多打一行会把那些探针打红，而
    #   真正的判据没坏。具体是哪一例见本轮测试日志末尾的「[例集变更]」段
    #   （由 scripts/diff_suite_names.py 逐名列出新增/删除/疑似改名）。
    echo "[FAIL] P2 例集：指纹 ${suite#* } ≠ 基线 $fp_base ⇒ 例集变了（删 A 补 B / 改名 / 删例）；净数 +N=$n 不作数；具体名单见本轮日志末尾「[例集变更]」段"
    return 1
  else
    fp_note="；例集指纹 ${suite%% *} 例一致"
  fi

  # ── P2 skip 名单核验（T-20261219-11 · 甲案）─────────────────────────
  # 登记表落点 = 既有 gate_ci_exemptions.json（不新开第二份基线文件）。
  root="$(cd "$(dirname "$base_json")/.." 2>/dev/null && pwd)"
  exemptions_json="$root/scripts/gate_ci_exemptions.json"
  _ev_p2_load_registry "$exemptions_json"
  exempt_ci="$EV_P2_EXEMPT_CI"; always_list="$EV_P2_ALWAYS"
  skip_out="$(_ev_p2_skipped_names "$json")"
  skip_out="${skip_out//$'\r'/}"
  skipped_raw="${skip_out%$'\n'}"
  skipped_list=$'\n'"$skipped_raw"$'\n'

  # suite 非空 ⇒ json 可解析；解析不出（无 json / 截断 / 无 python）⇒ skip 名单不可核验。
  avail=0
  [ -n "$suite" ] && avail=1

  if [ "$avail" = "1" ]; then
    # ⒝：实际 skip 里出现「登记豁免 ∪ 常跳」之外的新名字 ⇒ 红（本机/CI 同口径）。
    while IFS= read -r s; do
      [ -z "$s" ] && continue
      s="${s%$'\r'}"
      if _ev_p2_in "$s" "$exempt_ci"; then
        ci_hit=$((ci_hit+1))
      elif ! _ev_p2_in "$s" "$always_list"; then
        unknown="${unknown}${s}"$'\n'
      fi
    done <<< "$skipped_raw"

    # ⒜：CI 上下文下登记豁免必须**全部**真的被 skip。
    # ★ T-20261219-13（本机退化红）：本机这 6 例本应真跑；若因 `.ai/` 资材丢失/读不到
    #   而变 skip，旧口径会自动降期望、降 passed ⇒ 仍 PASS，且 ⒝ 拦不住（登记名不算
    #   未登记）⇒ 本机少跑 6 例被静默吸收。现口径：本机上下文任一登记豁免出现在
    #   skip 名单 ⇒ 记入 local_degraded ⇒ [FAIL] 点名；扣减只在 CI 生效。
    ci_ctx=0
    [ "${GITHUB_ACTIONS:-}" = "true" ] && ci_ctx=1
    if [ "$ci_ctx" = "1" ]; then
      while IFS= read -r e; do
        [ -z "$e" ] && continue
        e="${e%$'\r'}"
        if ! _ev_p2_in "$e" "$skipped_list"; then
          missing_ci="${missing_ci}${e}"$'\n'
        fi
      done <<< "$exempt_ci"
    else
      while IFS= read -r e; do
        [ -z "$e" ] && continue
        e="${e%$'\r'}"
        if _ev_p2_in "$e" "$skipped_list"; then
          local_degraded="${local_degraded}${e}"$'\n'
        fi
      done <<< "$exempt_ci"
    fi

    if [ -n "$unknown" ]; then
      echo "[FAIL] P2 例数下限：未登记 skip 用例（不在豁免/常跳名单）：${unknown//$'\n'/；} ⇒ 新 skip 未登记"
      return 1
    fi
    if [ "$ci_ctx" = "1" ] && [ -n "$missing_ci" ]; then
      echo "[FAIL] P2 例数下限：CI 登记豁免未被 skip：${missing_ci//$'\n'/；} ⇒ 登记与实际不符"
      return 1
    fi
    if [ "$ci_ctx" = "0" ] && [ -n "$local_degraded" ]; then
      echo "[FAIL] P2 例数下限：本机登记豁免被 skip：${local_degraded//$'\n'/；} ⇒ 疑似 .ai/ 资材缺失或本地环境退化（本机这 6 例应真跑）"
      return 1
    fi

    # 扣减只在 CI 上下文生效：本机 expected 恒 = 基线 count（本机这 6 例应真跑，不扣减）。
    if [ "$ci_ctx" = "1" ]; then
      expected=$((base - ci_hit))
    else
      expected=$base
    fi
    # ★ 展示串压成单行：skip 名单多例用「；」分隔，不得带物理换行（三行契约：
    #   ev_check_p123 输出恰好 3 行，P2 行内换行同样会把证据文件拆成多行）。
    if [ -n "$skipped_raw" ]; then
      skip_note="；skip 名单：${skipped_raw//$'\n'/；}"
    else
      skip_note="；skip 名单：无"
    fi

    if [ "$n" -lt "$expected" ]; then
      echo "[FAIL] P2 例数下限：+N=$n < 期望 $expected（基线 $base − 登记豁免命中 $ci_hit）$skip_note$fp_note"
      return 1
    fi
    if [ "$n" -gt "$expected" ]; then
      echo "[WARN] P2 例数下限：+N=$n > 期望 $expected（基线 $base − 登记豁免命中 $ci_hit，Δ=+$((n - expected))）$skip_note$fp_note"
      return 0
    fi
    echo "[PASS] P2 例数下限：+N=$n = 期望 $expected（基线 $base − 登记豁免命中 $ci_hit）$skip_note$fp_note"
    return 0
  fi

  # 无 json：skip 名单不可核验 ⇒ 等号不再判 PASS（fail-closed，归因 json 臂）；
  # 低于基线仍 FAIL（例数下降已被净数拦住），高于基线仍 WARN。
  if [ "$n" -lt "$base" ]; then
    echo "[FAIL] P2 例数下限：+N=$n < 基线 $base ⇒ 例数下降（Δ=$((n - base))）；skip 名单未判（无 json 报告 ⇒ 归因 json 臂）$fp_note"
    return 1
  fi
  if [ "$n" -gt "$base" ]; then
    echo "[WARN] P2 例数下限：+N=$n > 基线 $base（Δ=+$((n - base))）⇒ 用例增长，提示刷新基线；skip 名单未判（无 json 报告 ⇒ 归因 json 臂）$fp_note"
    return 0
  fi
  echo "[N/A] P2 例数下限：skip 名单未判（无 json 报告 ⇒ 归因 json 臂）⇒ 等号不判 PASS$fp_note"
  return 0
}

# ---------- P3 日志可信性 ----------
ev_p3_log_integrity() { # $1=test_log
  local f="${1:-}" first
  if [ ! -f "$f" ]; then
    echo "[FAIL] P3 日志可信性：日志文件不存在（$f）⇒ 结论不可信"
    return 1
  fi
  _ev_facts "$f"
  if [ "$EV_F_P3_HITS" -gt 0 ]; then
    first="$(printf '%s' "$EV_F_P3_FIRST" | cut -c1-160)"
    echo "[FAIL] P3 日志可信性：命中 $EV_F_P3_HITS 条写失败诊断（首条：$first）⇒ 日志写不全，结论不可信"
    return 1
  fi
  echo "[PASS] P3 日志可信性：0 命中（锚定形态）"
  return 0
}

# ---------- P1/P2/P3 单一入口（gate.sh 只调这一个）----------
# 【为什么要有它】缓存是 shell 变量。gate.sh 若写成
#   msg="$(ev_p1_summary …)"; msg="$(ev_p2_count …)"; msg="$(ev_p3_log_integrity …)"
# 每条命令替换各起一个子 shell ⇒ 缓存全废 ⇒ 14 MB 日志被扫 3 遍。
# 实测：三处各调 = 1632 ms；本函数一次调 = 单遍扫描。**指令要防的正是这个形态。**
#
# 【P1 与 P3 在混写日志上的**有意不对称**】
#   P1 = 覆盖取**最后**一条汇总行 / P3 = 计**全部**命中、诊断取**首条**。
#   ⇒ 同一份混写日志上，二者可能指向**不同的 run**。这是保守方向：P1 靠「唯一性」
#     判据兜底（命中 >1 就判红），P3 宁可错杀（日志确实混了 ⇒ 结论确实不可信）。
#   ⚠️ 不要把它「修」成一致：能让 P3 只统计最后一个 run 的前提是先能切分 run 边界，
#     而 P1 的唯一性判据已在做同一件事 —— 那是重复投入，不是修复。
#
# 【输出契约】
#   stdout = 恰好三行，每行以 `[PASS]/[WARN]/[N/A]/[FAIL] P<n>` 开头（供单点归因 grep）
#   return 0 = 三条无一 FAIL；return 1 = 至少一条 FAIL
#   ⇒ 三行**始终都打**，不因前一条 FAIL 就短路：归因要看的是「哪几条红」，
#     少打一行会把「没判」伪装成「通过」（S9d 就是钉这条）。
ev_check_p123() { # $1=test_log $2=baseline_json
  local f="${1:-}" base="${2:-}" rc=0
  if [ ! -f "$f" ]; then
    echo "[FAIL] P1 汇总行：日志文件不存在（$f）⇒ 无证据"
    echo "[N/A] P2 例数下限：无日志 ⇒ 本条不判（归因 P1）"
    echo "[FAIL] P3 日志可信性：日志文件不存在（$f）⇒ 结论不可信"
    return 1
  fi
  _ev_facts "$f"   # ← 全流程唯一一次读日志
  # 三个 `if !` 都**在同一个 shell 里**执行（不是 `msg="$(…)"`）：
  #   ① 缓存命中，日志不再被读；② 输出直接进 stdout，顺序不会乱；③ 不额外 fork。
  # 每条都判、不短路 —— 归因要看「哪几条红」，短路会让后面几条根本不说话。
  if ! ev_p1_summary "$f";               then rc=1; fi
  if ! ev_p2_count "$f" "$base";         then rc=1; fi
  if ! ev_p3_log_integrity "$f";         then rc=1; fi
  return "$rc"
}

# ---------- 门禁 2 的决定性归因（rc≠0 时由 gate.sh 调用 · T-20261220-02）----------
# 【它治什么】gate.sh 原来在 rc≠0 时只 `tail -n 40`，归因靠人从 40 行里猜：
#   「测试真红」「wrapper/环境坏了」「输出被吞」三种情况在同一段尾巴上长得差不多。
#   本函数把这三类压成**一行结论**（前缀 `[FAIL] 门禁 2 判定：`，与 P1 前缀不同 ⇒ 不污染
#   `grep -c '[FAIL] P1'` 的单点归因），tail 仍由 gate.sh 附在后面当证据。
# 【为什么它也认「有汇总行」】rc≠0 却出现汇总行 ⇒ 说明测试跑完并全过，红来自门禁 2 自身
#   （或 wrapper 收尾），这时把「测试真红」报给舰长就是**归错**。
ev_test_verdict() { # $1=test_log ; stdout 恰好一行 ; return 0（判词已给出，非判定通过）
  local f="${1:-}" names
  if [ ! -f "$f" ]; then
    echo "[FAIL] 门禁 2 判定：测试日志不存在（$f）⇒ 证据缺失：不能判定测试是否通过"
    return 0
  fi
  _ev_facts "$f"
  if [ -n "$EV_F_SUMMARY" ]; then
    echo "[FAIL] 门禁 2 判定：rc≠0 但日志末已有汇总行「$EV_F_SUMMARY」⇒ 归因门禁 2 自身（解析/收尾），不是测试本体红"
    return 0
  fi
  if [ "${EV_F_FAIL_HITS:-0}" -gt 0 ]; then
    names="$(_ev_fail_names)"
    echo "[FAIL] 门禁 2 判定：测试真红（失败标记 $EV_F_FAIL_HITS 处；失败用例前 3：${names:-<未能提取>}）"
    return 0
  fi
  echo "[FAIL] 门禁 2 判定：证据缺失（日志 $EV_F_BYTES 字节；无汇总行、无失败标记）⇒ 不能判定测试是否通过"
  return 0
}

# ---------- P4a 覆盖率新鲜度 ----------
# 判据：mtime(lcov) **>=** run_start（秒级）。
#   ⚠️ 必须 `>=` 而非 `>`：`stat -c %Y` 与 run_start 同为秒级，
#      同一秒内起跑并写完 lcov 时二者相等 ⇒ 用 `>` 会**间歇假红**（§4-295④）。
#   ⚠️ 必须先判 `-f`：文件不存在时 `stat` 会往 stderr 喷错，那会被误读成环境故障。
ev_p4a_fresh() { # $1=lcov $2=run_start_ts
  local lcov="${1:-}" start="${2:-}" mtime
  if [ ! -f "$lcov" ]; then
    echo "[FAIL] P4a 覆盖率新鲜度：lcov 不存在（$lcov）⇒ 无新鲜度可验"
    return 1
  fi
  if ! mtime="$(stat -c %Y "$lcov" 2>/dev/null)"; then
    echo "[FAIL] P4a 覆盖率新鲜度：本环境不支持 stat -c %Y ⇒ 无法验证（fail-closed）"
    return 1
  fi
  if [ -z "$mtime" ]; then
    echo "[FAIL] P4a 覆盖率新鲜度：mtime 读不出 ⇒ 无法验证（fail-closed）"
    return 1
  fi
  if [ "$mtime" -ge "$start" ]; then
    echo "[PASS] P4a 覆盖率新鲜度：mtime=$mtime >= run_start=$start（差 $((mtime - start))s）"
    return 0
  fi
  echo "[FAIL] P4a 覆盖率新鲜度：mtime=$mtime < run_start=$start（陈旧 $((start - mtime))s）⇒ 消费了上一轮的 lcov"
  return 1
}

# ---------- P4b 实际 COV_FLAG ----------
# 「文件存在且为空」与「文件不存在」**必须可区分**：
#   空串 = wrapper 确实跑了、且明确未开覆盖率；
#   UNKNOWN = 不知道 wrapper 跑没跑 / 哪一版 wrapper。
# 压成同一态 = 又造一个不可证伪的 PASS（T-20261025-04 §四-P4b 要求 1）。
#
# 【为什么拆成「读进变量」+「打印」两层】
#   gate.sh 的 record_hit 每道门禁都要记这个字段（19 次）。若每次都
#   `x="$(ev_p4b_cov_flag …)"`，就是 19 次子 shell —— 本机每 fork 75-90 ms，
#   白送 1.5 s。所以主读法用内建 `read` + 重定向（零 fork），把结果放变量；
#   `ev_p4b_cov_flag` 只是给自测用的打印壳，契约（stdout/rc）与第 1 笔一致。
#
# 【为什么用 `read` 而不是 `$(cat)` / `$(<f)`】
#   `read` 是内建，重定向是内建 ⇒ 不 fork。`$(<f)` 虽然 bash 有优化，但仍是命令替换，
#   在 set -u 下还要额外操心退出码。`read` 读不到行（空文件）返回非 0，正好把
#   「文件在但为空」与「文件缺失」分成两条不同的路径。
EV_P4B_VALUE=""
EV_P4B_MISSING=0
_ev_p4b_read() { # $1=cov_flag_file ; 设 EV_P4B_VALUE / EV_P4B_MISSING（0=在,1=缺失）
  local f="${1:-}"
  EV_P4B_VALUE=""
  if [ ! -f "$f" ]; then
    EV_P4B_MISSING=1
    EV_P4B_VALUE="UNKNOWN"
    return 0
  fi
  EV_P4B_MISSING=0
  # 空文件 ⇒ read 失败、EV_P4B_VALUE 保持空串（**不是** UNKNOWN，这是设计）
  IFS= read -r EV_P4B_VALUE < "$f" 2>/dev/null || true
  # 防御 CRLF：万一 wrapper 在 Windows 上被改成用非 LF 写，值里会多一个 \r，
  # 那样 `= "--coverage"` 的比较永远不成立 ⇒ 覆盖率开着却被判「没开」。
  EV_P4B_VALUE="${EV_P4B_VALUE%$'\r'}"
  return 0
}

ev_p4b_cov_flag() { # $1=cov_flag_file ; stdout=值或 UNKNOWN ; return 0=文件在, 2=缺失
  _ev_p4b_read "${1:-}"
  printf '%s' "$EV_P4B_VALUE"
  [ "$EV_P4B_MISSING" = "0" ] && return 0
  return 2
}

# ---------- P5 工作树脏度：**本节已删除**（2026-10-25，T-20261025-04 第6笔）----------
# 【这一节原来是 `ev_p5_dirty_count`，现在没有 —— 不是漏写，是删掉的。】
# 删它的理由（主理人裁定，依据独立复核 t04-batch3-independent-verify.md §4.1）：
#   `dirty_count` **不判红**。本文件的定位是「**能变红的判据**」纯函数层；
#   一个永不变红的计数器放在判据库里，是**放错层**。
#   而它当时还是三份互斥实现里最坏的一份：
#     `git status --porcelain -uall 2>/dev/null | wc -l`
#     在 `git` 失败时 `wc -l` 对空输入照样输出 0 ⇒「读不到」被记成「干净」，
#     正是本卡（P5）要治的那个假绿形态；而上线版同环境下写 `-1`。
#   更关键：**唯一调用它的是自测**，`gate-run.sh` 从来没调过 ⇒ 自测测的不是上线那份代码。
# 【上线的实现只有一个】`scripts/gate-run.sh` 里 `DIRTY_COUNT=-1` 那段内联块
#   （`git` 失败 ⇒ `-1`；空树 ⇒ `0`，靠 `if [ -z "$DIRTY_STATUS" ]` 分叉）。
#   要改它去改那里。**不要在这里补一个函数再让 gate-run 调过去** ——
#   那会把「`-1` 哨兵」这条语义拆成两份，两份必然漂移。
# 【后来者】这不是待办，是一个**作过的决定**。要推翻请先推翻上面两条：
#   ① `dirty_count` 不判红；② 判据库只放能变红的判据。
